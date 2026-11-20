import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/notifications/message_notification_service.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late SecureChatDatabase database;
  late LocalAeadCryptoService crypto;
  late InMemorySignalingService signaling;
  late IncomingMessageHandler incoming;
  late MessageNotificationCoordinator notifications;
  late _Presenter presenter;
  final now = DateTime.now();

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('elcim_expiry_');
    addTearDown(() => directory.delete(recursive: true));
    crypto = LocalAeadCryptoService(SecretKey(List.filled(32, 1)));
    database = await SecureChatDatabase.open(
      file: File('${directory.path}/test.db'),
      crypto: crypto,
    );
    addTearDown(database.close);
    signaling = InMemorySignalingService();
    addTearDown(signaling.dispose);
    await signaling.connect(
      userId: 'me',
      url: 'ws://local',
      accessToken: 'test',
    );
    final session = SessionStore(userId: 'me', accessToken: 'test');
    incoming = IncomingMessageHandler(
      signaling: signaling,
      crypto: crypto,
      database: database,
      session: session,
    )..start();
    addTearDown(incoming.close);
    presenter = _Presenter();
    notifications = MessageNotificationCoordinator(
      incomingMessages: incoming.acceptedMessages,
      session: session,
      presenter: presenter,
      unreadCounts: database.conversations.unreadCounts,
    )..setAppForeground(false);
    await notifications.start();
    addTearDown(notifications.close);
  });

  Future<void> deliver(
    DateTime expiry, {
    int copies = 1,
    String id = "expiry-test",
    String token = "E",
  }) async {
    final envelope = await crypto.encryptDirect(
      recipientId: 'me',
      plaintext: 'MSGID:$id:EXP:${expiry.millisecondsSinceEpoch}:test',
    );
    final signal = EncryptedSignalMessage(
      senderId: 'alice',
      recipientId: 'me',
      timestamp: now.subtract(const Duration(minutes: 2)),
      envelope: envelope,
      deliveryToken: token * 43,
    );
    for (var i = 0; i < copies; i++) {
      signaling.addIncoming(signal);
      await incoming.waitForIdle();
    }
    await Future<void>.delayed(Duration.zero);
    await notifications.waitForIdle();
  }

  test(
    'a reliable message that expired offline is acknowledged silently',
    () async {
      await deliver(now.subtract(const Duration(minutes: 1)), copies: 2);
      expect(
        {
          'ack': signaling.sentMessages
              .whereType<DeliveryTransportAckSignal>()
              .length,
          'messages': await database.messages.getMessageCount('alice'),
          'unread': (await database.conversations.unreadCounts())['alice'] ?? 0,
          'notifications': presenter.shown,
        },
        {'ack': 2, 'messages': 0, 'unread': 0, 'notifications': 0},
      );
    },
  );

  test(
    'expiry clears the unread count when the only unread message expires',
    () async {
      final expiry = now.add(const Duration(hours: 1));
      await deliver(expiry);
      expect(presenter.shown, 1);
      expect((await database.conversations.unreadCounts())['alice'], 1);
      expect(
        await database.messages.deleteExpiredMessages(
          expiry.millisecondsSinceEpoch + 1,
        ),
        1,
      );
      expect(await database.messages.getMessageCount('alice'), 0);
      expect((await database.conversations.unreadCounts())['alice'] ?? 0, 0);
    },
  );
  test('expiry preserves the later unread message and its preview', () async {
    final expiry = now.add(const Duration(minutes: 1));
    await deliver(expiry);
    await deliver(now.add(const Duration(hours: 1)), id: 'keep', token: 'F');
    expect((await database.conversations.unreadCounts())['alice'], 2);
    await database.messages.deleteExpiredMessages(
      expiry.millisecondsSinceEpoch + 1,
    );
    expect(await database.messages.getById('keep'), isNotNull);
    expect((await database.conversations.unreadCounts())['alice'], 1);
    expect(
      (await database.conversations.getById('alice'))?.lastMessage,
      'test',
    );
  });
}

class _Presenter extends Fake implements LocalNotificationPresenter {
  int shown = 0;

  @override
  Stream<NotificationDismissal> get dismissals => const Stream.empty();

  @override
  Future<void> initialize() async {}

  @override
  Future<void> show(LocalMessageNotification notification) async {
    shown++;
  }
}
