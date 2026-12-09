import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/chat/private_chat_control.dart';
import 'package:flutter_securechat/src/chat/security_notice_service.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_crypto_service.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/l10n/service_strings.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/vodozemac_test_crypto.dart';

/// SUR-05: libsignal dönemi zarfı ya da `GROUPSK` geliyor.
/// Beklenen: Çökme yok; "çözülemedi" görünür, oturum yenileme istenir.
void main() {
  final libraryPath = resolveVodozemacLibrary();

  test(
    'SUR-05: legacy libsignal envelope and GROUPSK show undecryptable notice and request session reset',
    () async {
      if (libraryPath == null) {
        fail('Vodozemac native library not built');
      }
      final root = await Directory.systemTemp.createTemp('sur_05_legacy_env_');
      addTearDown(() => root.delete(recursive: true));

      final aliceKey = List<int>.generate(32, (i) => i + 1);
      final bobKey = List<int>.generate(32, (i) => i + 41);

      final aliceDb = await SecureChatDatabase.open(
        file: File('${root.path}/alice.db'),
        crypto: LocalAeadCryptoService(SecretKey(aliceKey)),
      );
      addTearDown(aliceDb.close);
      final bobDb = await SecureChatDatabase.open(
        file: File('${root.path}/bob.db'),
        crypto: LocalAeadCryptoService(SecretKey(bobKey)),
      );
      addTearDown(bobDb.close);

      final aliceStore = await openTestVodozemacStore(
        aliceDb,
        aliceKey,
        libraryPath,
      );
      final bobStore = await openTestVodozemacStore(
        bobDb,
        bobKey,
        libraryPath,
      );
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

      const groupId = 'group-sur-05';
      await bobDb.conversations.insert(
        const ConversationEntity(
          id: 'alice',
          peerId: 'alice',
          peerName: 'Alice',
          peerPhone: '+90500',
        ),
      );
      await bobDb.conversations.insert(
        const ConversationEntity(
          id: groupId,
          peerId: groupId,
          peerName: 'Eski Grup',
          peerPhone: '',
          isGroup: true,
          groupMembers: 'alice,bob',
        ),
      );

      final bobSignaling = InMemorySignalingService();
      await bobSignaling.connect(
        userId: 'bob',
        url: 'ws://127.0.0.1/ws',
        accessToken: 'synthetic-token',
      );
      addTearDown(bobSignaling.dispose);

      final notices = SecurityNoticeService(
        database: bobDb,
        strings: ServiceStrings.fixed('tr'),
      );
      final undecryptableConversations = <String>[];
      final handler = IncomingMessageHandler(
        signaling: bobSignaling,
        crypto: bobCrypto,
        database: bobDb,
        session: SessionStore(userId: 'bob', accessToken: 'synthetic-token'),
        strings: ServiceStrings.fixed('tr'),
        onUndecryptableMessage: (conversationId) async {
          undecryptableConversations.add(conversationId);
          await notices.messageUnreadable(conversationId);
        },
        onAsyncFailure: (_, _, _) async {},
      )..start();
      addTearDown(handler.close);

      // 1) libsignal donemi birebir zarfi:
      bobSignaling.addIncoming(
        EncryptedSignalMessage(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          envelope: 'E2EE:v1:SIGNAL_PREKEY:AQIDBAUGBwg=',
        ),
      );

      // 2) libsignal donemi GROUPSK grup zarfi:
      final token = await groupRoutingToken(groupId);
      bobSignaling.addIncoming(
        EncryptedSignalMessage(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          envelope: 'GROUPSK:v2:$token:AQIDBAUGBwg=',
        ),
      );

      await Future<void>.delayed(const Duration(milliseconds: 120));

      // "Cozulemedi" bildirimi hem birebir hem grup sohbetinde gorunmeli:
      expect(undecryptableConversations, containsAll(['alice', groupId]));
      final directMessages = await bobDb.messages.getMessagesImmediate('alice');
      final groupMessages = await bobDb.messages.getMessagesImmediate(groupId);
      expect(directMessages, isNotEmpty);
      expect(groupMessages, isNotEmpty);

      // Oturum yenileme (`session_reset_request`) karsi tarafa gonderilmis olmali:
      final outboundEncrypted = bobSignaling.sentMessages
          .whereType<EncryptedSignalMessage>()
          .where((m) => m.recipientId == 'alice')
          .toList();
      final decodedControls = <SignalMessage>[];
      for (final msg in outboundEncrypted) {
        final plain = await aliceCrypto.decryptDirect(
          senderId: 'bob',
          envelope: msg.envelope,
        );
        if (isPrivateChatControl(plain)) {
          decodedControls.add(
            await decodePrivateChatControl(
              plaintext: plain,
              authenticatedSenderId: 'bob',
              localRecipientId: 'alice',
            ),
          );
        }
      }
      expect(
        decodedControls.whereType<SessionResetRequestSignal>(),
        isNotEmpty,
        reason:
            'libsignal veya GROUPSK zarfi geldiginde oturum yenileme '
            '(session_reset_request) istenmeli; giden kontrol sayisi=${decodedControls.length}',
      );
    },
  );
}
