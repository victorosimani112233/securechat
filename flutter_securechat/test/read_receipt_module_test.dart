import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/chat/read_receipt_service.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/private_chat_control_support.dart';

void main() {
  test(
    'disabled read receipts mark locally without later disclosing old reads',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      final session = SessionStore(
        userId: 'me',
        accessToken: 'token',
        shareReadReceipts: false,
      );
      final service = ReadReceiptService(
        database: fixture.database,
        session: session,
        signaling: fixture.signaling,
        crypto: fixture.crypto,
        deliveredVisibilityDelay: Duration.zero,
      );
      await fixture.insertIncoming('private', senderId: 'alice');
      expect(await service.markConversationRead('alice'), 0);
      expect(
        (await fixture.database.messages.getById('private'))!.status,
        StorageMessageStatus.read,
      );
      expect(
        (await fixture.database.conversations.getById('alice'))!.unreadCount,
        0,
      );
      expect(fixture.signaling.sentMessages, isEmpty);
      session.shareReadReceipts = true;
      expect(await service.markConversationRead('alice'), 0);
      await fixture.insertIncoming('shared', senderId: 'alice');
      expect(await service.markConversationRead('alice'), 1);
      final receipt =
          fixture.signaling.sentMessages.single as EncryptedSignalMessage;
      expect(receipt.suppressPush, isTrue);
      expect(receipt.silentPush, isFalse);
      expect(
        (await fixture.sentControls())
            .whereType<DeliveryReceiptSignal>()
            .single
            .messageId,
        'shared',
      );
    },
  );
  test(
    'opening a chat marks incoming messages read and sends one receipt',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      await fixture.insertIncoming('m1', senderId: 'alice');
      await fixture.insertOutgoing('mine');

      final results = await Future.wait([
        fixture.service.markConversationRead('alice'),
        fixture.service.markConversationRead('alice'),
      ]);

      expect(results, [1, 1]);
      expect(
        (await fixture.database.messages.getById('m1'))?.status,
        StorageMessageStatus.read,
      );
      expect(
        (await fixture.database.messages.getById('mine'))?.status,
        StorageMessageStatus.sent,
      );
      final receipts = (await fixture.sentControls())
          .whereType<DeliveryReceiptSignal>()
          .toList(growable: false);
      expect(receipts, hasLength(1));
      expect(receipts.single.messageId, 'm1');
      expect(receipts.single.recipientId, 'alice');
      expect(receipts.single.status, 'READ');
    },
  );

  test(
    'rechecks a chat opened again while its previous read is being sent',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      final service = ReadReceiptService(
        database: fixture.database,
        session: SessionStore(userId: 'me', accessToken: 'test'),
        signaling: fixture.signaling,
        crypto: fixture.crypto,
        deliveredVisibilityDelay: const Duration(milliseconds: 60),
      );
      await fixture.insertIncoming('first', senderId: 'alice');
      // Await the unread count transition: the first read has taken its snapshot.
      final seen = fixture.database.conversations.getAll().firstWhere(
        (rows) => rows.any((row) => row.id == 'alice' && row.unreadCount == 0),
      );
      final first = service.markConversationRead('alice');
      await seen;
      await fixture.insertIncoming('next', senderId: 'alice');
      final second = service.markConversationRead('alice');
      await fixture.insertIncoming('not-seen', senderId: 'alice');
      await fixture.database.conversations.incrementUnreadCount('alice');
      await Future.wait([first, second]);
      expect(
        (await fixture.database.messages.getById('next'))?.status,
        StorageMessageStatus.read,
      );
      expect(
        (await fixture.database.messages.getById('not-seen'))?.status,
        StorageMessageStatus.delivered,
      );
      expect(
        (await fixture.database.conversations.getById('alice'))?.unreadCount,
        1,
      );
    },
  );

  // QA 2026-10-13 T7: yerel sistem satirina okundu bilgisi "SYSTEM" icin
  // oturum kurmaya calisiyordu.
  test('local system rows are read without a receipt', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    await fixture.insertIncoming('notice', senderId: 'SYSTEM');
    await fixture.insertIncoming('m1', senderId: 'alice');

    expect(await fixture.service.markConversationRead('alice'), 1);
    expect(
      (await fixture.database.messages.getById('notice'))!.status,
      StorageMessageStatus.read,
    );
    final receipts = (await fixture.sentControls())
        .whereType<DeliveryReceiptSignal>()
        .toList(growable: false);
    expect(receipts.map((receipt) => receipt.recipientId), ['alice']);
  });

  test(
    'a new message arriving in the open conversation gets its own receipt',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      await fixture.insertIncoming('m1', senderId: 'alice');
      expect(await fixture.service.markConversationRead('alice'), 1);
      await fixture.insertIncoming('m2', senderId: 'alice');

      expect(await fixture.service.markConversationRead('alice'), 1);
      expect(
        (await fixture.sentControls()).whereType<DeliveryReceiptSignal>().map(
          (receipt) => receipt.messageId,
        ),
        ['m1', 'm2'],
      );
    },
  );
}

class _Fixture {
  _Fixture({
    required this.directory,
    required this.database,
    required this.crypto,
    required this.signaling,
    required this.service,
  });

  final Directory directory;
  final SecureChatDatabase database;
  final LocalAeadCryptoService crypto;
  final InMemorySignalingService signaling;
  final ReadReceiptService service;

  static Future<_Fixture> open() async {
    final directory = await Directory.systemTemp.createTemp('read_receipt_');
    final crypto = LocalAeadCryptoService(
      SecretKey(List<int>.generate(32, (index) => index + 51)),
    );
    final database = await SecureChatDatabase.open(
      file: File('${directory.path}/database.securejson'),
      crypto: crypto,
    );
    await database.conversations.insert(
      const ConversationEntity(
        id: 'alice',
        peerId: 'alice',
        peerName: 'Alice',
        peerPhone: '+1',
        unreadCount: 2,
      ),
    );
    final signaling = InMemorySignalingService();
    await signaling.connect(
      userId: 'me',
      url: 'wss://test.invalid',
      accessToken: 'token',
    );
    return _Fixture(
      directory: directory,
      database: database,
      crypto: crypto,
      signaling: signaling,
      service: ReadReceiptService(
        database: database,
        session: SessionStore(userId: 'me', accessToken: 'token'),
        signaling: signaling,
        crypto: crypto,
        deliveredVisibilityDelay: Duration.zero,
      ),
    );
  }

  Future<void> insertIncoming(String id, {required String senderId}) =>
      database.messages.insert(
        MessageEntity(
          id: id,
          conversationId: 'alice',
          senderId: senderId,
          content: 'message',
          contentType: StorageMessageContentType.text,
          timestamp: DateTime.now().microsecondsSinceEpoch,
          status: StorageMessageStatus.delivered,
          isOutgoing: false,
        ),
      );

  Future<void> insertOutgoing(String id) => database.messages.insert(
    MessageEntity(
      id: id,
      conversationId: 'alice',
      senderId: 'me',
      content: 'outgoing',
      contentType: StorageMessageContentType.text,
      timestamp: DateTime.now().microsecondsSinceEpoch,
      status: StorageMessageStatus.sent,
      isOutgoing: true,
    ),
  );

  Future<List<SignalMessage>> sentControls() => Future.wait(
    signaling.sentMessages.whereType<EncryptedSignalMessage>().map(
      (wire) => decryptTestPrivateChatControl(crypto: crypto, wire: wire),
    ),
  );

  Future<void> close() async {
    await signaling.disconnect();
    await database.close();
    await directory.delete(recursive: true);
  }
}
