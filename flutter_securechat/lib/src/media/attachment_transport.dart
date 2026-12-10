import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show debugPrint;

part 'attachment_prefetch.part.dart';
part 'attachment_range_download.part.dart';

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

  /// Eki [target]'a indirir. [maxBytes] ust sinirdir. [requireExactSize] ile
  /// bu uzunlugun tamamlanmasi gerekir.
  Future<void> download(
    String id,
    File target, {
    required int maxBytes,
    bool requireExactSize = false,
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

typedef _UploadPosition = ({
  int offset,
  List<int>? partOffsets,
  UploadedAttachment? completed,
});

class HttpAttachmentTransport implements AttachmentTransport {
  HttpAttachmentTransport({
    required Uri baseUri,
    required HttpClient client,
    required Future<String?> Function() accessToken,
    Directory? prefetchDirectory,
    String? Function()? currentAccount,
    Future<String?> Function()? refreshAccessToken,
  }) : _baseUri = baseUri,
       _client = client,
       _accessToken = accessToken,
       _prefetchDirectory = prefetchDirectory,
       _currentAccount = currentAccount,
       _refreshAccessToken = refreshAccessToken;

  final Uri _baseUri;
  final HttpClient _client;
  final Future<String?> Function() _accessToken;
  final String? Function()? _currentAccount;
  final Future<String?> Function()? _refreshAccessToken;

  static const _timeout = Duration(seconds: 30);
  static const overlapThreshold = 8 * 1024 * 1024;
  final Directory? _prefetchDirectory;
  bool get overlapEnabled => _prefetchDirectory != null;
  final _prefetches = <String, _PrefetchedPrefix>{};
  bool _prefetchClosed = false;
  Future<void>? _preparePrefetch;

  void prefetch(String id, String scope, int size) =>
      _startPrefetch(id, scope, size);

  Future<void> closePrefetch() async {
    _prefetchClosed = true;
    final entries = _prefetches.values.toList();
    _prefetches.clear();
    await Future.wait(entries.map(_discardQuietly));
  }

  @override
  Future<UploadedAttachment> upload(
    File sealed, {
    String? idempotencyKey,
    void Function(int sentBytes)? onProgress,
    void Function(String id, String scope)? onPrefetchReady,
  }) => _withAuth((token) async {
    final length = await sealed.length();
    final key = idempotencyKey;
    final position = key != null && isAttachmentId(key)
        ? await _uploadPosition(
            token,
            key,
            length,
            onPrefetchReady: onPrefetchReady,
          )
        : null;
    final resumable = position != null;
    final offset = position?.offset ?? 0;
    final parts = position?.partOffsets;
    final saved = parts == null ? offset : parts[0] + parts[1];
    if (resumable &&
        const bool.fromEnvironment('SECURECHAT_ATTACHMENT_RESUME_TRACE')) {
      debugPrint(
        'SC-ATTACHMENT resume offset=$saved remaining=${length - saved}',
      );
    }
    if (saved > 0) onProgress?.call(saved);
    final completed = position?.completed;
    if (completed != null) return completed;
    if (parts != null) {
      return _parallelUpload(sealed, token, key!, length, parts, onProgress);
    }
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
    final response = await _sendRange(
      request,
      sealed,
      offset,
      length,
      (sent) => onProgress?.call(offset + sent),
    );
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

  Future<HttpClientResponse> _sendRange(
    HttpClientRequest request,
    File sealed,
    int start,
    int end,
    void Function(int) onBytes,
  ) async {
    var sent = 0;
    try {
      await request.addStream(
        sealed.openRead(start, end).map((chunk) {
          sent += chunk.length;
          onBytes(sent);
          return chunk;
        }),
      );
      return await request.close().timeout(const Duration(minutes: 5));
    } catch (_) {
      request.abort();
      rethrow;
    }
  }

  Future<UploadedAttachment> _parallelUpload(
    File sealed,
    String token,
    String key,
    int length,
    List<int> offsets,
    void Function(int)? onProgress,
  ) async {
    final split = length ~/ 2;
    final progress = [...offsets];
    Future<void> sendPart(int part, int start, int end) async {
      final offset = offsets[part];
      if (start + offset == end) return;
      final request = await _client
          .postUrl(_baseUri.resolve('/api/v1/attachments/resume/part'))
          .timeout(_timeout);
      request.followRedirects = false;
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(attachmentIdempotencyKeyHeader, key)
        ..set('Upload-Length', length)
        ..set('Upload-Part', part)
        ..set('Upload-Offset', offset)
        ..contentType = ContentType.binary
        ..contentLength = end - start - offset;
      void track(int sent) {
        progress[part] = offset + sent;
        onProgress?.call(progress[0] + progress[1]);
      }

      final response = await _sendRange(
        request,
        sealed,
        start + offset,
        end,
        track,
      );
      await response.drain<void>().timeout(_timeout);
      if (response.statusCode == HttpStatus.notFound ||
          response.statusCode == HttpStatus.methodNotAllowed) {
        throw const AttachmentTransportException(
          'parallel endpoint changed; recheck upload status',
        );
      }
      if (response.statusCode != HttpStatus.noContent) {
        throw AttachmentTransportException(
          'part upload rejected',
          statusCode: response.statusCode,
        );
      }
    }

    await Future.wait([sendPart(0, 0, split), sendPart(1, split, length)]);
    final result = await _uploadPosition(token, key, length);
    return result?.completed ??
        (throw const AttachmentTransportException(
          'parallel upload incomplete',
        ));
  }

  Future<_UploadPosition?> _uploadPosition(
    String token,
    String key,
    int length, {
    void Function(String id, String scope)? onPrefetchReady,
  }) async {
    final probe = await _client
        .getUrl(_baseUri.resolve('/api/v1/attachments/resume/status'))
        .timeout(_timeout);
    probe.followRedirects = false;
    probe.headers
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
      ..set(attachmentIdempotencyKeyHeader, key)
      ..set('Upload-Length', length);
    if (length >= overlapThreshold) {
      probe.headers.set('Upload-Mode', 'parallel-2');
      if (onPrefetchReady != null) probe.headers.set('Upload-Prefetch', '1');
    }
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
        partOffsets: null,
        completed: _uploaded(state, requireDeleteToken: true),
      );
    if (state['id'] != null || state['deleteToken'] != null) {
      throw const AttachmentTransportException('invalid partial upload');
    }
    final parts = state['partOffsets'];
    if (parts == null) {
      final id = status.headers['x-attachment-prefetch-id']?.singleOrNull;
      final scope = status.headers['x-attachment-prefetch-scope']?.singleOrNull;
      if (id != null &&
          isAttachmentId(id) &&
          scope != null &&
          isAttachmentId(scope)) {
        onPrefetchReady?.call(id, scope);
      }
      return (offset: offset, partOffsets: null, completed: null);
    }
    final split = length ~/ 2;
    // parallel-2 offsets are relative to [0, split) and [split, length).
    if (parts case [final int head, final int tail]
        when length >= overlapThreshold &&
            head == offset &&
            head <= split &&
            tail >= 0 &&
            tail <= length - split) {
      return (offset: offset, partOffsets: [head, tail], completed: null);
    }
    throw const AttachmentTransportException('invalid parallel upload offsets');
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
    bool requireExactSize = false,
    bool canonicalOnly = false,
    void Function(int receivedBytes)? onProgress,
  }) {
    if (!isAttachmentId(id)) {
      throw const AttachmentTransportException('invalid attachment id');
    }
    return _withAuth((token) async {
      // Bind the prefix to this target and immutable blob without exposing the
      // server's download ID in a filename. Pre-resume files had no ID binding.
      final legacy = File('${target.path}.download');
      if (await legacy.exists()) await legacy.delete();
      final partialId = sha256.convert(
        utf8.encode('${target.uri.pathSegments.last}\u0000$id'),
      );
      final partial = File('${target.parent.path}/$partialId.download');
      final prefetched = _prefetches.remove(id);
      if (prefetched != null) {
        try {
          if (!canonicalOnly &&
              requireExactSize &&
              prefetched.size == maxBytes &&
              prefetched.account == _currentAccount?.call()) {
            await prefetched.adopt(partial);
          }
        } on IOException {
          // A speculative disk failure must not block normal delivery.
        } finally {
          await _discardQuietly(prefetched);
        }
      }
      final lanes = _rangeFiles(partial, maxBytes);
      if (canonicalOnly) {
        if (await partial.exists()) await partial.delete();
        await _removeRangeFiles(lanes);
      }
      var offset = await partial.exists() ? await partial.length() : 0;
      if (offset > maxBytes) {
        await partial.delete();
        offset = 0;
      }
      if (requireExactSize &&
          offset == maxBytes &&
          offset > 0 &&
          prefetched != null) {
        await _removeRangeFiles(lanes);
        await partial.rename(target.path);
        onProgress?.call(offset);
        return;
      }
      if (!canonicalOnly &&
          overlapEnabled &&
          requireExactSize &&
          maxBytes >= overlapThreshold &&
          (maxBytes - offset >= overlapThreshold ||
              await _hasRangeFiles(lanes)) &&
          await _downloadRanges(
            token,
            id,
            partial,
            target,
            offset,
            maxBytes,
            onProgress,
          )) {
        return;
      }
      final request = await _client
          .getUrl(_baseUri.resolve('/api/v1/attachments/$id'))
          .timeout(_timeout);
      request.followRedirects = false;
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (offset > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      }
      final response = await request.close().timeout(_timeout);
      final status = response.statusCode;
      if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
        await response.listen(null).cancel();
        if (status == HttpStatus.requestedRangeNotSatisfiable &&
            offset > 0 &&
            (!requireExactSize || offset == maxBytes) &&
            response.headers[HttpHeaders.contentRangeHeader]?.singleOrNull ==
                'bytes */$offset') {
          // A previous run closed the complete file before renaming it.
          await partial.rename(target.path);
          onProgress?.call(offset);
          return;
        }
        if ((status == HttpStatus.notFound ||
                status == HttpStatus.requestedRangeNotSatisfiable) &&
            await partial.exists()) {
          await partial.delete();
        }
        throw AttachmentTransportException(
          'download rejected',
          statusCode: status,
        );
      }
      var total = response.contentLength;
      if (status == HttpStatus.partialContent) {
        final size = _suffixTotal(response, offset);
        if (size == null ||
            size > maxBytes ||
            (requireExactSize && size != maxBytes)) {
          await response.listen(null).cancel();
          if (await partial.exists()) await partial.delete();
          throw const AttachmentTransportException('invalid download range');
        }
        total = size;
      } else {
        // Older servers ignore Range and send the complete representation.
        offset = 0;
      }
      final encoding = response.headers[HttpHeaders.contentEncodingHeader]
          ?.join(',');
      if (total > maxBytes ||
          (encoding != null && encoding.toLowerCase() != 'identity')) {
        await response.listen(null).cancel();
        throw const AttachmentTransportException(
          'invalid attachment representation',
        );
      }
      final RandomAccessFile output;
      try {
        output = await partial.open(
          mode: offset == 0 ? FileMode.write : FileMode.append,
        );
      } on FileSystemException {
        await response.listen(null).cancel();
        rethrow;
      }
      var received = offset;
      final limit = total < 0 ? maxBytes : total;
      try {
        if (offset > 0) onProgress?.call(offset);
        await for (final chunk in response.timeout(_timeout)) {
          received += chunk.length;
          if (received > limit) break;
          await output.writeFrom(chunk);
          onProgress?.call(received);
        }
      } finally {
        // Retain every written ciphertext byte across network errors and restarts.
        await output.close();
      }
      if (received > limit) {
        await partial.delete();
        throw const AttachmentTransportException('attachment too large');
      }
      if ((total >= 0 && received != total) ||
          (requireExactSize && received != maxBytes)) {
        throw const AttachmentTransportException('incomplete download');
      }
      await partial.rename(target.path);
    });
  }

  static final _downloadRange = RegExp(
    r'^bytes (\d+)-(\d+)/(\d+)$',
    caseSensitive: false,
  );

  static int? _suffixTotal(HttpClientResponse response, int offset) {
    final header =
        response.headers[HttpHeaders.contentRangeHeader]?.singleOrNull;
    final range = _downloadRange.firstMatch(header ?? '');
    if (offset == 0 || range == null) return null;
    final total = int.tryParse(range.group(3)!);
    if (total == null ||
        total <= offset ||
        int.tryParse(range.group(1)!) != offset ||
        int.tryParse(range.group(2)!) != total - 1 ||
        (response.contentLength >= 0 &&
            response.contentLength != total - offset)) {
      return null;
    }
    return total;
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
