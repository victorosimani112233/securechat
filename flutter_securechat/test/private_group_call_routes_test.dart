import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/groups/private_group_call_routes.dart';
import 'package:flutter_securechat/src/groups/private_group_control.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'private call preparation reaches each requested member once before saving the route',
    () async {
      final dir = await Directory.systemTemp.createTemp('group_prepare_');
      final crypto = LocalAeadCryptoService(SecretKey(List.filled(32, 3)));
      final db = await SecureChatDatabase.open(
        file: File('${dir.path}/db'),
        crypto: crypto,
      );
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      final socket = InMemorySignalingService();
      addTearDown(socket.dispose);
      final session = SessionStore(userId: 'alice');
      final routes = PrivateGroupCallRoutes(db, session);
      final controls = PrivateGroupControlSender(
        crypto: crypto,
        signaling: socket,
      );
      await db.conversations.insert(
        const ConversationEntity(
          id: 'group',
          peerId: 'group',
          peerName: 'Private',
          peerPhone: '',
          isGroup: true,
          groupMembers: 'alice,bob,carol',
        ),
      );
      Future<String> prepare(List<String> recipients) => routes.prepare(
        groupId: 'group',
        peerIds: recipients,
        controls: controls,
      );

      await expectLater(prepare(['bob']), throwsStateError); // disconnected
      await socket.connect(
        userId: 'alice',
        url: 'wss://test',
        accessToken: 'test',
      );
      await expectLater(prepare(['bob', 'non-member']), throwsStateError);
      expect(await routes.tokensForGroup('group'), isEmpty);
      expect(socket.sentMessages, isEmpty);

      final token = await prepare(['alice', 'bob', 'bob']);
      expect(isOpaqueGroupRoutingToken(token), isTrue);
      final wire = socket.sentMessages.single as EncryptedSignalMessage;
      expect(wire.recipientId, 'bob');
      expect(wire.suppressPush, isTrue);
      final control = await decodePrivateGroupControl(
        plaintext: await crypto.decryptDirect(
          senderId: 'bob',
          envelope: wire.envelope,
        ),
        authenticatedSenderId: 'alice',
        localRecipientId: 'bob',
      );
      expect(control.action, privateGroupCallPreparationAction);
      expect(control.groupName, 'Private');
      expect(control.targetMemberId, token);
      expect(await routes.resolve(token, timeout: Duration.zero), 'group');
    },
  );

  test(
    'random call token is re-read after delayed encrypted preparation',
    () async {
      final dir = await Directory.systemTemp.createTemp('group_routes_');
      final db = await SecureChatDatabase.open(
        file: File('${dir.path}/db'),
        crypto: LocalAeadCryptoService(SecretKey(List.filled(32, 3))),
      );
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      const group = ConversationEntity(
        id: 'group',
        peerId: 'group',
        peerName: 'Private',
        peerPhone: '',
        isGroup: true,
        groupMembers: 'alice,bob',
        groupAdmins: 'alice',
      );
      await db.conversations.insert(group);
      final routes = PrivateGroupCallRoutes(db, SessionStore(userId: 'bob'));
      final token = newOpaqueRoutingNonce();
      final resolving = routes.resolve(
        token,
        timeout: const Duration(seconds: 2),
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await routes.remember(token, 'group');
      expect(await resolving, 'group');
      expect(await routes.tokensForGroup('group'), [token]);
      await db.conversations.updateGroupMembers('group', 'alice');
      expect(await routes.tokensForGroup('group'), isEmpty);
      expect(await routes.resolve(token, timeout: Duration.zero), isNull);
      expect(await routes.containsMember('group', 'alice'), isFalse);
    },
  );
}
