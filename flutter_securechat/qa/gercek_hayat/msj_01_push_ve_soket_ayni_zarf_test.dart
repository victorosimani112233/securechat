import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_crypto_service.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/vodozemac_test_crypto.dart';

void main() {
  final libraryPath = resolveVodozemacLibrary();

  test(
    'ayni zarf hem push bosaltmasindan hem acik soketten gelince sohbette tek satir kalir',
    () async {
      expect(
        libraryPath,
        isNotNull,
        reason: 'Vodozemac native kutuphanesi derlenmis olmali',
      );
      final dir = await Directory.systemTemp.createTemp('msj01_');
      addTearDown(() => dir.delete(recursive: true));

      final aliceKey = List<int>.generate(32, (i) => i + 11);
      final bobKey = List<int>.generate(32, (i) => i + 41);
      final aliceDbFile = File('${dir.path}/alice.db');
      final bobDbFile = File('${dir.path}/bob.db');

      final bundleDirectory = OlmBundleDirectory();

      Future<({
        SecureChatDatabase db,
        VodozemacCryptoService crypto,
        InMemorySignalingService signaling,
        IncomingMessageHandler handler,
      })> openAliceRuntime() async {
        final db = await SecureChatDatabase.open(
          file: aliceDbFile,
          crypto: LocalAeadCryptoService(SecretKey(aliceKey)),
        );
        addTearDown(db.close);
        final store = await openTestVodozemacStore(db, aliceKey, libraryPath!);
        final crypto = VodozemacCryptoService(
          database: db,
          store: store,
          preKeyBundles: bundleDirectory,
        );
        final signaling = InMemorySignalingService();
        addTearDown(signaling.dispose);
        await signaling.connect(
          userId: 'alice',
          url: 'ws://local.invalid',
          accessToken: 'test',
        );
        final handler = IncomingMessageHandler(
          signaling: signaling,
          crypto: crypto,
          database: db,
          session: SessionStore(userId: 'alice', accessToken: 'test'),
          onAsyncFailure: (op, err, st) =>
              fail('Beklenmeyen asenkron hata ($op): $err\n$st'),
        )..start();
        addTearDown(handler.close);
        return (
          db: db,
          crypto: crypto,
          signaling: signaling,
          handler: handler,
        );
      }

      // Alice hesabi ve iki ayri calisma zamani (acik soket + push bosaltmasi)
      final liveSocket = await openAliceRuntime();
      bundleDirectory.register(
        'alice',
        await openTestVodozemacStore(liveSocket.db, aliceKey, libraryPath!),
      );
      final pushDrain = await openAliceRuntime();

      // Bob gonderen
      final bobDb = await SecureChatDatabase.open(
        file: bobDbFile,
        crypto: LocalAeadCryptoService(SecretKey(bobKey)),
      );
      addTearDown(bobDb.close);
      final bobStore = await openTestVodozemacStore(bobDb, bobKey, libraryPath);
      bundleDirectory.register('bob', bobStore);
      final bobCrypto = VodozemacCryptoService(
        database: bobDb,
        store: bobStore,
        preKeyBundles: bundleDirectory,
      );

      // 1. PreKey zarfi: push bosaltmasi ve acik soket ayni anda isliyor.
      final firstEnvelope = await bobCrypto.encryptDirect(
        recipientId: 'alice',
        plaintext: 'MSGID:msj01-prekey:ilk mesaj',
      );
      final firstSignal = EncryptedSignalMessage(
        senderId: 'bob',
        recipientId: 'alice',
        timestamp: DateTime.now(),
        envelope: firstEnvelope,
        deliveryToken: 'A' * 43,
      );

      pushDrain.signaling.addIncoming(firstSignal);
      liveSocket.signaling.addIncoming(firstSignal);
      await Future.wait([
        pushDrain.handler.waitForIdle(),
        liveSocket.handler.waitForIdle(),
      ]);

      expect(await liveSocket.db.messages.getMessageCount('bob'), 1);
      expect(
        (await liveSocket.db.messages.getById('msj01-prekey'))?.content,
        'ilk mesaj',
      );
      expect((await liveSocket.db.conversations.getById('bob'))?.unreadCount, 1);

      // 2. Ikinci zarf: once push bosaltmasi bitirir, ardindan acik soket ayni zarfi alir.
      final secondEnvelope = await bobCrypto.encryptDirect(
        recipientId: 'alice',
        plaintext: 'MSGID:msj01-seq:ikinci mesaj',
      );
      final secondSignal = EncryptedSignalMessage(
        senderId: 'bob',
        recipientId: 'alice',
        timestamp: DateTime.now(),
        envelope: secondEnvelope,
        deliveryToken: 'B' * 43,
      );

      pushDrain.signaling.addIncoming(secondSignal);
      await pushDrain.handler.waitForIdle();
      liveSocket.signaling.addIncoming(secondSignal);
      await liveSocket.handler.waitForIdle();

      expect(await liveSocket.db.messages.getMessageCount('bob'), 2);
      expect(
        (await liveSocket.db.messages.getById('msj01-seq'))?.content,
        'ikinci mesaj',
      );
      expect((await liveSocket.db.conversations.getById('bob'))?.unreadCount, 2);

      // 3. Alice yanit verince oturum Normal Olm'a gecer; ayni Normal zarf
      // hem push bosaltmasina hem acik sokete eszamanli gelir.
      final replyFromAlice = await liveSocket.crypto.encryptDirect(
        recipientId: 'bob',
        plaintext: 'MSGID:msj01-reply:tamam',
      );
      await bobCrypto.decryptDirect(
        senderId: 'alice',
        envelope: replyFromAlice,
      );
      final thirdEnvelope = await bobCrypto.encryptDirect(
        recipientId: 'alice',
        plaintext: 'MSGID:msj01-normal:ucuncu normal mesaj',
      );
      final thirdSignal = EncryptedSignalMessage(
        senderId: 'bob',
        recipientId: 'alice',
        timestamp: DateTime.now(),
        envelope: thirdEnvelope,
        deliveryToken: 'C' * 43,
      );

      pushDrain.signaling.addIncoming(thirdSignal);
      liveSocket.signaling.addIncoming(thirdSignal);
      await Future.wait([
        pushDrain.handler.waitForIdle(),
        liveSocket.handler.waitForIdle(),
      ]);

      expect(await liveSocket.db.messages.getMessageCount('bob'), 3);
      expect(
        (await liveSocket.db.messages.getById('msj01-normal'))?.content,
        'ucuncu normal mesaj',
      );
      expect((await liveSocket.db.conversations.getById('bob'))?.unreadCount, 3);
    },
  );
}
