import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_crypto_service.dart';
import 'package:flutter_securechat/src/domain/send_message_use_case.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/network/network_resilience.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/vodozemac_test_crypto.dart';

void main() {
  final libraryPath = resolveVodozemacLibrary();

  test(
    'AG-06: baglanti yokken yazilan 50 mesaj baglanti gelince yazildigi sirayla ulasir',
    () async {
      expect(
        libraryPath,
        isNotNull,
        reason: 'Vodozemac native kutuphanesi (libsecurechat_crypto) gerekli',
      );
      final dir = await Directory.systemTemp.createTemp('qa_ag06_');
      addTearDown(() => dir.delete(recursive: true));

      final aliceDbFile = File('${dir.path}/alice.db');
      final bobDbFile = File('${dir.path}/bob.db');
      final aliceKey = List<int>.generate(32, (i) => i + 3);
      final bobKey = List<int>.generate(32, (i) => i + 63);
      final aliceLocalCrypto = LocalAeadCryptoService(SecretKey(aliceKey));
      final bobLocalCrypto = LocalAeadCryptoService(SecretKey(bobKey));

      final aliceDb1 = await SecureChatDatabase.open(
        file: aliceDbFile,
        crypto: aliceLocalCrypto,
      );
      final bobDb = await SecureChatDatabase.open(
        file: bobDbFile,
        crypto: bobLocalCrypto,
      );
      addTearDown(bobDb.close);

      final aliceStore = await openTestVodozemacStore(
        aliceDb1,
        aliceKey,
        libraryPath!,
      );
      final bobStore = await openTestVodozemacStore(bobDb, bobKey, libraryPath);
      final directory = OlmBundleDirectory()
        ..register('alice', aliceStore)
        ..register('bob', bobStore);

      final aliceCrypto = VodozemacCryptoService(
        database: aliceDb1,
        store: aliceStore,
        preKeyBundles: directory,
      );
      final bobCrypto = VodozemacCryptoService(
        database: bobDb,
        store: bobStore,
        preKeyBundles: directory,
      );

      await aliceDb1.conversations.insert(
        const ConversationEntity(
          id: 'bob',
          peerId: 'bob',
          peerName: 'Bob',
          peerPhone: '+905320000002',
        ),
      );
      await bobDb.conversations.insert(
        const ConversationEntity(
          id: 'alice',
          peerId: 'alice',
          peerName: 'Alice',
          peerPhone: '+905320000001',
        ),
      );

      // Baglanti yokken 50 mesaj yaziliyor (gercek SendMessageUseCase + OfflineMessageQueue).
      final offlineSignaling = InMemorySignalingService();
      addTearDown(offlineSignaling.dispose);
      final aliceSession = SessionStore(userId: 'alice', accessToken: 'a-tok');
      final offlineQueue = OfflineMessageQueue(
        database: aliceDb1,
        signaling: offlineSignaling,
      )..start();

      final sender = SendMessageUseCase(
        database: aliceDb1,
        signaling: offlineSignaling,
        session: aliceSession,
        crypto: aliceCrypto,
        reliableQueue: offlineQueue,
      );

      final expectedContents = [
        for (var i = 0; i < 50; i++)
          'cevrimdisi-mesaj-${i.toString().padLeft(2, '0')}',
      ];

      for (final text in expectedContents) {
        final outcome = await sender(
          SendMessageRequest(conversationId: 'bob', content: text),
        );
        expect(outcome, SendMessageOutcome.sent);
      }
      expect(await offlineQueue.getPendingCount(), 50);

      await offlineQueue.close();
      await aliceDb1.close();

      // Veritabani diskten tekrar aciliyor ve gercek yerel WebSocket uzerinden baglaniyor.
      final aliceDb2 = await SecureChatDatabase.open(
        file: aliceDbFile,
        crypto: aliceLocalCrypto,
      );
      addTearDown(aliceDb2.close);
      final aliceStore2 = await openTestVodozemacStore(
        aliceDb2,
        aliceKey,
        libraryPath,
      );
      directory.register('alice', aliceStore2);

      final sockets = <String, WebSocket>{};
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        for (final s in sockets.values) {
          await s.close();
        }
        await server.close(force: true);
      });
      server.listen((request) async {
        final userId = request.uri.queryParameters['userId']!;
        final ws = await WebSocketTransformer.upgrade(request);
        sockets[userId] = ws;
        ws.listen((raw) {
          if (raw is! String) return;
          final msg = SignalMessage.decode(raw);
          sockets[msg.recipientId]?.add(raw);
        });
      });

      final wsUrl = 'ws://127.0.0.1:${server.port}';
      final aliceSignaling = WebSocketSignalingService();
      final bobSignaling = WebSocketSignalingService();
      addTearDown(aliceSignaling.dispose);
      addTearDown(bobSignaling.dispose);

      final bobSession = SessionStore(userId: 'bob', accessToken: 'b-tok');
      final arrivedOrder = <String>[];
      final bobFailures = <String>[];
      final bobHandler = IncomingMessageHandler(
        signaling: bobSignaling,
        crypto: bobCrypto,
        database: bobDb,
        session: bobSession,
        onAsyncFailure: (op, err, _) async => bobFailures.add('$op: $err'),
      )..start();
      addTearDown(bobHandler.close);
      final acceptedSub = bobHandler.acceptedMessages.listen(
        (event) => arrivedOrder.add(event.preview),
      );
      addTearDown(acceptedSub.cancel);

      final queueFailures = <String>[];
      final onlineQueue = OfflineMessageQueue(
        database: aliceDb2,
        signaling: aliceSignaling,
        onAsyncFailure: (op, err, _) async => queueFailures.add('$op: $err'),
      )..start();
      addTearDown(onlineQueue.close);

      await bobSignaling.connect(
        userId: 'bob',
        url: wsUrl,
        accessToken: 'b-tok',
      );
      await aliceSignaling.connect(
        userId: 'alice',
        url: wsUrl,
        accessToken: 'a-tok',
      );
      await onlineQueue.flushEnqueuedSignals();

      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (arrivedOrder.length < 50 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await bobHandler.waitForIdle();

      expect(bobFailures, isEmpty);
      expect(queueFailures, isEmpty);
      expect(arrivedOrder, hasLength(50));
      expect(
        arrivedOrder,
        expectedContents,
        reason: 'Cevrimdisi yazilan 50 mesaj aliciya tam yazildigi sirayla ulasmali.',
      );

      final stored = await bobDb.messages.getMessagesImmediate('alice');
      expect(stored.map((m) => m.content).toList(), expectedContents);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
