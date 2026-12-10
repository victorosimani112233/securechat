import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/groups/private_group_route.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/media/attachment_transport.dart';
import 'package:flutter_securechat/src/media/file_transfer_manager.dart';
import 'package:flutter_securechat/src/media/media_vault.dart';
import 'package:flutter_securechat/src/media/peer_capabilities.dart';
import 'package:flutter_securechat/src/network/network_resilience.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/private_chat_control_support.dart';

/// Dosya bir kez muhurlenip HTTP ile yuklenir; alicilara yalniz sifreli
/// isaretci gider.
void main() {
  late Directory root;
  late LocalAeadCryptoService crypto;

  setUp(() async {
    root = Directory(
      await (await Directory.systemTemp.createTemp(
        'blob_attachment_',
      )).resolveSymbolicLinks(),
    );
    crypto = LocalAeadCryptoService(
      SecretKey(List<int>.generate(32, (index) => index + 3)),
    );
  });
  tearDown(() => root.delete(recursive: true));

  Uint8List payload(int length) =>
      Uint8List.fromList(List.generate(length, (i) => (i * 17 + 5) % 256));

  Future<InMemorySignalingService> socket(String user) async {
    final signaling = InMemorySignalingService();
    await signaling.connect(
      userId: user,
      url: 'wss://test.invalid',
      accessToken: 'token',
    );
    return signaling;
  }

  Future<File> picked(Uint8List data) async =>
      File('${root.path}/picked.bin')..writeAsBytesSync(data);

  test(
    'HTTP upload reports intermediate ciphertext bytes and preserves content',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
      });
      final expected = payload(512 * 1024);
      final file = await picked(expected);
      final body = BytesBuilder();
      final handling = server.first.then((request) async {
        await for (final chunk in request) {
          body.add(chunk);
        }
        request.response.statusCode = HttpStatus.created;
        request.response.write(jsonEncode({'id': 'A' * 43}));
        await request.response.close();
      });
      final transport = HttpAttachmentTransport(
        baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
        client: client,
        accessToken: () async => 'test',
      );
      final progress = <int>[];
      await transport.upload(file, onProgress: progress.add);
      await handling;
      expect(progress.first, lessThan(expected.length));
      expect(progress.last, expected.length);
      expect(body.takeBytes(), expected);
    },
  );

  test(
    'HTTP resume sends only the missing suffix and probes a lost final response',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
      });
      final bytes = payload(8 * 1024 * 1024);
      final file = await picked(bytes);
      final cutoff = bytes.length * 85 ~/ 100;
      final retained = BytesBuilder();
      final offsets = <int>[];
      final lengths = <int>[];
      var probes = 0;
      final key = 'K' * 43;
      server.listen((request) async {
        expect(request.headers.value('Authorization'), 'Bearer token');
        expect(request.headers.value(attachmentIdempotencyKeyHeader), key);
        expect(request.headers.value('Upload-Length'), '${bytes.length}');
        if (request.method == 'GET') {
          // A previous server ignores the negotiation header and keeps the serial protocol.
          expect(request.headers.value('Upload-Mode'), 'parallel-2');
          expect(request.uri.path, '/api/v1/attachments/resume/status');
          probes++;
          request.response.write(
            jsonEncode({
              'offset': retained.length,
              if (retained.length == bytes.length) ...{
                'id': 'A' * 43,
                'deleteToken': 'B' * 43,
              },
            }),
          );
          await request.response.close();
          return;
        }
        expect(request.uri.path, '/api/v1/attachments/resume');
        final offset = int.parse(request.headers.value('Upload-Offset')!);
        offsets.add(offset);
        lengths.add(request.contentLength);
        if (offset == 0) {
          await for (final chunk in request) {
            final remaining = cutoff - retained.length;
            if (chunk.length >= remaining) {
              retained.add(chunk.sublist(0, remaining));
              final socket = await request.response.detachSocket(
                writeHeaders: false,
              );
              socket.destroy();
              return;
            }
            retained.add(chunk);
          }
        } else {
          await for (final chunk in request) {
            retained.add(chunk);
          }
          // The server committed the upload but the client did not receive its receipt.
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.destroy();
        }
      });
      final transport = HttpAttachmentTransport(
        baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
        client: client,
        accessToken: () async => 'token',
      );
      Future<UploadedAttachment> upload() =>
          transport.upload(file, idempotencyKey: key);
      for (final expectedOffset in [cutoff, bytes.length]) {
        await expectLater(
          upload(),
          throwsA(anyOf(isA<HttpException>(), isA<SocketException>())),
        );
        expect(retained.length, expectedOffset);
      }
      expect((await upload()).id, 'A' * 43);
      expect(probes, 3);
      expect(offsets, [0, cutoff]);
      expect(lengths, [bytes.length, bytes.length - cutoff]);
      expect(retained.toBytes(), bytes);
    },
  );

  test(
    'large upload overlaps two HTTP connections and resumes only the missing bytes',
    () async {
      final data = Uint8List(8 * 1024 * 1024 + 1);
      for (var i = 0; i < data.length; i++) {
        data[i] = i % 251;
      }
      final file = await picked(data);
      final split = data.length ~/ 2;
      final received = Uint8List(data.length);
      final offsets = [0, 0];
      final posts = <(int, int)>[];
      final ports = <int>{};
      final bothConnected = Completer<void>();
      var loseReceipt = true;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer token',
        );
        expect(request.headers.value('Upload-Length'), '${data.length}');
        expect(request.headers.value(attachmentIdempotencyKeyHeader), 'P' * 43);
        if (request.method == 'GET') {
          expect(request.headers.value('Upload-Mode'), 'parallel-2');
          if (offsets[0] + offsets[1] == data.length) {
            if (loseReceipt) {
              loseReceipt = false;
              request.response.statusCode = HttpStatus.serviceUnavailable;
            } else {
              request.response.write(
                jsonEncode({
                  'offset': data.length,
                  'id': 'A' * 43,
                  'deleteToken': 'B' * 43,
                }),
              );
            }
          } else {
            request.response.write(
              jsonEncode({'offset': offsets[0], 'partOffsets': offsets}),
            );
          }
          await request.response.close();
          return;
        }
        expect(request.uri.path, '/api/v1/attachments/resume/part');
        final part = int.parse(request.headers.value('Upload-Part')!);
        final offset = int.parse(request.headers.value('Upload-Offset')!);
        final base = part == 0 ? 0 : split;
        final size = part == 0 ? split : data.length - split;
        expect(request.contentLength, size - offset);
        expect(offset, offsets[part]);
        posts.add((part, offset));
        ports.add(request.connectionInfo!.remotePort);
        if (ports.length == 2 && !bothConnected.isCompleted)
          bothConnected.complete();
        await bothConnected.future.timeout(const Duration(seconds: 5));
        const cutoff = 70001;
        await for (final chunk in request) {
          final stop =
              part == 0 &&
              offset == 0 &&
              offsets[part] + chunk.length >= cutoff;
          final count = stop ? cutoff - offsets[part] : chunk.length;
          final start = base + offsets[part];
          received.setRange(start, start + count, chunk);
          offsets[part] += count;
          if (stop) {
            (await request.response.detachSocket(
              writeHeaders: false,
            )).destroy();
            return;
          }
        }
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
      });
      Future<UploadedAttachment> upload(List<int> progress) async {
        final client = HttpClient();
        try {
          return await HttpAttachmentTransport(
            baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
            client: client,
            accessToken: () async => 'token',
          ).upload(file, idempotencyKey: 'P' * 43, onProgress: progress.add);
        } finally {
          client.close(force: true);
        }
      }

      await expectLater(upload([]), throwsA(isA<IOException>()));
      expect(offsets, [70001, data.length - split]);
      expect(posts, unorderedEquals([(0, 0), (1, 0)]));
      final progress = <int>[];
      await expectLater(
        upload(progress),
        throwsA(isA<AttachmentTransportException>()),
      );
      expect(progress.first, 70001 + data.length - split);
      expect(progress, orderedEquals([...progress]..sort()));
      expect(progress.last, data.length);
      expect((await upload([])).id, 'A' * 43);
      expect(posts.skip(2), [(0, 70001)]);
      expect(received, data);
    },
  );

  test(
    'invalid parallel offsets never start a body or trigger a serial fallback',
    () async {
      const length = 8 * 1024 * 1024;
      final file = File('${root.path}/large.blob');
      final handle = await file.open(mode: FileMode.write);
      await handle.truncate(length);
      await handle.close();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
      });
      final transport = HttpAttachmentTransport(
        baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
        client: client,
        accessToken: () async => 'token',
      );
      var invalid = <Object>[];
      server.listen((request) async {
        expect(request.method, 'GET');
        request.response.write(
          jsonEncode({'offset': 0, 'partOffsets': invalid}),
        );
        await request.response.close();
      });
      for (final value in <List<Object>>[
        [0],
        [1, 0],
        [0, -1],
        [0, length],
        [0, '0'],
      ]) {
        invalid = value;
        await expectLater(
          transport.upload(file, idempotencyKey: 'P' * 43),
          throwsA(isA<AttachmentTransportException>()),
        );
      }
    },
  );

  test(
    'legacy HTTP fallback only follows an unsupported status route',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
      });
      var probeStatus = HttpStatus.forbidden;
      var posts = 0;
      final bytes = payload(1024);
      server.listen((req) async {
        if (req.method == 'GET') {
          req.response.statusCode = probeStatus;
        } else {
          posts++;
          expect(req.uri.path, '/api/v1/attachments');
          expect(await req.expand((chunk) => chunk).toList(), bytes);
          req.response.statusCode = HttpStatus.created;
          req.response.write(jsonEncode({'id': 'A' * 43}));
        }
        await req.response.close();
      });
      final file = await picked(bytes);
      final transport = HttpAttachmentTransport(
        baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
        client: client,
        accessToken: () async => 'token',
      );
      Future<UploadedAttachment> upload() =>
          transport.upload(file, idempotencyKey: 'K' * 43);
      await expectLater(upload(), throwsA(isA<AttachmentTransportException>()));
      expect(posts, 0);
      probeStatus = HttpStatus.notFound;
      expect((await upload()).id, 'A' * 43);
      expect(posts, 1);
    },
  );

  test(
    'an account change during credential refresh never resumes under the new account',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
      });
      var probes = 0;
      var account = 'original';
      server.listen((request) async {
        probes++;
        expect(request.method, 'GET');
        expect(request.headers.value('Authorization'), 'Bearer original');
        request.response.statusCode = HttpStatus.unauthorized;
        await request.response.close();
      });
      final transport = HttpAttachmentTransport(
        baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
        client: client,
        currentAccount: () => account,
        accessToken: () async => account,
        refreshAccessToken: () async {
          account = 'next';
          return account;
        },
      );
      final file = await picked(payload(64));
      await expectLater(
        transport.upload(file, idempotencyKey: 'K' * 43),
        throwsA(isA<AttachmentTransportException>()),
      );
      expect(probes, 1);
    },
  );

  Future<FileTransferManager> manager(
    SignalingService signaling,
    String directory, {
    AttachmentTransport? transport,
    bool capable = true,
    Future<bool> Function(Set<String>)? canPrefetchBlobs,
    MediaVault? vault,
    List<(EncryptedSignalMessage, String)>? outbox,
    ReliableSignalSender? reliableSender,
    List<Duration> outgoingBlobRetryDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 15),
    ],
  }) async {
    final files = Directory('${root.path}/$directory')..createSync();
    final created = FileTransferManager(
      signaling: signaling,
      crypto: crypto,
      filesDirectory: files,
      vault: vault,
      attachments: transport,
      canReceiveBlobs: (_) async => capable,
      canPrefetchBlobs: canPrefetchBlobs,
      reliableSender:
          reliableSender ??
          (signal, {required messageId}) async {
            outbox?.add((signal, messageId));
            return true;
          },
      blobDownloadDelays: const [Duration.zero, Duration.zero],
      outgoingBlobRetryDelays: outgoingBlobRetryDelays,
    );
    addTearDown(created.dispose);
    return created;
  }

  // Test sifrelemesinde anahtar hedef etiketinden turetilir.
  Future<String> pointerOf(EncryptedSignalMessage wire) async {
    final plaintext = await crypto.decryptDirect(
      senderId: wire.recipientId,
      envelope: wire.envelope,
    );
    expect(plaintext, startsWith(blobPointerPrefix));
    return plaintext.substring(blobPointerPrefix.length);
  }

  Iterable<File> pendingIn(String directory) {
    final staging = Directory('${root.path}/$directory/incoming_blobs');
    if (!staging.existsSync()) return const [];
    return staging.listSync().whereType<File>().where(
      (file) => file.path.endsWith('.pending'),
    );
  }

  test(
    'recovers existing v1 upload and download queues after an upgrade',
    () async {
      const messageId = 'queued-before-update';
      // Önceki sürümün bu mesaj için kullandığı disk kimlikleri.
      const jobId =
          'ob-780ef5ebe879544b386f5fcb11aa978515a0d7c644fa934222e070638c6c5690';
      const transferId =
          'bp-c6b3d8d319119975a36960e831408fc88edd944040a03e53422a29d30e3c04c4';
      final id = 'a' * 43;
      final deleteToken = 'd' * 43;
      final key = base64Encode(List.filled(32, 7));
      final data = payload(32);
      final server = _MemoryTransport();
      final outbox = <(EncryptedSignalMessage, String)>[];
      final sender = await manager(
        await socket('me'),
        'sender',
        transport: server,
        outbox: outbox,
      );
      final vault = MediaVault(
        keyBytes: List.filled(32, 9),
        mediaDirectory: Directory('${root.path}/receiver'),
      );
      final receiver = await manager(
        await socket('peer'),
        'receiver',
        transport: server,
        vault: vault,
      );

      // Eski disk biçimini, güncel kayıt kodunu kullanmadan oluştur.
      final pendingUpload = File(
        '${root.path}/sender/outgoing_blobs/$jobId.pending',
      );
      await pendingUpload.parent.create(recursive: true);
      final sealedData = await vault.sealBytes(data);
      await pendingUpload.writeAsString(
        await crypto.encryptStorageJson(
          jsonEncode({
            'v': 1,
            'jobId': jobId,
            'localUserId': 'me',
            'recipientId': 'peer',
            'recipients': ['peer'],
            'messageId': messageId,
            'fileName': 'report.pdf',
            'mimeType': 'application/pdf',
            'fileSize': data.length,
            'sealedSize': sealedData.length,
            'key': key,
            'uploadKey': 'u' * 43,
            'uploaded': {'id': id, 'del': deleteToken},
          }),
        ),
      );
      final pointer = {
        'v': 1,
        'id': id,
        'key': key,
        'size': sealedData.length,
        'del': deleteToken,
        'manifest': {
          'v': 2,
          'name': 'report.pdf',
          'mime': 'application/pdf',
          'size': data.length,
          'messageId': messageId,
          'viewOnce': false,
        },
      };
      final verified = File('${root.path}/receiver/received_files/report.pdf');
      await verified.parent.create(recursive: true);
      await verified.writeAsBytes(sealedData);
      final pendingDownload = File(
        '${root.path}/receiver/incoming_blobs/$transferId.pending',
      );
      await pendingDownload.parent.create(recursive: true);
      await pendingDownload.writeAsString(
        await crypto.encryptStorageJson(
          jsonEncode({
            'senderId': 'me',
            'groupId': null,
            'pointer': pointer,
            'stagedOutput': verified.path,
          }),
        ),
      );

      expect(await sender.hasPendingOutgoingAttachment(messageId), isTrue);
      await sender.retryPendingOutgoingBlobs();
      expect(server.uploadAttempts, 0);
      final (message, deliveredId) = outbox.single;
      expect(deliveredId, messageId);
      expect(message.recipientId, 'peer');
      expect(jsonDecode(await pointerOf(message)), pointer);
      expect(await pendingUpload.exists(), isFalse);

      final files = <ReceivedFile>[];
      receiver.receivedFiles.listen(files.add);
      await receiver.retryPendingBlobs();
      await receiver.waitForIdle();
      expect(server.downloadCount, 0);
      expect(files.single.transferId, transferId);
      expect(files.single.originalMessageId, messageId);
      expect(files.single.file.path, verified.path);
      expect(
        await (await vault.openForUse(files.single.file)).readAsBytes(),
        data,
      );
      expect(await pendingDownload.exists(), isFalse);
      expect(server.deleteAttempts, [id]);
    },
  );

  test('a file is uploaded once and the pointer goes to the outbox', () async {
    final server = _MemoryTransport();
    final signaling = await socket('me');
    final outbox = <(EncryptedSignalMessage, String)>[];
    final sender = await manager(
      signaling,
      'sender',
      transport: server,
      outbox: outbox,
    );
    final data = payload(300 * 1024);

    final result = await sender.sendFile(
      localUserId: 'me',
      recipientId: 'peer',
      file: await picked(data),
      mimeType: 'application/pdf',
      fileName: 'rapor.pdf',
      caption: 'gizli not',
      originalMessageId: 'media-1',
    );

    expect(result, isA<FileTransferSuccess>());
    expect(server.blobs, hasLength(1));
    final uploaded = server.blobs.values.single;
    // Sunucu muhurlu baytlari gorur; ne icerik ne ad ne not.
    expect(
      await MediaVault.isSealed(
        File('${root.path}/x')..writeAsBytesSync(uploaded),
      ),
      isTrue,
    );
    expect(String.fromCharCodes(uploaded), isNot(contains('rapor')));
    // Isaretci dosya cercevesiyle degil, teslim onayli mesajla gider.
    expect(signaling.sentMessages.whereType<FileTransferSignal>(), isEmpty);
    final (wire, messageId) = outbox.single;
    expect(messageId, 'media-1');
    expect(wire.recipientId, 'peer');
    expect(wire.deliveryId, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    expect(wire.toJson().toString(), isNot(contains('rapor')));

    final vault = MediaVault(
      keyBytes: List.filled(32, 9),
      mediaDirectory: Directory('${root.path}/receiver'),
    );
    final receiver = await manager(
      await socket('me'),
      'receiver',
      transport: server,
      vault: vault,
    );
    final delivered = receiver.receivedFiles.first;
    expect(
      await receiver.acceptBlobPointer(
        senderId: 'peer',
        groupId: null,
        payload: await pointerOf(wire),
      ),
      'media-1',
    );
    final received = await delivered;
    expect(received.fileName, 'rapor.pdf');
    expect(received.caption, 'gizli not');
    expect(received.fileSize, data.length);
    expect(received.originalMessageId, 'media-1');
    // Alinan kopya yerel anahtarla muhurlu; acinca ayni icerik.
    expect(await MediaVault.isSealed(received.file), isTrue);
    final opened = await vault.openForUse(received.file);
    expect(opened.readAsBytesSync(), data);
    await receiver.waitForIdle();
    expect(pendingIn('receiver'), isEmpty);
  });

  Future<(_MemoryTransport, String)> sentPointer({
    bool issuesDeleteTokens = true,
    int payloadSize = 5000,
  }) async {
    final server = _MemoryTransport(issuesDeleteTokens: issuesDeleteTokens);
    final outbox = <(EncryptedSignalMessage, String)>[];
    final sender = await manager(
      await socket('me'),
      'sender',
      transport: server,
      outbox: outbox,
    );
    await sender.sendFile(
      localUserId: 'me',
      recipientId: 'peer',
      file: await picked(payload(payloadSize)),
      mimeType: 'image/jpeg',
      originalMessageId: 'media-del',
    );
    return (server, await pointerOf(outbox.single.$1));
  }

  for (final scenario in [
    'resume',
    'old server',
    'wrong offset',
    'short chunked response',
    'tampered suffix',
    'expired',
  ]) {
    test('interrupted HTTP download after receiver restart: $scenario', () async {
      const size = 180000;
      const cutoff = 70321; // Inside the second AEAD record.
      final (store, pointer) = await sentPointer(
        issuesDeleteTokens: false,
        payloadSize: size,
      );
      final ciphertext = store.blobs.values.single;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final ranges = <String?>[];
      var restarted = false;
      server.listen((request) async {
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer token',
        );
        ranges.add(request.headers.value(HttpHeaders.rangeHeader));
        if (ranges.length == 1) {
          if (scenario == 'short chunked response') {
            request.response.add(ciphertext.sublist(0, cutoff));
            await request.response.close();
            return;
          }
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.add(
            ascii.encode(
              'HTTP/1.1 200 OK\r\nContent-Length: ${ciphertext.length}\r\n\r\n',
            ),
          );
          socket.add(ciphertext.sublist(0, cutoff));
          await socket.flush();
          await socket.close();
          return;
        }
        final response = request.response;
        if (!restarted) {
          response.statusCode = HttpStatus.serviceUnavailable;
        } else if (scenario == 'expired') {
          response.statusCode = HttpStatus.notFound;
        } else if (scenario == 'old server' || ranges.last == null) {
          response.contentLength = ciphertext.length;
          response.add(ciphertext);
        } else {
          final suffix = ciphertext.sublist(cutoff);
          if (scenario == 'tampered suffix') suffix[0] ^= 1;
          response.statusCode = HttpStatus.partialContent;
          final start = scenario == 'wrong offset' ? cutoff - 1 : cutoff;
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-${ciphertext.length - 1}/${ciphertext.length}',
          );
          response.contentLength = suffix.length;
          response.add(suffix);
        }
        await response.close();
      });

      final vault = MediaVault(
        keyBytes: List.filled(32, 7),
        mediaDirectory: Directory('${root.path}/receiver'),
      );
      Future<FileTransferManager> openReceiver() async {
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        return manager(
          await socket('peer'),
          'receiver',
          vault: vault,
          transport: HttpAttachmentTransport(
            baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
            client: client,
            accessToken: () async => 'token',
          ),
        );
      }

      final first = await openReceiver();
      await first.acceptBlobPointer(
        senderId: 'me',
        groupId: null,
        payload: pointer,
      );
      await first.waitForIdle();
      await first.dispose();
      final staging = pendingIn('receiver').single.parent;
      final prefix = staging.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.download'),
      );
      expect(await prefix.readAsBytes(), ciphertext.sublist(0, cutoff));

      restarted = true;
      final second = await openReceiver();
      final delivered = <ReceivedFile>[];
      second.receivedFiles.listen(delivered.add);
      await second.retryPendingBlobs();
      await second.waitForIdle();
      expect(ranges, [
        null,
        'bytes=$cutoff-',
        'bytes=$cutoff-',
        if (scenario == 'wrong offset') null,
      ]);
      expect(staging.listSync(), isEmpty);
      if (scenario == 'expired' || scenario == 'tampered suffix') {
        expect(delivered, isEmpty);
      } else {
        final stored = delivered.single.file;
        expect(await MediaVault.isSealed(stored), isTrue);
        expect(
          await (await vault.openForUse(stored)).readAsBytes(),
          payload(size),
        );
      }
    });
  }

  for (final canonicalValid in [true, false]) {
    test(
      'a corrupt range is rechecked once, canonical valid=$canonicalValid',
      () async {
        const size = 8 * 1024 * 1024;
        final (store, pointer) = await sentPointer(
          issuesDeleteTokens: false,
          payloadSize: size,
        );
        final sealed = store.blobs.values.single;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final client = HttpClient();
        addTearDown(() async {
          client.close(force: true);
          await server.close(force: true);
        });
        var ranges = 0, fullGets = 0;
        server.listen((request) async {
          final range = request.headers.value(HttpHeaders.rangeHeader);
          if (range == null) {
            fullGets++;
            final bytes = Uint8List.fromList(sealed);
            if (!canonicalValid) bytes[bytes.length - 1] ^= 1;
            request.response.contentLength = bytes.length;
            request.response.add(bytes);
          } else {
            ranges++;
            final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
            final start = int.parse(match[1]!), end = int.parse(match[2]!);
            final bytes = sealed.sublist(start, end + 1);
            if (end + 1 == sealed.length) bytes[bytes.length - 1] ^= 1;
            request.response.statusCode = HttpStatus.partialContent;
            request.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/${sealed.length}',
            );
            request.response.contentLength = bytes.length;
            request.response.add(bytes);
          }
          await request.response.close();
        });
        final receiver = await manager(
          await socket('peer'),
          'checked-rx',
          transport: HttpAttachmentTransport(
            baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
            client: client,
            accessToken: () async => 'test',
            prefetchDirectory: Directory('${root.path}/scratch'),
          ),
        );
        final files = <ReceivedFile>[];
        final events = receiver.receivedFiles.listen(files.add);
        addTearDown(events.cancel);
        await receiver.acceptBlobPointer(
          senderId: 'me',
          groupId: null,
          payload: pointer,
        );
        await receiver.waitForIdle();
        expect(ranges, 4);
        expect(fullGets, 1);
        if (canonicalValid) {
          expect(await files.single.file.readAsBytes(), payload(size));
        } else {
          expect(files, isEmpty);
        }
      },
    );
  }

  test('the 1:1 receiver deletes the attachment once it is verified', () async {
    final (server, pointer) = await sentPointer();
    expect(jsonDecode(pointer), containsPair('del', isA<String>()));
    final receiver = await manager(
      await socket('me'),
      'receiver',
      transport: server,
    );
    final delivered = receiver.receivedFiles.first;
    await receiver.acceptBlobPointer(
      senderId: 'peer',
      groupId: null,
      payload: pointer,
    );
    await delivered;
    await receiver.waitForIdle();
    // Sifreli kopya TTL'i beklemeden sunucudan kalkar.
    expect(server.blobs, isEmpty);
  });

  test('a group pointer never deletes the shared attachment', () async {
    final (server, pointer) = await sentPointer();
    final receiver = await manager(
      await socket('me'),
      'receiver',
      transport: server,
    );
    final delivered = receiver.receivedFiles.first;
    // Diger uyeler henuz indirmemis olabilir.
    await receiver.acceptBlobPointer(
      senderId: 'peer',
      groupId: 'group-1',
      payload: pointer,
    );
    await delivered;
    await receiver.waitForIdle();
    expect(server.deleteAttempts, isEmpty);
    expect(server.blobs, hasLength(1));
  });

  test('a server without delete tokens keeps the old pointer', () async {
    final (server, pointer) = await sentPointer(issuesDeleteTokens: false);
    expect(jsonDecode(pointer), isNot(contains('del')));
    final receiver = await manager(
      await socket('me'),
      'receiver',
      transport: server,
    );
    final delivered = receiver.receivedFiles.first;
    await receiver.acceptBlobPointer(
      senderId: 'peer',
      groupId: null,
      payload: pointer,
    );
    await delivered;
    await receiver.waitForIdle();
    expect(server.deleteAttempts, isEmpty);
  });

  test('a malformed delete token makes the pointer invalid', () async {
    final (server, pointer) = await sentPointer();
    final receiver = await manager(
      await socket('me'),
      'receiver',
      transport: server,
    );
    final tampered = (jsonDecode(pointer) as Map)..['del'] = '../x';
    await expectLater(
      receiver.acceptBlobPointer(
        senderId: 'peer',
        groupId: null,
        payload: jsonEncode(tampered),
      ),
      throwsFormatException,
    );
  });

  test('the pointer stays in the outbox until the receipt arrives', () async {
    final database = await SecureChatDatabase.open(
      file: File('${root.path}/outbox-db'),
      crypto: crypto,
    );
    addTearDown(database.close);
    await database.conversations.insert(
      const ConversationEntity(
        id: 'peer',
        peerId: 'peer',
        peerName: 'Peer',
        peerPhone: '',
      ),
    );
    await database.messages.insert(
      const MessageEntity(
        id: 'media-2',
        conversationId: 'peer',
        senderId: 'me',
        content: 'photo',
        contentType: StorageMessageContentType.image,
        timestamp: 1,
        status: StorageMessageStatus.sending,
        isOutgoing: true,
      ),
    );
    final signaling = await socket('me');
    final queue = OfflineMessageQueue(database: database, signaling: signaling);
    addTearDown(queue.close);
    final server = _MemoryTransport();
    final sender = await manager(
      signaling,
      'sender',
      transport: server,
      reliableSender: queue.sendReliably,
    );
    final file = await picked(payload(4000));
    // Soket gonderimi basarili olsa da kayit makbuza kadar kalir: alici
    // cevrimdisiysa kuyruk yeniden gonderir.
    expect(
      await sender.sendFile(
        localUserId: 'me',
        recipientId: 'peer',
        file: file,
        mimeType: 'image/png',
        originalMessageId: 'media-2',
      ),
      isA<FileTransferSuccess>(),
    );
    final pending = await database.pendingSignals.getAll();
    expect(pending.single.messageId, 'media-2');
    expect(pending.single.recipientId, 'peer');
    expect(pending.single.retainUntilReceipt, isTrue);
    expect(pending.single.encodedSignal, isNot(contains(blobPointerPrefix)));

    await queue.acknowledgeReceipt('media-2', 'peer');
    expect(await database.pendingSignals.getAll(), isEmpty);
  });

  test('without a message id the chunked transfer is used', () async {
    final server = _MemoryTransport();
    final signaling = await socket('me');
    final outbox = <(EncryptedSignalMessage, String)>[];
    final sender = await manager(
      signaling,
      'sender',
      transport: server,
      outbox: outbox,
    );
    final result = await sender.sendFile(
      localUserId: 'me',
      recipientId: 'peer',
      file: await picked(payload(5000)),
      mimeType: 'application/pdf',
    );
    expect(result, isA<FileTransferSuccess>());
    expect(server.blobs, isEmpty);
    expect(outbox, isEmpty);
  });

  test('peers without the capability get the chunked transfer', () async {
    final server = _MemoryTransport();
    final signaling = await socket('me');
    final sender = await manager(
      signaling,
      'sender',
      transport: server,
      capable: false,
    );
    final result = await sender.sendFile(
      localUserId: 'me',
      recipientId: 'peer',
      file: await picked(payload(5000)),
      mimeType: 'application/pdf',
      originalMessageId: 'media-3',
    );
    expect(result, isA<FileTransferSuccess>());
    expect(server.blobs, isEmpty);
    expect(
      signaling.sentMessages.whereType<FileTransferSignal>().single.encryption,
      FileTransferManager.directWireVersion,
    );
  });

  test(
    'a server without attachments falls back before sending anything',
    () async {
      final server = _MemoryTransport()..rejectUpload = 404;
      final signaling = await socket('me');
      final outbox = <(EncryptedSignalMessage, String)>[];
      final sender = await manager(
        signaling,
        'sender',
        transport: server,
        outbox: outbox,
      );
      final result = await sender.sendFile(
        localUserId: 'me',
        recipientId: 'peer',
        file: await picked(payload(5000)),
        mimeType: 'application/pdf',
        originalMessageId: 'media-4',
      );
      expect(result, isA<FileTransferSuccess>());
      expect(outbox, isEmpty);
      expect(
        signaling.sentMessages.whereType<FileTransferSignal>(),
        isNotEmpty,
      );
    },
  );

  test('a failed download is kept and retried later', () async {
    final server = _MemoryTransport();
    final outbox = <(EncryptedSignalMessage, String)>[];
    final sender = await manager(
      await socket('me'),
      'sender',
      transport: server,
      outbox: outbox,
    );
    final data = payload(70 * 1024);
    await sender.sendFile(
      localUserId: 'me',
      recipientId: 'peer',
      file: await picked(data),
      mimeType: 'image/png',
      fileName: 'foto.png',
      originalMessageId: 'media-5',
    );

    final receiver = await manager(
      await socket('me'),
      'receiver',
      transport: server,
    );
    final delivered = <ReceivedFile>[];
    receiver.receivedFiles.listen(delivered.add);
    server.failDownloads = true;
    // Indirme olmasa da isaretci kaydedilir; makbuz gonderilebilir.
    expect(
      await receiver.acceptBlobPointer(
        senderId: 'peer',
        groupId: null,
        payload: await pointerOf(outbox.single.$1),
      ),
      'media-5',
    );
    await receiver.waitForIdle();
    expect(delivered, isEmpty);
    final pending = pendingIn('receiver');
    expect(pending, hasLength(1));
    // Isaretci (anahtar dahil) diske duz yazilmaz.
    expect(pending.single.readAsStringSync(), isNot(contains('foto.png')));

    server.failDownloads = false;
    await receiver.retryPendingBlobs();
    expect(delivered.single.file.readAsBytesSync(), data);
    expect(
      Directory('${root.path}/receiver/incoming_blobs').listSync(),
      isEmpty,
    );
  });

  test('a tampered attachment is rejected and not retried', () async {
    final server = _MemoryTransport();
    final outbox = <(EncryptedSignalMessage, String)>[];
    final sender = await manager(
      await socket('me'),
      'sender',
      transport: server,
      outbox: outbox,
    );
    await sender.sendFile(
      localUserId: 'me',
      recipientId: 'peer',
      file: await picked(payload(10000)),
      mimeType: 'application/pdf',
      originalMessageId: 'media-6',
    );
    final id = server.blobs.keys.single;
    final bytes = server.blobs[id]!;
    bytes[bytes.length - 20] ^= 0x01;

    final receiver = await manager(
      await socket('me'),
      'receiver',
      transport: server,
    );
    final delivered = <ReceivedFile>[];
    receiver.receivedFiles.listen(delivered.add);
    await receiver.acceptBlobPointer(
      senderId: 'peer',
      groupId: null,
      payload: await pointerOf(outbox.single.$1),
    );
    await receiver.waitForIdle();
    expect(delivered, isEmpty);
    expect(pendingIn('receiver'), isEmpty);
    expect(
      Directory('${root.path}/receiver/received_files').existsSync()
          ? Directory('${root.path}/receiver/received_files').listSync()
          : const [],
      isEmpty,
    );
  });

  test('a malformed pointer is refused', () async {
    final receiver = await manager(
      await socket('me'),
      'receiver',
      transport: _MemoryTransport(),
    );
    for (final payload in ['{', '[]', '{"v":1}']) {
      await expectLater(
        receiver.acceptBlobPointer(
          senderId: 'peer',
          groupId: null,
          payload: payload,
        ),
        throwsFormatException,
      );
    }
    expect(pendingIn('receiver'), isEmpty);
  });

  test('a group file is uploaded once for every member', () async {
    crypto = _GroupAttachmentCrypto();
    final server = _MemoryTransport();
    final outbox = <(EncryptedSignalMessage, String)>[];
    final signaling = await socket('me');
    final sender = await manager(
      signaling,
      'sender',
      transport: server,
      outbox: outbox,
    );
    final result = await sender.sendFile(
      localUserId: 'me',
      recipientId: 'group-1',
      file: await picked(payload(200 * 1024)),
      mimeType: 'video/mp4',
      isGroup: true,
      groupMembers: const ['me', 'a', 'b', 'c'],
      originalMessageId: 'media-g',
    );
    expect(result, isA<FileTransferSuccess>());
    expect(server.blobs, hasLength(1));
    expect(outbox.map((entry) => entry.$2).toSet(), {'media-g'});
    final messages = outbox.map((entry) => entry.$1).toList();
    expect(messages.map((message) => message.suppressPush), [
      true,
      true,
      true,
      false,
      false,
      false,
    ]);
    expect(
      messages.map((message) => message.deliveryId),
      everyElement(isNotNull),
    );
    expect(messages.map((message) => message.deliveryId).toSet(), hasLength(6));
    final keys = messages.take(3);
    expect(keys.map((message) => message.recipientId), ['a', 'b', 'c']);
    for (final key in keys) {
      expect(key.soundTag, isNull);
      expect(
        await crypto.decryptDirect(
          senderId: key.recipientId,
          envelope: key.envelope,
        ),
        'test-sender-key:group-1:me',
      );
    }
    final deliveries = messages.skip(3);
    expect(deliveries.map((message) => message.recipientId), ['a', 'b', 'c']);
    final groupEnvelopes = <String>{};
    for (final message in deliveries) {
      expect(message.soundTag, isNotNull);
      final plaintext = await crypto.decryptDirect(
        senderId: message.recipientId,
        envelope: message.envelope,
      );
      final route = await decodePrivateGroupRoute(plaintext);
      expect(route.groupId, 'group-1');
      groupEnvelopes.add(route.groupEnvelope);
    }
    final pointer = await crypto.decryptGroup(
      senderId: 'me',
      groupId: 'group-1',
      envelope: groupEnvelopes.single,
    );
    expect(pointer, startsWith(blobPointerPrefix));
    final data = jsonDecode(pointer.substring(blobPointerPrefix.length)) as Map;
    expect(data['id'], server.blobs.keys.single);
    expect(data.containsKey('del'), isFalse);
    expect(data['manifest']['messageId'], 'media-g');
    expect(signaling.sentMessages.whereType<FileTransferSignal>(), isEmpty);
  });

  test('receipts announce and withdraw the capability', () async {
    final database = await SecureChatDatabase.open(
      file: File('${root.path}/db'),
      crypto: crypto,
    );
    addTearDown(database.close);
    final capabilities = PeerCapabilities(database.cryptoState);
    await capabilities.record('a', localPeerCapabilities);
    await capabilities.record('b', localPeerCapabilities);
    expect(
      await capabilities.allSupport({'a', 'b'}, blobAttachmentCapability),
      isTrue,
    );
    // Yalniz ilk HTTP surumunu bildiren isaretciyi mesajla alamaz.
    await capabilities.record('b', const [legacyBlobAttachmentCapability]);
    expect(
      await capabilities.allSupport({'a', 'b'}, blobAttachmentCapability),
      isFalse,
    );
    // Eski surume donen kisi yetenegi kaybeder.
    await capabilities.record('a', const []);
    expect(
      await capabilities.allSupport({'a'}, blobAttachmentCapability),
      isFalse,
    );
    expect(
      await capabilities.allSupport(const {}, blobAttachmentCapability),
      isFalse,
    );

    final receipt = DeliveryReceiptSignal(
      senderId: 'a',
      recipientId: 'me',
      timestamp: DateTime(2026),
      messageId: 'm',
      status: 'DELIVERED',
      capabilities: localPeerCapabilities,
    );
    final decoded =
        SignalMessage.decode(receipt.encode()) as DeliveryReceiptSignal;
    expect(decoded.capabilities, localPeerCapabilities);
    final legacy = Map.of(receipt.toJson())..remove('capabilities');
    expect(DeliveryReceiptSignal.fromJson(legacy).capabilities, isEmpty);
  });

  group('incoming pointer', () {
    late SecureChatDatabase database;
    late InMemorySignalingService signaling;
    final failures = <Object>[];
    setUp(failures.clear);

    Future<IncomingMessageHandler> handler(
      BlobPointerReceiver? accept, {
      void Function(AttachmentPrefetchSignal)? onPrefetch,
      Future<void> Function(String)? onUndecryptable,
    }) async {
      database = await SecureChatDatabase.open(
        file: File('${root.path}/handler-db'),
        crypto: crypto,
      );
      addTearDown(database.close);
      signaling = await socket('me');
      final created = IncomingMessageHandler(
        signaling: signaling,
        crypto: crypto,
        database: database,
        session: SessionStore(userId: 'me', accessToken: 'token'),
        acceptBlobPointer: accept,
        onAttachmentPrefetch: onPrefetch,
        onUndecryptableMessage: onUndecryptable,
        onAsyncFailure: (operation, error, stackTrace) async {
          failures.add('$operation $error\n$stackTrace');
        },
      )..start();
      addTearDown(created.close);
      return created;
    }

    Future<EncryptedSignalMessage> incomingPointer(String messageId) async {
      final server = _MemoryTransport();
      final outbox = <(EncryptedSignalMessage, String)>[];
      final sender = await manager(
        await socket('peer'),
        'peer-$messageId',
        transport: server,
        outbox: outbox,
      );
      await sender.sendFile(
        localUserId: 'peer',
        recipientId: 'me',
        file: await picked(payload(3000)),
        mimeType: 'image/png',
        originalMessageId: messageId,
      );
      return EncryptedSignalMessage(
        senderId: 'peer',
        recipientId: 'me',
        timestamp: DateTime.now(),
        envelope: outbox.single.$1.envelope,
        deliveryToken: List.filled(43, 'P').join(),
      );
    }

    test(
      'only the final pointer enters the outbox or produces a receipt',
      () async {
        final hints = <AttachmentPrefetchSignal>[];
        final pointers = <String>[];
        final incoming = await handler(({
          required senderId,
          required groupId,
          required payload,
        }) async {
          pointers.add(payload);
          return 'media-overlap';
        }, onPrefetch: hints.add);
        final peer = await socket('peer');
        final outbox = <(EncryptedSignalMessage, String)>[];
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final client = HttpClient();
        final completeUpload = Completer<void>();
        addTearDown(() async {
          if (!completeUpload.isCompleted) completeUpload.complete();
          client.close(force: true);
          await server.close(force: true);
        });
        final id = 'a' * 43, scope = 'b' * 43;
        server.listen((request) async {
          if (request.uri.path.endsWith('/status')) {
            expect(request.headers.value('Upload-Prefetch'), '1');
            request.response.headers.set('X-Attachment-Prefetch-Id', id);
            request.response.headers.set('X-Attachment-Prefetch-Scope', scope);
            request.response.write('{"offset":0}');
          } else {
            await request.drain<void>();
            await completeUpload.future;
            request.response.write(
              jsonEncode({
                'offset': request.contentLength,
                'id': id,
                'deleteToken': 'd' * 43,
              }),
            );
          }
          await request.response.close();
        });
        final sender = await manager(
          peer,
          'hint-sender',
          transport: HttpAttachmentTransport(
            baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
            client: client,
            accessToken: () async => 'test',
          ),
          canPrefetchBlobs: (ids) async =>
              ids.length == 1 && ids.contains('me'),
          outbox: outbox,
        );
        final sending = sender.sendFile(
          localUserId: 'peer',
          recipientId: 'me',
          file: await picked(Uint8List(8 * 1024 * 1024)),
          fileName: 'private-name.zip',
          mimeType: 'application/zip',
          originalMessageId: 'media-overlap',
        );
        await Future<void>(() async {
          while (peer.sentMessages
              .whereType<EncryptedSignalMessage>()
              .isEmpty) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        }).timeout(const Duration(seconds: 15));
        final wire = peer.sentMessages
            .whereType<EncryptedSignalMessage>()
            .single;
        expect(wire.liveOnly, isTrue);
        expect(wire.suppressPush, isTrue);
        expect(wire.deliveryId, isNull);
        expect(wire.soundTag, isNull);
        final control = await decryptTestPrivateChatControl(
          crypto: crypto,
          wire: wire,
        );
        expect(control.toJson().keys.toSet(), {
          'type',
          'senderId',
          'recipientId',
          'timestamp',
          'id',
          'scope',
          'size',
        });
        signaling.addIncoming(control);
        await incoming.waitForIdle();
        expect(hints, isEmpty);
        signaling.addIncoming(wire);
        await incoming.waitForIdle();
        expect(hints.single.id, id);
        expect(hints.single.scope, scope);
        expect(pointers, isEmpty);
        expect(outbox, isEmpty);
        expect(signaling.sentMessages, isEmpty);
        expect(await database.messages.getMessageCount('peer'), 0);
        completeUpload.complete();
        expect(await sending, isA<FileTransferSuccess>());
        final (pointer, messageId) = outbox.single;
        expect(messageId, 'media-overlap');
        signaling.addIncoming(pointer);
        await incoming.waitForIdle();
        expect((jsonDecode(pointers.single) as Map)['id'], id);
        expect(
          signaling.sentMessages.whereType<EncryptedSignalMessage>(),
          hasLength(1),
        );
      },
    );

    test(
      'a damaged live-only control cannot create an unreadable chat message',
      () async {
        final notices = <String>[];
        final incoming = await handler(
          null,
          onUndecryptable: (id) async => notices.add(id),
        );
        for (final liveOnly in [true, false]) {
          signaling.addIncoming(
            EncryptedSignalMessage(
              senderId: 'peer',
              recipientId: 'me',
              timestamp: DateTime.now(),
              envelope: 'invalid',
              liveOnly: liveOnly,
              suppressPush: true,
            ),
          );
          await incoming.waitForIdle();
          expect(notices, liveOnly ? isEmpty : ['peer']);
        }
      },
    );

    test('a stored pointer is acknowledged with a delivery receipt', () async {
      final accepted = <(String, String?)>[];
      final incoming = await handler(({
        required senderId,
        required groupId,
        required payload,
      }) async {
        accepted.add((senderId, groupId));
        expect((jsonDecode(payload) as Map)['id'], isA<String>());
        return 'media-7';
      });
      signaling.addIncoming(await incomingPointer('media-7'));
      await incoming.waitForIdle();

      expect(accepted, [('peer', null)]);
      // Pointer sohbete metin olarak yazilmaz.
      expect(await database.messages.getMessageCount('peer'), 0);
      expect(failures, isEmpty);
      final receipts = <DeliveryReceiptSignal>[];
      for (final wire
          in signaling.sentMessages.whereType<EncryptedSignalMessage>()) {
        receipts.add(
          await decryptTestPrivateChatControl(crypto: crypto, wire: wire)
              as DeliveryReceiptSignal,
        );
      }
      expect(receipts.single.messageId, 'media-7');
      expect(receipts.single.status, 'DELIVERED');
      expect(
        signaling.sentMessages.whereType<DeliveryTransportAckSignal>(),
        hasLength(1),
      );
    });

    test('a pointer that cannot be stored is not acknowledged', () async {
      final incoming = await handler(
        ({required senderId, required groupId, required payload}) async => null,
      );
      signaling.addIncoming(await incomingPointer('media-8'));
      await incoming.waitForIdle();
      // Sunucu tutar ve sonraki baglantida yeniden teslim eder.
      expect(signaling.sentMessages, isEmpty);
      expect(await database.messages.getMessageCount('peer'), 0);
    });
  });

  test(
    'receiver crash after verification before DB write recovers into one readable bubble',
    () async {
      final server = _MemoryTransport();
      final outbox = <(EncryptedSignalMessage, String)>[];
      final sender = await manager(
        await socket('me'),
        'sender',
        transport: server,
        outbox: outbox,
      );
      final data = payload(64 * 1024);
      await sender.sendFile(
        localUserId: 'me',
        recipientId: 'peer',
        file: await picked(data),
        mimeType: 'application/vnd.android.package-archive',
        fileName: 'elcim.apk',
        originalMessageId: 'media-crash-a',
      );
      final pointerPayload = await pointerOf(outbox.single.$1);

      // Simulated durable chat DB (messageId -> saved file path).
      final persistedChat = <String, String>{};
      final receiver1 = await manager(
        await socket('me'),
        'receiver-a',
        transport: server,
      );
      receiver1.setIncomingFilePersistence(
        isPersisted: (id) async => persistedChat.containsKey(id),
        persist: (received) async {
          // Simulate crash right after file verification, before DB insert commits.
          throw StateError('simulated crash before DB commit');
        },
      );
      await receiver1.acceptBlobPointer(
        senderId: 'peer',
        groupId: null,
        payload: pointerPayload,
      );
      await receiver1.waitForIdle();
      await receiver1.dispose();

      // Pending marker and server copy must BOTH survive the crash.
      expect(persistedChat, isEmpty);
      expect(pendingIn('receiver-a'), hasLength(1));
      expect(server.blobs, hasLength(1));
      expect(server.deleteAttempts, isEmpty);

      // Restart with a fresh FileTransferManager on the same storage directory.
      final receiver2 = await manager(
        await socket('me'),
        'receiver-a',
        transport: server,
      );
      receiver2.setIncomingFilePersistence(
        isPersisted: (id) async => persistedChat.containsKey(id),
        persist: (received) async {
          persistedChat[received.originalMessageId!] = received.file.path;
        },
      );
      await receiver2.retryPendingBlobs();
      await receiver2.waitForIdle();

      expect(persistedChat.keys, ['media-crash-a']);
      expect(File(persistedChat['media-crash-a']!).readAsBytesSync(), data);
      expect(pendingIn('receiver-a'), isEmpty);
      expect(server.blobs, isEmpty);
    },
  );

  test(
    'receiver crash after DB write before cleanup recovers without duplicate bubble or re-download',
    () async {
      final server = _MemoryTransport();
      final outbox = <(EncryptedSignalMessage, String)>[];
      final sender = await manager(
        await socket('me'),
        'sender',
        transport: server,
        outbox: outbox,
      );
      final data = payload(48 * 1024);
      await sender.sendFile(
        localUserId: 'me',
        recipientId: 'peer',
        file: await picked(data),
        mimeType: 'application/vnd.android.package-archive',
        fileName: 'elcim.apk',
        originalMessageId: 'media-crash-b',
      );
      final pointerPayload = await pointerOf(outbox.single.$1);

      final persistedChat = <String, String>{};
      var insertCount = 0;
      final receiver1 = await manager(
        await socket('me'),
        'receiver-b',
        transport: server,
      );
      receiver1.setIncomingFilePersistence(
        isPersisted: (id) async => persistedChat.containsKey(id),
        persist: (received) async {
          // Commit chat bubble to DB, then simulate abrupt kill before cleanup.
          persistedChat[received.originalMessageId!] = received.file.path;
          insertCount++;
          throw StateError('simulated kill after DB commit before cleanup');
        },
      );
      await receiver1.acceptBlobPointer(
        senderId: 'peer',
        groupId: null,
        payload: pointerPayload,
      );
      await receiver1.waitForIdle();
      await receiver1.dispose();

      expect(insertCount, 1);
      expect(persistedChat.keys, ['media-crash-b']);
      expect(pendingIn('receiver-b'), hasLength(1));
      expect(server.blobs, hasLength(1));
      final downloadsBeforeRestart = server.downloadCount;

      // Restart: recovery must detect already-persisted bubble, skip download,
      // keep the existing readable file intact, and finish pending + server cleanup.
      final receiver2 = await manager(
        await socket('me'),
        'receiver-b',
        transport: server,
      );
      receiver2.setIncomingFilePersistence(
        isPersisted: (id) async => persistedChat.containsKey(id),
        persist: (received) async {
          insertCount++;
          persistedChat[received.originalMessageId!] = received.file.path;
        },
      );
      await receiver2.retryPendingBlobs();
      await receiver2.waitForIdle();

      expect(insertCount, 1);
      expect(server.downloadCount, downloadsBeforeRestart);
      expect(File(persistedChat['media-crash-b']!).readAsBytesSync(), data);
      expect(pendingIn('receiver-b'), isEmpty);
      expect(server.blobs, isEmpty);
    },
  );

  test(
    'sender lost upload response retries from persistent outbox without duplicate attachment or bubble',
    () async {
      final server = _MemoryTransport()..dropUploadResponseOnce = true;
      final outbox = <(EncryptedSignalMessage, String)>[];
      final signaling1 = await socket('me');
      final sender1 = await manager(
        signaling1,
        'sender-idemp',
        transport: server,
        outbox: outbox,
      );
      final data = payload(60 * 1024);
      final first = await sender1.sendFile(
        localUserId: 'me',
        recipientId: 'peer',
        file: await picked(data),
        mimeType: 'application/pdf',
        fileName: 'rapor.pdf',
        originalMessageId: 'media-idemp-1',
      );
      // Must stay queued as retryable instead of falling back to chunked WS.
      expect(first, isA<FileTransferFailure>());
      expect((first as FileTransferFailure).retryable, isTrue);
      expect(signaling1.sentMessages.whereType<FileTransferSignal>(), isEmpty);
      expect(server.blobs, hasLength(1));
      expect(outbox, isEmpty);
      expect(
        Directory(
          '${root.path}/sender-idemp/outgoing_blobs',
        ).listSync().where((e) => e.path.endsWith('.pending')),
        hasLength(1),
      );
      await sender1.dispose();

      // Simulate restart and automatic retry with a fresh FileTransferManager.
      final settled = <(String, bool)>[];
      final sender2 = await manager(
        await socket('me'),
        'sender-idemp',
        transport: server,
        outbox: outbox,
      );
      sender2.setIncomingFilePersistence(
        onOutgoingBlobSettled: (id, {required succeeded}) async {
          settled.add((id, succeeded));
        },
      );
      expect(
        await sender2.hasPendingOutgoingAttachment('media-idemp-1'),
        isTrue,
      );
      await sender2.retryPendingOutgoingBlobs();
      await sender2.waitForIdle();

      // Server deduplicated via Idempotency-Key -> still 1 blob, 1 pointer, 1 messageId.
      expect(server.blobs, hasLength(1));
      expect(outbox, hasLength(1));
      expect(outbox.single.$2, 'media-idemp-1');
      expect(
        await sender2.hasPendingOutgoingAttachment('media-idemp-1'),
        isFalse,
      );
      expect(settled, [('media-idemp-1', true)]);
      expect(
        Directory('${root.path}/sender-idemp/outgoing_blobs').listSync(),
        isEmpty,
      );
    },
  );

  test(
    '411 and 413 fail permanently without chunked fallback or retry queue',
    () async {
      for (final status in const [411, 413]) {
        final server = _MemoryTransport()..rejectUpload = status;
        final signaling = await socket('me');
        final outbox = <(EncryptedSignalMessage, String)>[];
        final settled = <(String, bool)>[];
        final sender = await manager(
          signaling,
          'sender-$status',
          transport: server,
          outbox: outbox,
        );
        sender.setIncomingFilePersistence(
          onOutgoingBlobSettled: (id, {required succeeded}) async {
            settled.add((id, succeeded));
          },
        );
        final result = await sender.sendFile(
          localUserId: 'me',
          recipientId: 'peer',
          file: await picked(payload(5000)),
          mimeType: 'application/pdf',
          originalMessageId: 'media-$status',
        );
        expect(result, isA<FileTransferFailure>());
        expect((result as FileTransferFailure).retryable, isFalse);
        expect(outbox, isEmpty);
        expect(signaling.sentMessages.whereType<FileTransferSignal>(), isEmpty);
        expect(settled, [('media-$status', false)]);
        expect(
          Directory('${root.path}/sender-$status/outgoing_blobs').listSync(),
          isEmpty,
        );
      }
    },
  );

  test(
    'receiver preserves pending record and server blob on transient disk error and recovers once space returns',
    () async {
      final server = _MemoryTransport();
      final outbox = <(EncryptedSignalMessage, String)>[];
      final sender = await manager(
        await socket('peer'),
        'sender-disk',
        transport: server,
        outbox: outbox,
      );
      final data = payload(32 * 1024);
      await sender.sendFile(
        localUserId: 'peer',
        recipientId: 'me',
        file: await picked(data),
        mimeType: 'application/pdf',
        fileName: 'disk.pdf',
        originalMessageId: 'media-disk-full',
      );
      final pointerPayload = await pointerOf(outbox.single.$1);

      final vault = _DiskFullOnceMediaVault(
        keyBytes: List<int>.generate(32, (index) => index + 11),
        mediaDirectory: Directory('${root.path}/receiver-disk/media')
          ..createSync(recursive: true),
      );
      final persisted = <ReceivedFile>[];
      final receiver = await manager(
        await socket('me'),
        'receiver-disk',
        transport: server,
        vault: vault,
      );
      receiver.setIncomingFilePersistence(
        isPersisted: (id) async =>
            persisted.any((entry) => entry.originalMessageId == id),
        persist: (received) async {
          persisted.add(received);
        },
      );

      await receiver.acceptBlobPointer(
        senderId: 'peer',
        groupId: null,
        payload: pointerPayload,
      );
      await receiver.waitForIdle();

      // First attempt hit ENOSPC: partial candidate removed, but .pending and
      // server blob remain intact (with no leftover .tmp files).
      expect(persisted, isEmpty);
      expect(pendingIn('receiver-disk'), hasLength(1));
      expect(
        Directory(
          '${root.path}/receiver-disk/incoming_blobs',
        ).listSync().where((entry) => entry.path.contains('.tmp-')),
        isEmpty,
      );
      expect(
        Directory('${root.path}/receiver-disk/received_files').listSync(),
        isEmpty,
      );
      expect(server.blobs, hasLength(1));

      // Space returns -> retryPendingBlobs completes and persists cleanly.
      await receiver.retryPendingBlobs();
      await receiver.waitForIdle();

      expect(persisted, hasLength(1));
      final opened = await vault.openForUse(persisted.single.file);
      expect(opened.readAsBytesSync(), data);
      expect(pendingIn('receiver-disk'), isEmpty);
      expect(server.blobs, isEmpty);
    },
  );

  test(
    'transient HTTP upload error retries automatically with backoff while WebSocket stays connected',
    () async {
      final server = _MemoryTransport()..transientUploadFailures = 2;
      final signaling = await socket('me');
      await Future<void>.delayed(Duration.zero);
      final statusEvents = <SignalingStatus>[];
      final statusSub = signaling.statuses.listen(statusEvents.add);
      addTearDown(statusSub.cancel);
      await Future<void>.delayed(Duration.zero);
      statusEvents.clear();

      final outbox = <(EncryptedSignalMessage, String)>[];
      final settled = <(String, bool)>[];
      final done = Completer<void>();
      final sender = await manager(
        signaling,
        'sender-backoff',
        transport: server,
        outbox: outbox,
        outgoingBlobRetryDelays: const [
          Duration(milliseconds: 25),
          Duration(milliseconds: 50),
        ],
      );
      sender.setIncomingFilePersistence(
        onOutgoingBlobSettled: (id, {required succeeded}) async {
          settled.add((id, succeeded));
          if (!done.isCompleted) done.complete();
        },
      );

      final data = payload(48 * 1024);
      final initial = await sender.sendFile(
        localUserId: 'me',
        recipientId: 'peer',
        file: await picked(data),
        mimeType: 'application/pdf',
        fileName: 'backoff.pdf',
        originalMessageId: 'media-backoff-1',
      );
      expect(initial, isA<FileTransferFailure>());
      expect((initial as FileTransferFailure).retryable, isTrue);
      expect(server.uploadAttempts, 1);
      expect(outbox, isEmpty);
      expect(
        Directory(
          '${root.path}/sender-backoff/outgoing_blobs',
        ).listSync().where((entry) => entry.path.contains('.tmp-')),
        isEmpty,
      );

      // Do NOT reconnect WebSocket or manually trigger retries; backoff timer
      // must retry while the socket stays continuously connected.
      await done.future.timeout(const Duration(seconds: 3));
      await sender.waitForIdle();

      expect(statusEvents, isEmpty);
      expect(server.uploadAttempts, 3);
      expect(server.seenIdempotencyKeys.toSet(), hasLength(1));
      expect(server.blobs, hasLength(1));
      expect(outbox, hasLength(1));
      expect(outbox.single.$2, 'media-backoff-1');
      expect(settled, [('media-backoff-1', true)]);
      expect(
        Directory('${root.path}/sender-backoff/outgoing_blobs').listSync(),
        isEmpty,
      );
    },
  );
}

