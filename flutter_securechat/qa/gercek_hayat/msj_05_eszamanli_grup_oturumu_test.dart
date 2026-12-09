import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_crypto_service.dart';
import 'package:flutter_securechat/src/groups/private_group_route.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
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
    'iki gorev ayni gelen grup oturumuna farkli iki mesaji eszamanli isleyince ikisi de kaydedilir',
    () async {
      expect(
        libraryPath,
        isNotNull,
        reason: 'Vodozemac native kutuphanesi derlenmis olmali',
      );
      final dir = await Directory.systemTemp.createTemp('msj05_');
      addTearDown(() => dir.delete(recursive: true));

      final aliceKey = List<int>.generate(32, (i) => i + 21);
      final bobKey = List<int>.generate(32, (i) => i + 51);
      final aliceDbFile = File('${dir.path}/alice.db');
      final bobDbFile = File('${dir.path}/bob.db');
      final bundleDirectory = OlmBundleDirectory();

      Future<({
        SecureChatDatabase db,
        VodozemacCryptoService crypto,
        InMemorySignalingService signaling,
        IncomingMessageHandler handler,
      })> openAliceTask() async {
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

      final taskA = await openAliceTask();
      bundleDirectory.register(
        'alice',
        await openTestVodozemacStore(taskA.db, aliceKey, libraryPath!),
      );
      final taskB = await openAliceTask();

      await taskA.db.conversations.insert(
        const ConversationEntity(
          id: 'grp-msj05',
          peerId: 'grp-msj05',
          peerName: 'Test Grubu',
          peerPhone: '',
          isGroup: true,
          groupMembers: 'alice,bob',
        ),
      );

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

      // Bob gonderen anahtarini Alice'e ulastirir.
      final distribution = await bobCrypto.createSenderKeyDistribution(
        groupId: 'grp-msj05',
        senderId: 'bob',
      );
      taskA.signaling.addIncoming(
        EncryptedSignalMessage(
          senderId: 'bob',
          recipientId: 'alice',
          timestamp: DateTime.now(),
          deliveryToken: 'D' * 43,
          envelope: await bobCrypto.encryptDirect(
            recipientId: 'alice',
            plaintext: distribution,
          ),
        ),
      );
      await taskA.handler.waitForIdle();

      // Indeks 0 geciktirilir; indeks 1 ve indeks 2 ayni gelen Megolm oturumu
      // uzerinde iki ayri goreve (taskA ve taskB) eszamanli verilir.
      await bobCrypto.encryptGroup(
        senderId: 'bob',
        groupId: 'grp-msj05',
        plaintext: 'MSGID:msj05-0:geciken mesaj',
      );
      final inner1 = await bobCrypto.encryptGroup(
        senderId: 'bob',
        groupId: 'grp-msj05',
        plaintext: 'MSGID:msj05-1:birinci grup mesaji',
      );
      final inner2 = await bobCrypto.encryptGroup(
        senderId: 'bob',
        groupId: 'grp-msj05',
        plaintext: 'MSGID:msj05-2:ikinci grup mesaji',
      );

      final signal1 = EncryptedSignalMessage(
        senderId: 'bob',
        recipientId: 'alice',
        timestamp: DateTime.now(),
        deliveryToken: '1' * 43,
        envelope: await bobCrypto.encryptDirect(
          recipientId: 'alice',
          plaintext: encodePrivateGroupRoute(
            groupId: 'grp-msj05',
            groupEnvelope: inner1,
          ),
        ),
      );
      final signal2 = EncryptedSignalMessage(
        senderId: 'bob',
        recipientId: 'alice',
        timestamp: DateTime.now(),
        deliveryToken: '2' * 43,
        envelope: await bobCrypto.encryptDirect(
          recipientId: 'alice',
          plaintext: encodePrivateGroupRoute(
            groupId: 'grp-msj05',
            groupEnvelope: inner2,
          ),
        ),
      );

      taskA.signaling.addIncoming(signal1);
      taskB.signaling.addIncoming(signal2);
      await Future.wait([
        taskA.handler.waitForIdle(),
        taskB.handler.waitForIdle(),
      ]);

      expect(await taskA.db.messages.getMessageCount('grp-msj05'), 2);
      expect(
        (await taskA.db.messages.getById('msj05-1'))?.content,
        'birinci grup mesaji',
      );
      expect(
        (await taskA.db.messages.getById('msj05-2'))?.content,
        'ikinci grup mesaji',
      );

      final sessionId = inner1.split(':')[3];
      final row = await taskA.db.vodozemacInboundGroupSessions.get(
        'grp-msj05',
        'bob',
        sessionId,
      );
      expect(row, isNotNull);
      expect(row!.seenMessageIndexes, containsAll([1, 2]));
    },
  );
}
