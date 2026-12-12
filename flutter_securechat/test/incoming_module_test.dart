import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/media/call_media_key.dart';
import 'package:flutter_securechat/src/chat/poll_service.dart';
import 'package:flutter_securechat/src/groups/private_group_control.dart';
import 'package:flutter_securechat/src/chat/message_interaction_service.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/incoming/message_envelope_parser.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/private_chat_control_support.dart';

void main() {
  test('queued legacy typing expires without a chat notification', () async {
    final f = await _Fixture.open();
    addTearDown(f.close);
    await f.database.conversations.insert(
      const ConversationEntity(
        id: 'alice',
        peerId: 'alice',
        peerName: 'Alice',
        peerPhone: '',
      ),
    );
    final messages = <IncomingMessageEvent>[];
    final events = <Map<String, bool>>[];
    final sub = f.handler.typingStates.listen(events.add);
    final accepted = f.handler.acceptedMessages.listen(messages.add);
    addTearDown(sub.cancel);
    addTearDown(accepted.cancel);
    for (final age in [const Duration(minutes: 5), Duration.zero]) {
      final typing = TypingIndicatorSignal(
        senderId: 'alice',
        recipientId: 'me',
        timestamp: DateTime.now().subtract(age),
        isTyping: true,
      );
      f.signaling.addIncoming(
        await encryptTestPrivateChatControl(crypto: f.crypto, control: typing),
      );
      await f.handler.waitForIdle();
      await Future<void>.delayed(Duration.zero);
      expect(events.any((e) => e['alice'] == true), age == Duration.zero);
      expect(messages, isEmpty);
    }
  });

  test(
    'group repair is quiet; an authenticated invitation arriving after it notifies once',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      final events = <IncomingMessageEvent>[];
      final sub = f.handler.acceptedMessages.listen(events.add);
      addTearDown(sub.cancel);
      final sender = PrivateGroupControlSender(
        crypto: f.crypto,
        signaling: f.signaling,
      );
      for (final invitation in [false, true, true]) {
        await sender.send(
          senderId: 'alice',
          groupId: 'g1',
          groupName: 'Grup',
          memberIds: ['alice', 'me'],
          recipients: ['me'],
          action: 'CREATE',
          isInvitation: invitation,
          sendSignal: (signal) async {
            expect(signal.silentPush, invitation);
            expect(signal.suppressPush, !invitation);
            expect(signal.encode(), isNot(contains('isInvitation')));
            f.signaling.addIncoming(signal);
            return true;
          },
        );
        await f.handler.waitForIdle();
        await Future<void>.delayed(Duration.zero);
        expect(events.length, invitation ? 1 : 0);
      }
      expect(events.single.preview, 'Bir gruba eklendiniz.');
      expect(events.single.isGroupInvitation, isTrue);
      expect((await f.database.conversations.getById('g1'))!.unreadCount, 1);
    },
  );

  test(
    'only a verified offline missed call is recorded and notified once',
    () async {
      final notices = <CallLogEntity>[];
      final fixture = await _Fixture.open(
        onMissedCall: (entry) async => notices.add(entry),
      );
      addTearDown(fixture.close);
      final control = MissedCallSignal(
        senderId: 'alice',
        recipientId: 'me',
        timestamp: DateTime(2026),
        callId: 'abc-${List.filled(32, 'a').join()}',
        callType: 'VOICE',
      );
      fixture.signaling.addIncoming(control);
      await fixture.handler.waitForIdle();
      expect(await fixture.database.callLogs.getAll().first, isEmpty);
      for (var i = 0; i < 2; i++) {
        fixture.signaling.addIncoming(
          await encryptTestPrivateChatControl(
            crypto: fixture.crypto,
            control: control,
          ),
        );
      }
      await fixture.handler.waitForIdle();

      final log = (await fixture.database.callLogs.getAll().first).single;
      expect(log.status, 'MISSED');
      expect(log.direction, 'INCOMING');
      expect(log.peerId, 'alice');
      expect(log.timestamp, control.timestamp.millisecondsSinceEpoch);
      expect(notices.single.id, log.id);
      expect(notices.single.callType, 'VOICE');
    },
  );

  test(
    'receiving a private READ updates the sent message without creating a notification',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      final notices = <IncomingMessageEvent>[];
      final subscription = f.handler.acceptedMessages.listen(notices.add);
      addTearDown(subscription.cancel);
      await f.database.conversations.insert(
        const ConversationEntity(
          id: 'alice',
          peerId: 'alice',
          peerName: 'Alice',
          peerPhone: '',
          unreadCount: 1,
        ),
      );
      for (final outgoing in [false, true]) {
        final id = outgoing ? 'sent' : 'other-unread';
        await f.database.messages.insert(
          MessageEntity(
            id: id,
            conversationId: 'alice',
            senderId: outgoing ? 'me' : 'alice',
            content: 'hello',
            contentType: StorageMessageContentType.text,
            timestamp: 1,
            status: StorageMessageStatus.delivered,
            isOutgoing: outgoing,
          ),
        );
      }
      f.signaling.addIncoming(
        await encryptTestPrivateChatControl(
          crypto: f.crypto,
          control: DeliveryReceiptSignal(
            senderId: 'alice',
            recipientId: 'me',
            timestamp: DateTime.now(),
            messageId: 'sent',
            status: 'READ',
          ),
        ),
      );
      await f.handler.waitForIdle();
      expect(
        (await f.database.messages.getById('sent'))!.status,
        StorageMessageStatus.read,
      );
      expect(notices, isEmpty);
      final eligible = f.database.messages.isUnreadIncoming;
      expect(eligible('alice', 'other-unread'), isTrue);
      expect(eligible('alice', 'sent'), isFalse);
      expect(eligible('bob', 'other-unread'), isFalse);
      await f.database.messages.updateStatus(
        'other-unread',
        StorageMessageStatus.read,
      );
      expect(eligible('alice', 'other-unread'), isFalse);
    },
  );

  for (final shareReads in [true, false]) {
    test(
      'private group receipts track each recipient (sharing $shareReads)',
      () async {
        final fixture = await _Fixture.open(shareReadReceipts: shareReads);
        addTearDown(fixture.close);
        await fixture.database.conversations.insert(
          const ConversationEntity(
            id: 'group-receipts',
            peerId: 'group-receipts',
            peerName: 'Test group',
            peerPhone: '',
            isGroup: true,
            groupMembers: 'me,alice,bob',
          ),
        );
        await fixture.database.messages.insert(
          const MessageEntity(
            id: 'group-out',
            conversationId: 'group-receipts',
            senderId: 'me',
            content: 'Hello group',
            contentType: StorageMessageContentType.text,
            timestamp: 1,
            status: StorageMessageStatus.sent,
            isOutgoing: true,
            receiptRecipients: ['alice', 'bob'],
          ),
        );
        for (final recipient in ['alice', 'bob']) {
          await fixture.database.pendingSignals.put(
            PendingSignalEntity(
              id: List.filled(43, recipient == 'alice' ? 'A' : 'B').join(),
              encodedSignal: '{}',
              createdAt: 1,
              messageId: 'group-out',
              recipientId: recipient,
              retainUntilReceipt: true,
            ),
          );
        }
        Future<void> receipt(String sender, String status) async {
          fixture.signaling.addIncoming(
            await encryptTestPrivateChatControl(
              crypto: fixture.crypto,
              control: DeliveryReceiptSignal(
                senderId: sender,
                recipientId: 'me',
                timestamp: DateTime.now(),
                messageId: 'group-out',
                status: status,
              ),
            ),
          );
          await fixture.handler.waitForIdle();
        }

        await receipt('outsider', 'READ');
        expect(await fixture.database.pendingSignals.count(), 2);
        expect(
          (await fixture.database.messages.getById('group-out'))!.readBy,
          isEmpty,
        );

        await receipt('alice', 'READ');
        var message = (await fixture.database.messages.getById('group-out'))!;
        expect(message.status, StorageMessageStatus.sent);
        expect(message.deliveredTo, ['alice']);
        expect(message.readBy, shareReads ? ['alice'] : isEmpty);
        expect(await fixture.database.pendingSignals.count(), 1);
        await receipt('alice', 'DELIVERED');
        await receipt('alice', 'READ');
        expect(await fixture.database.pendingSignals.count(), 1);

        await receipt('bob', 'DELIVERED');
        message = (await fixture.database.messages.getById('group-out'))!;
        expect(message.status, StorageMessageStatus.delivered);
        expect(message.deliveredTo, unorderedEquals(['alice', 'bob']));
        expect(message.readBy, shareReads ? ['alice'] : isEmpty);
        expect(await fixture.database.pendingSignals.count(), 0);

        await receipt('bob', 'READ');
        await receipt('alice', 'DELIVERED');
        message = (await fixture.database.messages.getById('group-out'))!;
        expect(
          message.status,
          shareReads
              ? StorageMessageStatus.read
              : StorageMessageStatus.delivered,
        );
        expect(
          message.readBy,
          shareReads ? unorderedEquals(['alice', 'bob']) : isEmpty,
        );
      },
    );
  }
  test(
    'private read receipt is only treated as delivery while sharing is disabled',
    () async {
      final fixture = await _Fixture.open(shareReadReceipts: false);
      addTearDown(fixture.close);
      await fixture.database.conversations.insert(
        const ConversationEntity(
          id: 'alice',
          peerId: 'alice',
          peerName: 'Alice',
          peerPhone: '',
        ),
      );
      await fixture.database.messages.insert(
        const MessageEntity(
          id: 'private-read',
          conversationId: 'alice',
          senderId: 'me',
          content: 'Hello',
          contentType: StorageMessageContentType.text,
          timestamp: 1,
          status: StorageMessageStatus.sent,
          isOutgoing: true,
        ),
      );
      fixture.signaling.addIncoming(
        await encryptTestPrivateChatControl(
          crypto: fixture.crypto,
          control: DeliveryReceiptSignal(
            senderId: 'alice',
            recipientId: 'me',
            timestamp: DateTime.now(),
            messageId: 'private-read',
            status: 'READ',
          ),
        ),
      );
      await fixture.handler.waitForIdle();
      expect(
        (await fixture.database.messages.getById('private-read'))!.status,
        StorageMessageStatus.delivered,
      );
    },
  );
  test('message envelope parser preserves all ordered metadata', () {
    final parsed = parseMessageEnvelope(
      'MSGID:m1:REPLY:r1:EXP:9000:VIEWONCE:MENTION:me,bob:POLL:{"q":"?"}',
    );
    expect(parsed.messageId, 'm1');
    expect(parsed.replyToId, 'r1');
    expect(parsed.absoluteExpiresAt, 9000);
    expect(parsed.isViewOnce, isTrue);
    expect(parsed.mentionedUserIds, ['me', 'bob']);
    expect(parsed.contentType, StorageMessageContentType.poll);
    expect(parsed.content, '{"q":"?"}');
  });

  test(
    'a call media key is routed to the call manager, not the chat',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      final mediaKey = CallMediaKey.generate(callId: 'call-1');
      final envelope = await fixture.crypto.encryptDirect(
        recipientId: 'me',
        plaintext: mediaKey.encode(),
      );

      fixture.signaling.addIncoming(
        EncryptedSignalMessage(
          senderId: 'alice',
          recipientId: 'me',
          timestamp: DateTime.fromMillisecondsSinceEpoch(2000),
          envelope: envelope,
        ),
      );
      await fixture.handler.waitForIdle();

      expect(fixture.receivedMediaKeys, [('alice', mediaKey.encode())]);
      // Anahtar bir sohbet mesaji degildir; veritabanina yazilmamali.
      expect(await fixture.database.messages.getMessageCount('alice'), 0);
    },
  );

  test('a call media key addressed to someone else is ignored', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    final mediaKey = CallMediaKey.generate(callId: 'call-1');
    final envelope = await fixture.crypto.encryptDirect(
      recipientId: 'me',
      plaintext: mediaKey.encode(),
    );

    fixture.signaling.addIncoming(
      EncryptedSignalMessage(
        senderId: 'alice',
        recipientId: 'someone-else',
        timestamp: DateTime.fromMillisecondsSinceEpoch(2000),
        envelope: envelope,
      ),
    );
    await fixture.handler.waitForIdle();

    expect(fixture.receivedMediaKeys, isEmpty);
    expect(await fixture.database.messages.getMessageCount('alice'), 0);
  });

  test('incoming direct message decrypts, deduplicates and receipts', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    final envelope = await fixture.crypto.encryptDirect(
      recipientId: 'me',
      plaintext: 'MSGID:m1:hello',
    );
    final signal = EncryptedSignalMessage(
      senderId: 'alice',
      recipientId: 'me',
      timestamp: DateTime.fromMillisecondsSinceEpoch(1000),
      envelope: envelope,
    );
    final notification = fixture.handler.acceptedMessages.first;

    fixture.signaling.addIncoming(signal);
    fixture.signaling.addIncoming(signal);
    await fixture.handler.waitForIdle();

    expect((await fixture.database.messages.getById('m1'))?.content, 'hello');
    expect(await fixture.database.messages.getMessageCount('alice'), 1);
    final receiptWire = fixture.signaling.sentMessages
        .whereType<EncryptedSignalMessage>()
        .single;
    final receipt = await decryptTestPrivateChatControl(
      crypto: fixture.crypto,
      wire: receiptWire,
    );
    expect(receipt, isA<DeliveryReceiptSignal>());
    expect(receiptWire.toJson(), isNot(containsPair('messageId', anything)));
    expect(receiptWire.toJson()['type'], 'encrypted_message');
    final event = await notification;
    expect(event.conversationId, 'alice');
    // Kisi kaydi yokken ic kimlik ad olarak ne saklanir ne gosterilir
    // (QA 2026-10-12 Bulgu 3).
    expect(event.title, 'Bilinmeyen kişi');
    expect(
      (await fixture.database.conversations.getById('alice'))?.peerName,
      '',
    );
    expect(event.preview, 'hello');
  });

  test(
    'transport ACK follows persistence and duplicate token skips decrypt',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      final envelope = await fixture.crypto.encryptDirect(
        recipientId: 'me',
        plaintext: 'MSGID:acked-1:hello',
      );
      final deliveryToken = List.filled(43, 'B').join();
      final signal = EncryptedSignalMessage(
        senderId: 'alice',
        recipientId: 'me',
        timestamp: DateTime.fromMillisecondsSinceEpoch(1000),
        envelope: envelope,
        deliveryToken: deliveryToken,
      );

      fixture.signaling.addIncoming(signal);
      await fixture.handler.waitForIdle();
      expect(await fixture.database.messages.getById('acked-1'), isNotNull);
      expect(
        await fixture.database.cryptoState.get(
          'processed-delivery:$deliveryToken',
        ),
        isNotNull,
      );
      expect(
        fixture.signaling.sentMessages.whereType<DeliveryTransportAckSignal>(),
        hasLength(1),
      );

      fixture.signaling.addIncoming(signal);
      await fixture.handler.waitForIdle();
      expect(await fixture.database.messages.getMessageCount('alice'), 1);
      expect(
        fixture.signaling.sentMessages.whereType<DeliveryTransportAckSignal>(),
        hasLength(2),
      );
    },
  );

  test(
    'cleanup requires a stored read row for the exact chat and delivery',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      final a1 = 'A' * 43;
      final a2 = 'B' * 43;
      Future<void> deliver(String id, String token) async {
        fixture.signaling.addIncoming(
          EncryptedSignalMessage(
            senderId: 'alice',
            recipientId: 'me',
            timestamp: DateTime.now(),
            envelope: await fixture.crypto.encryptDirect(
              recipientId: 'me',
              plaintext: 'MSGID:$id:hello',
            ),
            deliveryToken: token,
          ),
        );
        await fixture.handler.waitForIdle();
      }

      await deliver('first', a1);
      expect(await fixture.handler.isReadDelivery('alice', a1), isFalse);
      await fixture.database.messages.updateStatus(
        'first',
        StorageMessageStatus.read,
      );
      expect(await fixture.handler.isReadDelivery('alice', a1), isTrue);
      expect(await fixture.handler.isReadDelivery('other', a1), isFalse);
      expect(await fixture.handler.isReadDelivery('alice', a2), isFalse);
      await deliver('second', a2);
      expect(await fixture.handler.isReadDelivery('alice', a2), isFalse);
      await fixture.database.messages.delete('first');
      expect(await fixture.handler.isReadDelivery('alice', a1), isFalse);
    },
  );

  test(
    'failed receipt keeps processed token and retry completes without duplicate',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      final envelope = await fixture.crypto.encryptDirect(
        recipientId: 'me',
        plaintext: 'MSGID:receipt-retry:hello',
      );
      final deliveryToken = List.filled(43, 'R').join();
      final signal = EncryptedSignalMessage(
        senderId: 'alice',
        recipientId: 'me',
        timestamp: DateTime.fromMillisecondsSinceEpoch(1000),
        envelope: envelope,
        deliveryToken: deliveryToken,
      );

      fixture.signaling.setConnected(false);
      fixture.signaling.addIncoming(signal);
      await fixture.handler.waitForIdle();

      expect(
        await fixture.database.cryptoState.get(
          'processed-delivery:$deliveryToken',
        ),
        isNotNull,
      );
      expect(
        await fixture.database.messages.getById('receipt-retry'),
        isNotNull,
      );
      expect(fixture.signaling.sentMessages, isEmpty);

      fixture.signaling.setConnected(true);
      fixture.signaling.addIncoming(signal);
      await fixture.handler.waitForIdle();

      expect(await fixture.database.messages.getMessageCount('alice'), 1);
      expect(
        fixture.signaling.sentMessages.whereType<EncryptedSignalMessage>(),
        hasLength(1),
      );
      expect(
        fixture.signaling.sentMessages.whereType<DeliveryTransportAckSignal>(),
        hasLength(1),
      );
    },
  );

  test(
    'incoming group message carries opaque group id and stores in group',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      await fixture.database.conversations.insert(
        const ConversationEntity(
          id: 'group-secret',
          peerId: 'group-secret',
          peerName: 'Hidden Name',
          peerPhone: '',
          isGroup: true,
        ),
      );
      final envelope = await fixture.crypto.encryptGroup(
        senderId: 'alice',
        groupId: 'group-secret',
        plaintext: 'MSGID:g1:team secret',
      );
      expect(envelope, isNot(contains('group-secret')));
      expect(envelope, isNot(contains('Hidden Name')));

      fixture.signaling.addIncoming(
        EncryptedSignalMessage(
          senderId: 'alice',
          recipientId: 'me',
          timestamp: DateTime.fromMillisecondsSinceEpoch(2000),
          envelope: envelope,
        ),
      );
      await _eventually(
        () async => await fixture.database.messages.getById('g1') != null,
      );
      expect(
        (await fixture.database.messages.getById('g1'))?.conversationId,
        'group-secret',
      );
    },
  );

  test(
    'plaintext controls are rejected, private receipts are monotonic and tamper is dropped',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      await fixture.database.conversations.insert(
        const ConversationEntity(
          id: 'alice',
          peerId: 'alice',
          peerName: 'Alice',
          peerPhone: '',
        ),
      );
      await fixture.database.messages.insert(
        const MessageEntity(
          id: 'out',
          conversationId: 'alice',
          senderId: 'me',
          content: 'outgoing',
          contentType: StorageMessageContentType.text,
          timestamp: 1,
          status: StorageMessageStatus.sent,
          isOutgoing: true,
        ),
      );
      await fixture.database.pendingSignals.put(
        PendingSignalEntity(
          id: List.filled(43, 'C').join(),
          encodedSignal: '{}',
          createdAt: 1,
          messageId: 'out',
          recipientId: 'alice',
          retainUntilReceipt: true,
        ),
      );
      fixture.signaling.addIncoming(
        DeliveryReceiptSignal(
          senderId: 'alice',
          recipientId: 'me',
          timestamp: DateTime.now(),
          messageId: 'out',
          status: 'DELIVERED',
        ),
      );
      fixture.signaling.addIncoming(
        EncryptedSignalMessage(
          senderId: 'alice',
          recipientId: 'me',
          timestamp: DateTime.now(),
          envelope: 'E2EE:v1:LOCAL_AES_GCM:bad:bad:bad',
          deliveryToken: List.filled(43, 'D').join(),
        ),
      );
      await fixture.handler.waitForIdle();
      expect(
        (await fixture.database.messages.getById('out'))?.status,
        StorageMessageStatus.sent,
      );
      expect(await fixture.database.messages.getMessageCount('alice'), 1);
      expect(await fixture.database.pendingSignals.count(), 1);
      expect(
        fixture.signaling.sentMessages.whereType<DeliveryTransportAckSignal>(),
        isEmpty,
      );

      fixture.signaling.addIncoming(
        await encryptTestPrivateChatControl(
          crypto: fixture.crypto,
          control: DeliveryReceiptSignal(
            senderId: 'alice',
            recipientId: 'me',
            timestamp: DateTime.now(),
            messageId: 'out',
            status: 'READ',
          ),
        ),
      );
      await fixture.handler.waitForIdle();
      expect(
        (await fixture.database.messages.getById('out'))?.status,
        StorageMessageStatus.read,
      );
      expect(await fixture.database.pendingSignals.count(), 0);
    },
  );

  test('incoming encrypted poll vote updates option voter lists', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    await fixture.insertPoll();
    fixture.signaling.addIncoming(await fixture.pollVote());
    await fixture.handler.waitForIdle();
    final updated = await fixture.database.messages.getById('poll-1');
    expect(PollData.parse(updated!.content).votes[0], ['alice']);
  });

  test('a reliable poll vote is acknowledged only after it is saved', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    await fixture.insertPoll();
    final events = <IncomingMessageEvent>[];
    final subscription = fixture.handler.acceptedMessages.listen(events.add);
    addTearDown(subscription.cancel);
    final token = 'V' * 43;
    final signal = await fixture.pollVote(token: token);
    Future<void> deliver() async {
      fixture.signaling.addIncoming(signal);
      await fixture.handler.waitForIdle();
    }

    Future<PollData> poll() async => PollData.parse(
      (await fixture.database.messages.getById('poll-1'))!.content,
    );
    fixture.database.store.failMidTransaction = true;
    await deliver();
    expect((await poll()).totalVotes, 0);
    expect(fixture.signaling.sentMessages, isEmpty);
    expect(
      await fixture.database.cryptoState.get('processed-delivery:$token'),
      isNull,
    );

    await deliver();
    expect((await poll()).votes[0], ['alice']);
    expect(
      fixture.signaling.sentMessages.whereType<DeliveryTransportAckSignal>(),
      hasLength(1),
    );

    await deliver();
    expect((await poll()).votes[0], ['alice']);
    expect(
      fixture.signaling.sentMessages.whereType<DeliveryTransportAckSignal>(),
      hasLength(2),
    );
    expect(
      fixture.signaling.sentMessages.whereType<EncryptedSignalMessage>(),
      isEmpty,
    );
    expect(events, isEmpty);
  });

  test(
    'repeated encrypted selections and withdrawals leave the intended vote',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      await fixture.insertPoll();
      for (final selected in [true, true, false, false]) {
        fixture.signaling.addIncoming(
          await fixture.pollVote(selected: selected),
        );
        await fixture.handler.waitForIdle();
        final message = await fixture.database.messages.getById('poll-1');
        expect(
          PollData.parse(message!.content).votes,
          selected
              ? {
                  0: ['alice'],
                }
              : isEmpty,
        );
      }
    },
  );

  test(
    'foreground and background cannot toggle the same delivered vote twice',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      await fixture.insertPoll();
      final database = await SecureChatDatabase.open(
        file: File('${fixture.directory.path}/db.securejson'),
        crypto: fixture.crypto,
      );
      addTearDown(database.close);
      final signaling = InMemorySignalingService();
      final crypto = _PausedDirectDecrypt(_Fixture.testKey);
      final background = IncomingMessageHandler(
        database: database,
        signaling: signaling,
        crypto: crypto,
        session: SessionStore(userId: 'me', accessToken: 'token'),
      )..start();
      addTearDown(background.close);

      final signal = await fixture.pollVote(token: 'V' * 43);
      signaling.addIncoming(signal);
      try {
        await crypto.decrypted.future.timeout(const Duration(seconds: 5));
        fixture.signaling.addIncoming(signal);
        await fixture.handler.waitForIdle();
        expect(
          fixture.signaling.sentMessages
              .whereType<DeliveryTransportAckSignal>(),
          hasLength(1),
        );
      } finally {
        crypto.resume.complete();
      }
      await background.waitForIdle();
      final message = await database.messages.getById('poll-1');
      expect(PollData.parse(message!.content).votes[0], ['alice']);
    },
  );

  test('incoming reaction preserves emoji to voter-list schema', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    await fixture.database.conversations.insert(
      const ConversationEntity(
        id: 'alice',
        peerId: 'alice',
        peerName: 'Alice',
        peerPhone: '',
      ),
    );
    await fixture.database.messages.insert(
      const MessageEntity(
        id: 'reaction-1',
        conversationId: 'alice',
        senderId: 'me',
        content: 'hello',
        contentType: StorageMessageContentType.text,
        timestamp: 1,
        status: StorageMessageStatus.sent,
        isOutgoing: true,
      ),
    );
    fixture.signaling.addIncoming(
      await encryptTestPrivateChatControl(
        crypto: fixture.crypto,
        control: MessageReactionSignal(
          senderId: 'alice',
          recipientId: 'me',
          timestamp: DateTime.now(),
          messageId: 'reaction-1',
          emoji: '👍',
        ),
      ),
    );
    await _eventually(() async {
      final message = await fixture.database.messages.getById('reaction-1');
      return parseReactions(message!.reactions)['👍']?.contains('alice') ??
          false;
    });
    fixture.signaling.addIncoming(
      await encryptTestPrivateChatControl(
        crypto: fixture.crypto,
        control: MessageReactionSignal(
          senderId: 'alice',
          recipientId: 'me',
          timestamp: DateTime.now(),
          messageId: 'reaction-1',
          emoji: '👍',
          remove: true,
        ),
      ),
    );
    await _eventually(() async {
      final message = await fixture.database.messages.getById('reaction-1');
      return parseReactions(message!.reactions).isEmpty;
    });
  });

  test('incoming disappearing timer is visible to the recipient', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    await fixture.database.conversations.insert(
      const ConversationEntity(
        id: 'alice',
        peerId: 'alice',
        peerName: 'Alice',
        peerPhone: '',
      ),
    );
    final changedAt = DateTime.now();
    fixture.signaling.addIncoming(
      await encryptTestPrivateChatControl(
        crypto: fixture.crypto,
        control: DisappearingTimerSignal(
          senderId: 'alice',
          recipientId: 'me',
          timestamp: changedAt,
          durationMs: const Duration(hours: 1).inMilliseconds,
          conversationId: 'alice',
        ),
      ),
    );
    await fixture.handler.waitForIdle();

    final conversation = (await fixture.database.conversations.getById(
      'alice',
    ))!;
    expect(
      conversation.disappearingDuration,
      const Duration(hours: 1).inMilliseconds,
    );
    final messages = await fixture.database.messages.getMessagesImmediate(
      'alice',
    );
    expect(messages, hasLength(1));
    expect(messages.single.contentType, StorageMessageContentType.system);
    expect(messages.single.content, contains('Alice'));
    expect(messages.single.content, contains('1 saat'));
    expect(conversation.lastMessage, messages.single.content);
  });

  // QA 2026-10-13 T18: gonderen birebir sohbette kendi sohbet kimligini, yani
  // ALICININ userId'sini yollar. Alici bunu kendi sohbet kimligi sanip hic
  // bulamiyordu.
  test('a direct timer uses the sender, not the sender\'s chat id', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    for (final peer in ['alice', 'bob']) {
      await fixture.database.conversations.insert(
        ConversationEntity(
          id: peer,
          peerId: peer,
          peerName: peer,
          peerPhone: '',
        ),
      );
    }
    for (final conversationId in ['me', 'bob']) {
      fixture.signaling.addIncoming(
        await encryptTestPrivateChatControl(
          crypto: fixture.crypto,
          control: DisappearingTimerSignal(
            senderId: 'alice',
            recipientId: 'me',
            timestamp: DateTime.now(),
            durationMs: const Duration(days: 7).inMilliseconds,
            conversationId: conversationId,
          ),
        ),
      );
    }
    await fixture.handler.waitForIdle();

    final alice = (await fixture.database.conversations.getById('alice'))!;
    expect(alice.disappearingDuration, const Duration(days: 7).inMilliseconds);
    final bob = (await fixture.database.conversations.getById('bob'))!;
    expect(bob.disappearingDuration, 0, reason: 'baska sohbet degismez');
    expect(
      await fixture.database.messages.getMessagesImmediate('bob'),
      isEmpty,
    );
  });

  // Cihaz testi 2026-10-13: adi bilinmeyen gonderenin sure satirinda ham
  // UUID gorunuyordu.
  test('a timer notice never shows the raw sender id', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    const peer = '18e747ce-5b72-4ca8-9b46-955dbf7b949a';
    await fixture.database.conversations.insert(
      const ConversationEntity(
        id: peer,
        peerId: peer,
        peerName: peer,
        peerPhone: '',
      ),
    );
    fixture.signaling.addIncoming(
      await encryptTestPrivateChatControl(
        crypto: fixture.crypto,
        control: DisappearingTimerSignal(
          senderId: peer,
          recipientId: 'me',
          timestamp: DateTime.now(),
          durationMs: const Duration(hours: 1).inMilliseconds,
          conversationId: 'me',
        ),
      ),
    );
    await fixture.handler.waitForIdle();
    final notice = (await fixture.database.messages.getMessagesImmediate(
      peer,
    )).single.content;
    expect(notice, isNot(contains(peer)));
    expect(notice, contains('1 saat'));
  });

  test('authenticated author may edit only their own message', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    await fixture.database.conversations.insert(
      const ConversationEntity(
        id: 'alice',
        peerId: 'alice',
        peerName: 'Alice',
        peerPhone: '',
      ),
    );
    for (final message in const [
      MessageEntity(
        id: 'remote',
        conversationId: 'alice',
        senderId: 'alice',
        content: 'remote old',
        contentType: StorageMessageContentType.text,
        timestamp: 1,
        status: StorageMessageStatus.delivered,
        isOutgoing: false,
      ),
      MessageEntity(
        id: 'local',
        conversationId: 'alice',
        senderId: 'me',
        content: 'local old',
        contentType: StorageMessageContentType.text,
        timestamp: 2,
        status: StorageMessageStatus.sent,
        isOutgoing: true,
      ),
    ]) {
      await fixture.database.messages.insert(message);
    }
    for (final id in ['remote', 'local']) {
      fixture.signaling.addIncoming(
        await encryptTestPrivateChatControl(
          crypto: fixture.crypto,
          control: MessageEditSignal(
            senderId: 'alice',
            recipientId: 'me',
            timestamp: DateTime.now(),
            messageId: id,
            newContent: 'changed',
          ),
        ),
      );
    }
    await fixture.handler.waitForIdle();
    expect(
      (await fixture.database.messages.getById('remote'))?.content,
      'changed',
    );
    expect(
      (await fixture.database.messages.getById('local'))?.content,
      'local old',
    );
  });
}