class _DiskFullOnceMediaVault extends MediaVault {
  _DiskFullOnceMediaVault({
    required super.keyBytes,
    required super.mediaDirectory,
  });

  var _failedOnce = false;

  @override
  Future<void> resealFrom(
    File sealedSource,
    List<int> sourceKeyBytes,
    File target,
  ) async {
    if (!_failedOnce) {
      _failedOnce = true;
      await target.writeAsBytes(const [1, 2, 3], flush: true);
      throw FileSystemException(
        'No space left on device',
        target.path,
        const OSError('No space left on device', 28),
      );
    }
    await super.resealFrom(sealedSource, sourceKeyBytes, target);
  }
}

class _GroupAttachmentCrypto extends LocalAeadCryptoService
    implements GroupCryptoService {
  _GroupAttachmentCrypto() : super(SecretKey(List<int>.filled(32, 3)));

  @override
  Future<String> createSenderKeyDistribution({
    required String groupId,
    required String senderId,
  }) async => 'test-sender-key:$groupId:$senderId';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryTransport implements AttachmentTransport {
  _MemoryTransport({this.issuesDeleteTokens = true});

  /// Eski sunucu silme jetonu vermez.
  final bool issuesDeleteTokens;
  final blobs = <String, Uint8List>{};
  final _tokens = <String, String>{};
  final _idempotent = <String, UploadedAttachment>{};
  final deleteAttempts = <String>[];
  int? rejectUpload;
  int transientUploadFailures = 0;
  int uploadAttempts = 0;
  final seenIdempotencyKeys = <String>[];
  bool dropUploadResponseOnce = false;
  bool failDownloads = false;
  int downloadCount = 0;
  var _next = 0;

  @override
  Future<UploadedAttachment> upload(
    File sealed, {
    String? idempotencyKey,
    void Function(int sentBytes)? onProgress,
  }) async {
    uploadAttempts++;
    if (idempotencyKey != null) {
      seenIdempotencyKeys.add(idempotencyKey);
    }
    if (transientUploadFailures > 0) {
      transientUploadFailures--;
      throw const AttachmentTransportException(
        'service unavailable',
        statusCode: 503,
      );
    }
    final status = rejectUpload;
    if (status != null) {
      throw AttachmentTransportException('rejected', statusCode: status);
    }
    if (idempotencyKey != null) {
      final existing = _idempotent[idempotencyKey];
      if (existing != null && blobs.containsKey(existing.id)) {
        return existing;
      }
    }
    final id = (_next++).toString().padLeft(43, 'A');
    blobs[id] = sealed.readAsBytesSync();
    final uploaded = issuesDeleteTokens
        ? UploadedAttachment(id, deleteToken: id.replaceAll('A', 'T'))
        : UploadedAttachment(id);
    if (uploaded.deleteToken != null) {
      _tokens[id] = uploaded.deleteToken!;
    }
    if (idempotencyKey != null) {
      _idempotent[idempotencyKey] = uploaded;
    }
    if (dropUploadResponseOnce) {
      dropUploadResponseOnce = false;
      throw const SocketException('connection reset after server write');
    }
    return uploaded;
  }

  @override
  Future<void> delete(String id, String deleteToken) async {
    deleteAttempts.add(id);
    if (_tokens[id] == deleteToken) {
      blobs.remove(id);
      _tokens.remove(id);
    }
  }

  @override
  Future<void> download(
    String id,
    File target, {
    required int maxBytes,
    bool requireExactSize = false,
    void Function(int receivedBytes)? onProgress,
  }) async {
    downloadCount++;
    if (failDownloads) throw const SocketException('offline');
    final bytes = blobs[id];
    if (bytes == null) {
      throw const AttachmentTransportException('gone', statusCode: 404);
    }
    if (bytes.length > maxBytes) {
      throw const AttachmentTransportException('too large');
    }
    if (requireExactSize && bytes.length != maxBytes) {
      throw const AttachmentTransportException('incomplete download');
    }
    target.writeAsBytesSync(bytes);
    onProgress?.call(bytes.length);
  }
}
