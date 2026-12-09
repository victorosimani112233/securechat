import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

/// Sifreli eklerin sunucuya yuklenmesi ve indirilmesi.
///
/// Sunucu yalniz istemcide muhurlenmis baytlari ve rastgele kimligi gorur;
/// anahtar ve dosya bilgisi uctan uca sifreli isaretcide gider.
abstract interface class AttachmentTransport {
  /// Muhurlu dosyayi yukler; sunucunun verdigi kimligi dondurur.
  ///
  /// [idempotencyKey] ayni mesajin yeniden denemesinde sunucunun ikinci bir
  /// ek olusturmadan ilk kimligi dondurmesini saglar.
  Future<UploadedAttachment> upload(
    File sealed, {
    String? idempotencyKey,
    void Function(int sentBytes)? onProgress,
  });

  /// Eki [target]'a indirir; [maxBytes]'tan buyukse vazgecer.
  Future<void> download(
    String id,
    File target, {
    required int maxBytes,
    void Function(int receivedBytes)? onProgress,
  });

  /// Eki suresi dolmadan siler. Ek zaten yoksa sessizce biter.
  Future<void> delete(String id, String deleteToken);
}

/// Yuklenen ekin kimligi ve erken silme jetonu.
///
/// Jetonu eski sunucu vermez; o durumda ek yalniz TTL ile silinir.
class UploadedAttachment {
  const UploadedAttachment(this.id, {this.deleteToken});

  final String id;
  final String? deleteToken;
}

class AttachmentTransportException implements Exception {
  const AttachmentTransportException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  /// Sunucu ek ucunu hic desteklemiyor (eski sunucu: 404/405). Yalniz bu
  /// durumda gonderen eski parcali WebSocket yoluna donebilir.
  bool get unsupported =>
      statusCode == HttpStatus.notFound ||
      statusCode == HttpStatus.methodNotAllowed;

  /// Sunucu dosya boyut sinirini astigi icin kalici olarak reddetti (413).
  bool get isTooLarge => statusCode == HttpStatus.requestEntityTooLarge;

  /// Sunucu Content-Length eksik/gecersiz oldugu icin reddetti (411).
  bool get isLengthRequired => statusCode == HttpStatus.lengthRequired;

  /// Tekrar denemekle ya da parcali yola dusmekle duzelmeyecek kalici istemci hatasi.
  bool get isPermanentFailure =>
      isTooLarge ||
      isLengthRequired ||
      statusCode == HttpStatus.badRequest ||
      statusCode == HttpStatus.unauthorized ||
      statusCode == HttpStatus.forbidden;

  /// Gecici ag veya sunucu hatasi: ayni gonderim yeniden denenebilir.
  bool get isRetryable => !unsupported && !isPermanentFailure;

  @override
  String toString() => 'AttachmentTransportException($statusCode): $message';
}

/// Uctan uca sifreli mesajin icinde giden ek isaretcisinin oneki.
///
/// Isaretci metin mesajlariyla ayni yoldan gider: sunucu alici onaylayana
/// kadar tutar, gonderen teslim makbuzu gelene kadar yeniden gonderir.
const blobPointerPrefix = 'BLOBPTR:v1:';

/// Erken silme jetonunun tasindigi baslik.
const attachmentDeleteTokenHeader = 'X-Attachment-Delete-Token';

/// Yukleme tekrar denemelerinde cift ek olusmasini onleyen baslik.
const attachmentIdempotencyKeyHeader = 'Idempotency-Key';

/// Ek kimligi: sunucunun urettigi 256 bitlik base64url deger.
bool isAttachmentId(String value) =>
    RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value);

class HttpAttachmentTransport implements AttachmentTransport {
  HttpAttachmentTransport({
    required Uri baseUri,
    required HttpClient client,
    required Future<String?> Function() accessToken,
    String? Function()? currentAccount,
    Future<String?> Function()? refreshAccessToken,
  }) : _baseUri = baseUri,
       _client = client,
       _accessToken = accessToken,
       _currentAccount = currentAccount,
       _refreshAccessToken = refreshAccessToken;

