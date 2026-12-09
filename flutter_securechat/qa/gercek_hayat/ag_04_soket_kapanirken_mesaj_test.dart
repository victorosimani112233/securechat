import 'dart:async';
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
    'AG-04: mesaj sokete yazilirken kanal kapanip yeniden baglaninca alicida tam bir kez gorunur',
    () async {
      expect(
        libraryPath,
        isNotNull,
        reason: 'Vodozemac native kutuphanesi (libsecurechat_crypto) gerekli',
      );
      final dir = await Directory.systemTemp.createTemp('qa_ag04_');
      addTearDown(() => dir.delete(recursive: true));

      final aliceKey = List<int>.generate(32, (i) => i + 1);
      final bobKey = List<int>.generate(32, (i) => i + 51);
      final aliceDb = await SecureChatDatabase.open(
        file: File('${dir.path}/alice.db'),
        crypto: LocalAeadCryptoService(SecretKey(aliceKey)),
      );
      final bobDb = await SecureChatDatabase.open(
        file: File('${dir.path}/bob.db'),
        crypto: LocalAeadCryptoService(SecretKey(bobKey)),
      );
      addTearDown(aliceDb.close);
      addTearDown(bobDb.close);

      final aliceStore = await openTestVodozemacStore(
        aliceDb,
        aliceKey,
        libraryPath!,
      );
      final bobStore = await openTestVodozemacStore(bobDb, bobKey, libraryPath);
      final directory = OlmBundleDirectory()
        ..register('alice', aliceStore)
        ..register('bob', bobStore);

      final aliceCrypto = VodozemacCryptoService(
        database: aliceDb,
        store: aliceStore,
        preKeyBundles: directory,
      );
      final bobCrypto = VodozemacCryptoService(
        database: bobDb,
        store: bobStore,
        preKeyBundles: directory,
      );

      await aliceDb.conversations.insert(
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

      // Yerel WebSocket aktarim sunucusu:
      // - Mod 1 (dropAndCloseAlice): cerceveyi aliciya iletmeden Alice soketini kapatir.
      // - Mod 2 (forwardThenCloseAlice): cerceveyi Bob'a iletir, hemen Alice soketini kapatir
      //   ve Bob'un ilk DELIVERED makbuzunu Alice'e ulastirmaz (tekrar gonderim tetiklenir).
      final sockets = <String, WebSocket>{};
      var dropFirstFromAlice = true;
      var forwardThenCloseNextFromAlice = false;
      var dropNextReceiptToAlice = false;
      var framesForwardedToBob = 0;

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
          if (userId == 'alice' &&
              msg is EncryptedSignalMessage &&
              msg.recipientId == 'bob') {
            // Gercek sunucu (ConnectionManager.kt:712) gondericinin deliveryId'sinden
            // deterministik 43 karakterlik deliveryToken turetip aliciya iletir.
            final forwarded = EncryptedSignalMessage(
              senderId: msg.senderId,
              recipientId: msg.recipientId,
              timestamp: msg.timestamp,
              envelope: msg.envelope,
              deliveryToken: msg.deliveryId,
            ).encode();
            if (dropFirstFromAlice) {
              // Durum A: Sokete yazilirken kanal kapandi, sunucu iletmedi.
              dropFirstFromAlice = false;
              unawaited(ws.close(1011, 'Connection dropped mid-write'));
              return;
            }
            if (forwardThenCloseNextFromAlice) {
              // Durum B: Sunucu Bob'a iletti ama Alice soketi hemen kapandi, makbuz kayboldu.
              forwardThenCloseNextFromAlice = false;
              dropNextReceiptToAlice = true;
              framesForwardedToBob++;
              sockets['bob']?.add(forwarded);
              unawaited(ws.close(1011, 'Connection dropped after write'));
              return;
            }
            framesForwardedToBob++;
            sockets['bob']?.add(forwarded);
            return;
          }
          if (userId == 'bob' && msg.recipientId == 'alice') {
            if (dropNextReceiptToAlice) {
              dropNextReceiptToAlice = false;
              return;
            }
            sockets['alice']?.add(raw);
          }
        });
      });

      final wsUrl = 'ws://127.0.0.1:${server.port}';
      final aliceSignaling = WebSocketSignalingService();
      final bobSignaling = WebSocketSignalingService();
      addTearDown(aliceSignaling.dispose);
      addTearDown(bobSignaling.dispose);

      final aliceSession = SessionStore(userId: 'alice', accessToken: 'a-tok');
      final bobSession = SessionStore(userId: 'bob', accessToken: 'b-tok');

      final aliceOutbox = OfflineMessageQueue(
        database: aliceDb,
        signaling: aliceSignaling,
      )..start();
      addTearDown(aliceOutbox.close);

      var bobUndecryptableCount = 0;
      final bobHandler = IncomingMessageHandler(
        signaling: bobSignaling,
        crypto: bobCrypto,
        database: bobDb,
        session: bobSession,
        onUndecryptableMessage: (_) async {
          bobUndecryptableCount++;
        },
      )..start();
      addTearDown(bobHandler.close);

      // Alice gelen DELIVERED makbuzlarini isleyip outbox'tan dusurebilsin.
      final aliceHandler = IncomingMessageHandler(
        signaling: aliceSignaling,
        crypto: aliceCrypto,
        database: aliceDb,
        session: aliceSession,
      )..start();
      addTearDown(aliceHandler.close);

      final sender = SendMessageUseCase(
        database: aliceDb,
        signaling: aliceSignaling,
        session: aliceSession,
        crypto: aliceCrypto,
        reliableQueue: aliceOutbox,
      );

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

      // --- Durum A: Sokete yazilirken kanal dusuyor, sunucu iletmiyor ---
      final outcomeA = await sender(
        const SendMessageRequest(
          conversationId: 'bob',
          content: 'mesaj-A-dusen-kanal',
        ),
      );
      expect(outcomeA, SendMessageOutcome.sent);

      // Alice yeniden baglandiginda kuyruk otomatik bosalir.
      await _waitUntil(
        () async =>
            (await bobDb.messages.getMessagesImmediate('alice')).any(
              (m) => m.content == 'mesaj-A-dusen-kanal',
            ),
        timeout: const Duration(seconds: 12),
      );
      await bobHandler.waitForIdle();
      await aliceHandler.waitForIdle();

      final afterA = await bobDb.messages.getMessagesImmediate('alice');
      expect(
        afterA.where((m) => m.content == 'mesaj-A-dusen-kanal').length,
        1,
      );

      // --- Durum B: Sunucu Bob'a iletiyor ama Alice soketi hemen kapanip makbuz kayboluyor ---
      forwardThenCloseNextFromAlice = true;
      final framesBeforeB = framesForwardedToBob;

      final outcomeB = await sender(
        const SendMessageRequest(
          conversationId: 'bob',
          content: 'mesaj-B-kapanan-kanal-tekrar',
        ),
      );
      expect(outcomeB, SendMessageOutcome.sent);

      // Alice yeniden baglanir, makbuz gelmedigi icin ayni zarfi tekrar gonderir
      // (framesForwardedToBob >= framesBeforeB + 2).
      await _waitUntil(
        () async => framesForwardedToBob >= framesBeforeB + 2,
        timeout: const Duration(seconds: 12),
      );
      await bobHandler.waitForIdle();
      await aliceHandler.waitForIdle();

      final afterB = await bobDb.messages.getMessagesImmediate('alice');
      expect(
        afterB.where((m) => m.content == 'mesaj-B-kapanan-kanal-tekrar').length,
        1,
        reason:
            'Ayni zarf yeniden gonderilse bile alicida tam bir kez gorunmeli.',
      );
      expect(afterB.length, 2);
      expect(bobUndecryptableCount, 0);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}

Future<void> _waitUntil(
  Future<bool> Function() predicate, {
  required Duration timeout,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  throw TimeoutException('Condition not met within $timeout');
}