class _Fixture {
  _Fixture(
    this.directory,
    this.database,
    this.crypto,
    this.signaling,
    this.handler,
    this.receivedMediaKeys,
  );
  final Directory directory;
  final SecureChatDatabase database;
  final LocalAeadCryptoService crypto;
  final InMemorySignalingService signaling;
  final IncomingMessageHandler handler;
  final List<(String, String)> receivedMediaKeys;

  static SecretKey get testKey =>
      SecretKey(List.generate(32, (index) => index + 3));

  Future<EncryptedSignalMessage> pollVote({
    String? token,
    bool? selected,
  }) async {
    final flag = switch (selected) {
      true => ':1',
      false => ':0',
      null => '',
    };
    return EncryptedSignalMessage(
      senderId: 'alice',
      recipientId: 'me',
      timestamp: DateTime.now(),
      envelope: await crypto.encryptDirect(
        recipientId: 'me',
        plaintext: 'MSGID:vote-1:POLLVOTE:poll-1:0$flag',
      ),
      deliveryToken: token,
    );
  }

  static Future<_Fixture> open({
    bool shareReadReceipts = true,
    Future<void> Function(CallLogEntity)? onMissedCall,
  }) async {
    final directory = await Directory.systemTemp.createTemp('incoming_test_');
    final crypto = LocalAeadCryptoService(testKey);
    final database = await SecureChatDatabase.open(
      file: File('${directory.path}/db.securejson'),
      crypto: crypto,
    );
    final signaling = InMemorySignalingService();
    await signaling.connect(
      userId: 'me',
      url: 'ws://local',
      accessToken: 'token',
    );
    final mediaKeys = <(String, String)>[];
    final handler = IncomingMessageHandler(
      signaling: signaling,
      crypto: crypto,
      database: database,
      session: SessionStore(
        userId: 'me',
        accessToken: 'token',
        shareReadReceipts: shareReadReceipts,
      ),
      onMissedCall: onMissedCall,
      applyCallMediaKey:
          ({required String senderId, required String payload}) async {
            mediaKeys.add((senderId, payload));
          },
    )..start();
    return _Fixture(directory, database, crypto, signaling, handler, mediaKeys);
  }

