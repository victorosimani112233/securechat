import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/media/attachment_transport.dart';
import 'package:flutter_securechat/src/media/file_transfer_manager.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _InterruptibleSignaling extends InMemorySignalingService {
  int? dropAfterChunkIndex;
  bool allowReconnect = false;
  bool _dropped = false;
  int reconnectAttempts = 0;

  @override
  Future<bool> send(SignalMessage message) async {
    if (message is FileTransferSignal &&
        dropAfterChunkIndex != null &&
        message.chunkIndex > dropAfterChunkIndex! &&
        !_dropped) {
      _dropped = true;
      await disconnect();
      return false;
    }
    return super.send(message);
  }

  @override
  Future<bool> ensureConnected({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    reconnectAttempts++;
    if (allowReconnect && !currentStatus.isConnected) {
      await connect(
        userId: 'sender',
        url: 'wss://local.invalid',
        accessToken: 'test',
      );
      return true;
    }
    return currentStatus.isConnected;
  }
}

class _InterruptibleAttachmentTransport implements AttachmentTransport {
  bool failOnceWithDisconnect = true;
  bool failDownloadOnceWithDisconnect = false;
  final Map<String, Uint8List> stored = {};
  int uploadAttempts = 0;
  int downloadAttempts = 0;

  @override
  Future<UploadedAttachment> upload(
    File sealedFile, {
    String? idempotencyKey,
    void Function(int sentBytes)? onProgress,
  }) async {
    uploadAttempts++;
    if (failOnceWithDisconnect) {
      failOnceWithDisconnect = false;
      throw const SocketException('Connection reset by peer');
    }
    final bytes = await sealedFile.readAsBytes();
    final id = (idempotencyKey != null && idempotencyKey.length == 43)
        ? idempotencyKey
        : 'A' * 43;
    stored[id] = bytes;
    return UploadedAttachment(id, deleteToken: 'D' * 43);
  }

  @override
  Future<void> download(
    String id,
    File destination, {
    required int maxBytes,
    bool requireExactSize = false,
    void Function(int receivedBytes)? onProgress,
  }) async {
    downloadAttempts++;
    final data = stored[id];
    if (data == null) throw StateError('Not found: $id');
    if (data.length > maxBytes || (requireExactSize && data.length != maxBytes)) {
      throw const AttachmentTransportException('invalid download size');
    }
    if (failDownloadOnceWithDisconnect) {
      failDownloadOnceWithDisconnect = false;
      // Yarim kalmis indirme dosyasi yazip kanal kesilmesini simule et.
      await destination.writeAsBytes(data.sublist(0, data.length ~/ 2), flush: true);
      onProgress?.call(data.length ~/ 2);
      throw const SocketException('Connection reset mid-download');
    }
    await destination.writeAsBytes(data, flush: true);
    onProgress?.call(data.length);
  }

  @override
  Future<void> delete(String id, String deleteToken) async {
    stored.remove(id);
  }
}

