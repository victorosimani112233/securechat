import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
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
      final bytes = payload(2 * 1024 * 1024);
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
      file: await picked(payload(5000)),
      mimeType: 'image/jpeg',
      originalMessageId: 'media-del',
    );
    return (server, await pointerOf(outbox.single.$1));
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
    // Grup anahtari ve isaretci ayni mesaja bagli; ikisi de makbuza kadar
    // tutulur.
    expect(outbox.map((entry) => entry.$2).toSet(), {'media-g'});
    expect(outbox.map((entry) => entry.$1.recipientId).toSet(), {
      'a',
      'b',
      'c',
    });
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

    Future<IncomingMessageHandler> handler(BlobPointerReceiver? accept) async {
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
    target.writeAsBytesSync(bytes);
    onProgress?.call(bytes.length);
  }
}