  Future<void> insertPoll() async {
    await database.conversations.insert(
      const ConversationEntity(
        id: 'alice',
        peerId: 'alice',
        peerName: 'Alice',
        peerPhone: '',
      ),
    );
    await database.messages.insert(
      MessageEntity(
        id: 'poll-1',
        conversationId: 'alice',
        senderId: 'me',
        content: PollData(
          question: 'Devam?',
          options: const ['Evet', 'Hayır'],
          singleChoice: true,
        ).encode(),
        contentType: StorageMessageContentType.poll,
        timestamp: 1,
        status: StorageMessageStatus.sent,
        isOutgoing: true,
      ),
    );
  }

  Future<void> close() async {
    await handler.close();
    await database.close();
    await directory.delete(recursive: true);
  }
}

class _PausedDirectDecrypt extends LocalAeadCryptoService {
  _PausedDirectDecrypt(super.key);

  final decrypted = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<String> decryptDirect({
    required String senderId,
    required String envelope,
  }) async {
    final plaintext = await super.decryptDirect(
      senderId: senderId,
      envelope: envelope,
    );
    decrypted.complete();
    await resume.future;
    return plaintext;
  }
}

Future<void> _eventually(Future<bool> Function() predicate) async {
  for (var attempt = 0; attempt < 30; attempt++) {
    if (await predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Condition was not satisfied before timeout');
}