void main() {
  test(
    'parcali aktarimin ortasinda kanal kalici kesilince net basarisiz doner ve takili kalmaz',
    () async {
      final dir = await Directory.systemTemp.createTemp('msj08_fail_');
      addTearDown(() => dir.delete(recursive: true));

      final signaling = _InterruptibleSignaling()
        ..dropAfterChunkIndex = 1
        ..allowReconnect = false;
      addTearDown(signaling.dispose);
      await signaling.connect(
        userId: 'sender',
        url: 'wss://local.invalid',
        accessToken: 'test',
      );

      final manager = FileTransferManager(
        signaling: signaling,
        crypto: LocalAeadCryptoService(SecretKey(List.filled(32, 3))),
        filesDirectory: dir,
        chunkSize: 16,
      );
      addTearDown(manager.dispose);

      final bytes = Uint8List.fromList(List<int>.generate(80, (i) => i & 0xff));
      final result = await manager.sendStream(
        localUserId: 'sender',
        recipientId: 'peer',
        stream: Stream.value(bytes),
        fileSize: bytes.length,
        fileName: 'kesilen.bin',
        mimeType: 'application/octet-stream',
      );

      expect(result, isA<FileTransferFailure>());
      expect((result as FileTransferFailure).message, contains('parca 3/5'));
      expect(manager.hasActiveTransfers, isFalse);
      expect(
        signaling.sentMessages.whereType<FileTransferSignal>().length,
        2,
      );
    },
  );

  test(
    'parcali aktarimin ortasinda kanal kesilip yeniden baglaninca kaldigi yerden tamamlanir',
    () async {
      final dir = await Directory.systemTemp.createTemp('msj08_resume_');
      addTearDown(() => dir.delete(recursive: true));

      final crypto = LocalAeadCryptoService(SecretKey(List.filled(32, 5)));
      final signaling = _InterruptibleSignaling()
        ..dropAfterChunkIndex = 1
        ..allowReconnect = true;
      addTearDown(signaling.dispose);
      await signaling.connect(
        userId: 'sender',
        url: 'wss://local.invalid',
        accessToken: 'test',
      );

      final sender = FileTransferManager(
        signaling: signaling,
        crypto: crypto,
        filesDirectory: Directory('${dir.path}/sender')..createSync(),
        chunkSize: 16,
      );
      addTearDown(sender.dispose);

      final receiverSignaling = InMemorySignalingService();
      addTearDown(receiverSignaling.dispose);
      await receiverSignaling.connect(
        userId: 'peer',
        url: 'wss://local.invalid',
        accessToken: 'test',
      );
      final receiver = FileTransferManager(
        signaling: receiverSignaling,
        crypto: crypto,
        filesDirectory: Directory('${dir.path}/receiver')..createSync(),
        chunkSize: 16,
      );
      addTearDown(receiver.dispose);

      final bytes = Uint8List.fromList(List<int>.generate(80, (i) => (i * 3) & 0xff));
      final result = await sender.sendStream(
        localUserId: 'sender',
        recipientId: 'peer',
        stream: Stream.value(bytes),
        fileSize: bytes.length,
        fileName: 'devam.bin',
        mimeType: 'application/octet-stream',
      );

      expect(result, isA<FileTransferSuccess>());
      expect(signaling.reconnectAttempts, greaterThanOrEqualTo(1));
      expect(sender.hasActiveTransfers, isFalse);

      final sentChunks = signaling.sentMessages
          .whereType<FileTransferSignal>()
          .toList();
      expect(sentChunks, hasLength(5));

      ReceivedFile? assembled;
      for (final chunk in sentChunks) {
        final incoming = FileTransferSignal.fromJson({
          ...chunk.toJson(),
          'senderId': 'peer',
          'recipientId': 'sender',
        });
        assembled = await receiver.receiveChunk(incoming);
      }
      expect(assembled, isNotNull);
      expect(await assembled!.file.readAsBytes(), bytes);
    },
  );

  test(
    'HTTP ek yuklemesinde kanal kesilince yeniden denenebilir doner ve baglanti gelince tamamlanir',
    () async {
      final dir = await Directory.systemTemp.createTemp('msj08_blob_');
      addTearDown(() => dir.delete(recursive: true));

      final crypto = LocalAeadCryptoService(SecretKey(List.filled(32, 9)));
      final signaling = InMemorySignalingService();
      addTearDown(signaling.dispose);
      await signaling.connect(
        userId: 'sender',
        url: 'wss://local.invalid',
        accessToken: 'test',
      );

      final transport = _InterruptibleAttachmentTransport();
      final outbox = <EncryptedSignalMessage>[];
      final settled = <(String, bool)>[];
      final done = Completer<void>();

      final manager = FileTransferManager(
        signaling: signaling,
        crypto: crypto,
        filesDirectory: dir,
        attachments: transport,
        canReceiveBlobs: (_) async => true,
        reliableSender: (signal, {required String messageId}) async {
          outbox.add(signal);
          return true;
        },
        outgoingBlobRetryDelays: const [Duration(hours: 1)],
      );
      addTearDown(manager.dispose);
      manager.setIncomingFilePersistence(
        onOutgoingBlobSettled: (id, {required bool succeeded}) async {
          settled.add((id, succeeded));
          if (!done.isCompleted) done.complete();
        },
      );

      final sourceFile = File('${dir.path}/rapor.bin');
      final payload = Uint8List.fromList(List<int>.generate(4096, (i) => i & 0xff));
      await sourceFile.writeAsBytes(payload, flush: true);

      final first = await manager.sendFile(
        localUserId: 'sender',
        recipientId: 'peer',
        file: sourceFile,
        fileName: 'rapor.bin',
        mimeType: 'application/octet-stream',
        originalMessageId: 'msj08-blob-1',
      );

      expect(first, isA<FileTransferFailure>());
      expect((first as FileTransferFailure).retryable, isTrue);
      expect(outbox, isEmpty);

      // Kanal kesilip yeniden baglaninca bekleyen yukleme kendiliginden tamamlanir.
      await signaling.disconnect();
      await signaling.connect(
        userId: 'sender',
        url: 'wss://local.invalid',
        accessToken: 'test',
      );
      await done.future.timeout(const Duration(seconds: 5));
      await manager.waitForIdle();

      expect(transport.uploadAttempts, 2);
      expect(outbox, hasLength(1));
      expect(settled, [('msj08-blob-1', true)]);
    },
  );

  test(
    'HTTP ek indirmesi ortasinda kanal kesilince yarim dosya temizlenir ve yeniden baglaninca tamamlanir',
    () async {
      final dir = await Directory.systemTemp.createTemp('msj08_dl_');
      addTearDown(() => dir.delete(recursive: true));

      final crypto = LocalAeadCryptoService(SecretKey(List.filled(32, 12)));
      final transport = _InterruptibleAttachmentTransport()
        ..failOnceWithDisconnect = false
        ..failDownloadOnceWithDisconnect = true;

      final senderSignaling = InMemorySignalingService();
      addTearDown(senderSignaling.dispose);
      await senderSignaling.connect(
        userId: 'sender',
        url: 'wss://local.invalid',
        accessToken: 'test',
      );
      final outbox = <EncryptedSignalMessage>[];
      final sender = FileTransferManager(
        signaling: senderSignaling,
        crypto: crypto,
        filesDirectory: Directory('${dir.path}/sender')..createSync(),
        attachments: transport,
        canReceiveBlobs: (_) async => true,
        reliableSender: (signal, {required String messageId}) async {
          outbox.add(signal);
          return true;
        },
      );
      addTearDown(sender.dispose);

      final sourceFile = File('${dir.path}/belge.bin');
      final payload = Uint8List.fromList(List<int>.generate(4096, (i) => (i * 7) & 0xff));
      await sourceFile.writeAsBytes(payload, flush: true);

      final sendResult = await sender.sendFile(
        localUserId: 'sender',
        recipientId: 'peer',
        file: sourceFile,
        fileName: 'belge.bin',
        mimeType: 'application/octet-stream',
        originalMessageId: 'msj08-dl-1',
      );
      expect(sendResult, isA<FileTransferSuccess>());
      final rawPointer = await crypto.decryptDirect(
        senderId: 'peer',
        envelope: outbox.single.envelope,
      );
      expect(rawPointer, startsWith(blobPointerPrefix));
      final pointerPayload = rawPointer.substring(blobPointerPrefix.length);

      final receiverSignaling = InMemorySignalingService();
      addTearDown(receiverSignaling.dispose);
      await receiverSignaling.connect(
        userId: 'peer',
        url: 'wss://local.invalid',
        accessToken: 'test',
      );
      final received = <ReceivedFile>[];
      final receiver = FileTransferManager(
        signaling: receiverSignaling,
        crypto: crypto,
        filesDirectory: Directory('${dir.path}/receiver')..createSync(),
        attachments: transport,
        blobDownloadDelays: const [Duration.zero],
      );
      addTearDown(receiver.dispose);
      receiver.setIncomingFilePersistence(
        isPersisted: (id) async =>
            received.any((r) => r.originalMessageId == id),
        persist: (file) async {
          received.add(file);
        },
      );

      await receiver.acceptBlobPointer(
        senderId: 'sender',
        groupId: null,
        payload: pointerPayload,
      );
      await receiver.waitForIdle();

      // Ilk indirme ortasinda kanal kesildi; yarim dosya teslim edilmemeli.
      expect(received, isEmpty);
      expect(transport.downloadAttempts, 1);

      // Kanal yeniden baglaninca bekleyen indirme kendiliginden tamamlanir.
      await receiverSignaling.disconnect();
      await receiverSignaling.connect(
        userId: 'peer',
        url: 'wss://local.invalid',
        accessToken: 'test',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await receiver.waitForIdle();

      expect(transport.downloadAttempts, 2);
      expect(received, hasLength(1));
      expect(await received.single.file.readAsBytes(), payload);
    },
  );
}