  final Uri _baseUri;
  final HttpClient _client;
  final Future<String?> Function() _accessToken;
  final String? Function()? _currentAccount;
  final Future<String?> Function()? _refreshAccessToken;

  static const _timeout = Duration(seconds: 30);

  @override
  Future<UploadedAttachment> upload(
    File sealed, {
    String? idempotencyKey,
    void Function(int sentBytes)? onProgress,
  }) => _withAuth((token) async {
    final length = await sealed.length();
    final key = idempotencyKey;
    final position = key != null && isAttachmentId(key)
        ? await _uploadPosition(token, key, length)
        : null;
    final resumable = position != null;
    final offset = position?.offset ?? 0;
    if (resumable &&
        const bool.fromEnvironment('SECURECHAT_ATTACHMENT_RESUME_TRACE')) {
      debugPrint(
        'SC-ATTACHMENT resume offset=$offset remaining=${length - offset}',
      );
    }
    if (offset > 0) onProgress?.call(offset);
    final completed = position?.completed;
    if (completed != null) return completed;
    final path = resumable
        ? '/api/v1/attachments/resume'
        : '/api/v1/attachments';
    final request = await _client
        .postUrl(_baseUri.resolve(path))
        .timeout(_timeout);
    request.followRedirects = false;
    request.headers
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
      ..contentType = ContentType.binary
      ..contentLength = length - offset;
    if (key != null && isAttachmentId(key)) {
      request.headers.set(attachmentIdempotencyKeyHeader, key);
    }
    if (resumable) {
      request.headers
        ..set('Upload-Length', length)
        ..set('Upload-Offset', offset);
    }
    var written = offset;
    await request.addStream(
      sealed.openRead(offset).map((chunk) {
        written += chunk.length;
        onProgress?.call(written);
        return chunk;
      }),
    );
    final response = await request.close().timeout(const Duration(minutes: 5));
    final body = await utf8.decoder.bind(response).join().timeout(_timeout);
    if (response.statusCode !=
        (resumable ? HttpStatus.ok : HttpStatus.created)) {
      if (resumable &&
          (response.statusCode == HttpStatus.notFound ||
              response.statusCode == HttpStatus.methodNotAllowed)) {
        throw const AttachmentTransportException(
          'resume endpoint changed; recheck upload status',
        );
      }
      throw AttachmentTransportException(
        'upload rejected',
        statusCode: response.statusCode,
      );
    }
    final json = jsonDecode(body) as Map;
    if (resumable && json['offset'] != length) {
      throw const AttachmentTransportException('upload incomplete');
    }
    return _uploaded(json, requireDeleteToken: resumable);
  });

  Future<({int offset, UploadedAttachment? completed})?> _uploadPosition(
    String token,
    String key,
    int length,
  ) async {
    final probe = await _client
        .getUrl(_baseUri.resolve('/api/v1/attachments/resume/status'))
        .timeout(_timeout);
    probe.followRedirects = false;
    probe.headers
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
      ..set(attachmentIdempotencyKeyHeader, key)
      ..set('Upload-Length', length);
    final status = await probe.close().timeout(_timeout);
    if (const bool.fromEnvironment('SECURECHAT_ATTACHMENT_RESUME_TRACE')) {
      debugPrint('SC-ATTACHMENT probe status=${status.statusCode}');
    }
    if (status.statusCode != HttpStatus.ok) {
      await status.drain<void>().timeout(_timeout);
      if (status.statusCode == HttpStatus.notFound ||
          status.statusCode == HttpStatus.methodNotAllowed)
        return null;
      throw AttachmentTransportException(
        'upload status unavailable',
        statusCode: status.statusCode,
      );
    }
    final state =
        jsonDecode(await utf8.decoder.bind(status).join().timeout(_timeout))
            as Map;
    final offset = state['offset'];
    if (offset is! int || offset < 0 || offset > length) {
      throw const AttachmentTransportException('invalid upload offset');
    }
    if (offset == length)
      return (
        offset: offset,
        completed: _uploaded(state, requireDeleteToken: true),
      );
    if (state['id'] != null || state['deleteToken'] != null) {
      throw const AttachmentTransportException('invalid partial upload');
    }
    return (offset: offset, completed: null);
  }

