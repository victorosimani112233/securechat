import 'package:flutter_securechat/src/notifications/remote_sound_tag.dart';
import 'package:flutter_securechat/src/notifications/ios_sound_policy.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'changing a chat sound writes the latest policy and logout clears peer rules',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final writes = <Map>[];
      messenger.setMockMethodCallHandler(IosSoundPolicy.channel, (call) async {
        writes.add(call.arguments as Map);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(IosSoundPolicy.channel, null),
      );
      final session = SessionStore(userId: 'me');
      final policy = IosSoundPolicy(session);
      const chat = ConversationEntity(
        id: 'alice',
        peerId: 'alice',
        peerName: 'Alice',
        peerPhone: '',
        isMuted: true,
      );
      await policy.updateConversations([chat]);
      expect((writes.last['peers'] as Map).values, ['mute/']);
      expect((writes.last['peers'] as Map).keys, isNot(contains('alice')));
      final first = policy.updateConversations([
        chat.copyWith(isMuted: false, customNotificationUri: 'bell'),
      ]);
      final last = policy.updateConversations([
        chat.copyWith(isMuted: false, customNotificationUri: 'tap'),
      ]);
      await Future.wait([first, last]);
      expect((writes.last['peers'] as Map).values, ['tap']);
      session.userId = null;
      await policy.publish();
      expect(writes.last['peers'], isEmpty);
    },
  );

  test(
    'one delivery privately distinguishes a group mention and direct sound',
    () {
      const id = 'ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8';
      const group = 'group-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
      expect(
        remoteSoundTag(id, group: group),
        'BPcPXSGflJbk57ZmyQfqV_2UR6nkj43T9kxxb6O3QlU',
      );
      expect(
        remoteSoundTag(id, group: group, mention: true),
        'AEZI_oyPyLBIX-AhsfnLzjhOyNvBPxYqvE3B0WbOBPs',
      );
      expect(
        remoteSoundTag(id, group: group),
        isNot(
          remoteSoundTag(
            'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8',
            group: group,
          ),
        ),
      );
      expect(remoteSoundTag(id), hasLength(43));
      expect(remoteSoundTag(id), isNot(remoteSoundTag(id)));
    },
  );
}