  UploadedAttachment _uploaded(Map json, {required bool requireDeleteToken}) {
    final id = json['id'];
    if (id is! String || !isAttachmentId(id)) {
      throw const AttachmentTransportException('invalid upload response');
    }
    final deleteToken = json['deleteToken'];
    final validToken = deleteToken is String && isAttachmentId(deleteToken)
        ? deleteToken
        : null;
    if (requireDeleteToken && validToken == null) {
      throw const AttachmentTransportException('invalid upload receipt');
    }
    return UploadedAttachment(id, deleteToken: validToken);
  }

  @override
  Future<void> delete(String id, String deleteToken) {
    if (!isAttachmentId(id) || !isAttachmentId(deleteToken)) {
      throw const AttachmentTransportException('invalid attachment id');
    }
    return _withAuth((token) async {
      final request = await _client
          .deleteUrl(_baseUri.resolve('/api/v1/attachments/$id'))
          .timeout(_timeout);
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(attachmentDeleteTokenHeader, deleteToken);
      final response = await request.close().timeout(_timeout);
      await response.drain<void>();
      // 404: ek zaten silinmis ya da suresi dolmus.
      if (response.statusCode != HttpStatus.noContent &&
          response.statusCode != HttpStatus.notFound) {
        throw AttachmentTransportException(
          'delete rejected',
          statusCode: response.statusCode,
        );
      }
    });
  }

  @override
  Future<void> download(
    String id,
    File target, {
    required int maxBytes,
    void Function(int receivedBytes)? onProgress,
  }) {
    if (!isAttachmentId(id)) {
      throw const AttachmentTransportException('invalid attachment id');
    }
    return _withAuth((token) async {
      final request = await _client
          .getUrl(_baseUri.resolve('/api/v1/attachments/$id'))
          .timeout(_timeout);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw AttachmentTransportException(
          'download rejected',
          statusCode: response.statusCode,
        );
      }
      if (response.contentLength > maxBytes) {
        await response.drain<void>();
        throw const AttachmentTransportException('attachment too large');
      }
      final partial = File('${target.path}.download');
      final sink = partial.openWrite();
      var received = 0;
      try {
        await sink.addStream(
          response.timeout(_timeout).map((chunk) {
            received += chunk.length;
            if (received > maxBytes) {
              throw const AttachmentTransportException('attachment too large');
            }
            onProgress?.call(received);
            return chunk;
          }),
        );
        await sink.close();
      } catch (_) {
        await sink.close();
        if (await partial.exists()) await partial.delete();
        rethrow;
      }
      await partial.rename(target.path);
    });
  }

  /// Gecersiz erisim jetonunda bir kez yenileyip tekrar dener.
  Future<T> _withAuth<T>(Future<T> Function(String token) send) async {
    final account = _currentAccount?.call();
    void checkAccount() {
      if (_currentAccount != null &&
          (account == null || _currentAccount() != account)) {
        throw const AttachmentTransportException('attachment session changed');
      }
    }

    checkAccount();
    final token = await _accessToken();
    checkAccount();
    if (token == null || token.isEmpty) {
      throw const AttachmentTransportException('not signed in');
    }
    try {
      return await send(token);
    } on AttachmentTransportException catch (error) {
      final refresh = _refreshAccessToken;
      if (error.statusCode != HttpStatus.unauthorized || refresh == null) {
        rethrow;
      }
      checkAccount();
      final renewed = await refresh();
      checkAccount();
      if (renewed == null || renewed.isEmpty) rethrow;
      return send(renewed);
    }
  }
}
