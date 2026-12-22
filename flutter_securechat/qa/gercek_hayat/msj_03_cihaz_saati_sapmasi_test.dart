import 'dart:io';
import 'package:flutter_securechat/src/core/delivery_clock.dart';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/background/background_scheduler.dart';
import 'package:flutter_securechat/src/background/scheduled_message_service.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/domain/send_message_use_case.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/server_time.dart';

class _NoopScheduler extends Fake implements BackgroundScheduler {
  @override
  Future<void> scheduleMessage(ScheduledMessageEntity message) async {}

  @override
  Future<void> cancelScheduledMessage(String id) async {}
}

void main() {
  late Directory dir;
  late SecureChatDatabase database;
  late LocalAeadCryptoService crypto;
  late InMemorySignalingService signaling;
  late SessionStore session;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('msj03_');
    addTearDown(() => dir.delete(recursive: true));
    crypto = LocalAeadCryptoService(SecretKey(List.filled(32, 7)));
    database = await SecureChatDatabase.open(
      file: File('${dir.path}/test.db'),
      crypto: crypto,
    );
    addTearDown(database.close);
    signaling = InMemorySignalingService();
    addTearDown(signaling.dispose);
    await signaling.connect(
      userId: 'me',
      url: 'ws://local.invalid',
      accessToken: 'test',
    );
    session = SessionStore(userId: 'me', accessToken: 'test')
      ..scheduledMessagesEnabled = true;
  });

  test(
    'cihaz saati bir gun geriye alindiginda mesaj siralamasi bozulmaz',
    () async {
      // Cihaz saati (DateTime.now()) sunucu saatinden 1 gun geride varsayilir:
      // yani gercek sunucu zamani `serverNow = deviceNow + 1 gun`.
      final deviceNow = DateTime.now();
      final serverNow = deviceNow.add(const Duration(days: 1));
      useServerDate(serverNow);

      await database.conversations.insert(
        const ConversationEntity(
          id: 'alice',
          peerId: 'alice',
          peerName: 'Alice',
          peerPhone: '',
        ),
      );
      // 1. Mesaj cihaz saati normalken (serverNow) kaydedilmisti.
      await database.messages.insert(
        MessageEntity(
          id: 'm1-before-shift',
          conversationId: 'alice',
          senderId: 'alice',
          content: 'onceki mesaj',
          contentType: StorageMessageContentType.text,
          timestamp: serverNow.millisecondsSinceEpoch,
          status: StorageMessageStatus.delivered,
          isOutgoing: false,
        ),
      );

      // 2. Cihaz saati 1 gun geriye alindiktan 1 dakika sonra sunucudan
      //    yeni mesaj geliyor (damgasi serverNow + 1 dk).
      final incoming = IncomingMessageHandler(
        signaling: signaling,
        crypto: crypto,
        database: database,
        session: session,
      )..start();
      addTearDown(incoming.close);

      final newerEnvelope = await crypto.encryptDirect(
        recipientId: 'me',
        plaintext: 'MSGID:m2-after-shift:sonraki gelen mesaj',
      );
      signaling.addIncoming(
        EncryptedSignalMessage(
          senderId: 'alice',
          recipientId: 'me',
          timestamp: serverNow.add(const Duration(minutes: 1)),
          envelope: newerEnvelope,
          deliveryToken: 'M' * 43,
        ),
      );
      await incoming.waitForIdle();

      final ordered = await database.messages.getMessagesImmediate('alice');
      expect(
        ordered.map((m) => m.id).toList(),
        ['m1-before-shift', 'm2-after-shift'],
        reason:
            'Cihaz saati 1 gun gerideyken gelen yeni mesaj onceki mesajin onune gecmemeli',
      );
    },
  );

  test(
    'cihaz saati bir gun ilerideyken gecerli kaybolan mesaj erken silinmez',
    () async {
      // Cihaz saati (DateTime.now()) sunucu saatinden 1 gun ileride:
      // gercek sunucu zamani `serverNow = deviceNow - 1 gun`.
      final deviceNow = DateTime.now();
      final serverNow = deviceNow.subtract(const Duration(days: 1));
      useServerDate(serverNow);
      // Karsi taraf 1 saatlik kaybolan mesaj gonderdi: gercek zamanda 1 saat omru var.
      final trueExpiry = serverNow.add(const Duration(hours: 1));

      final incoming = IncomingMessageHandler(
        signaling: signaling,
        crypto: crypto,
        database: database,
        session: session,
      )..start();
      addTearDown(incoming.close);

      final envelope = await crypto.encryptDirect(
        recipientId: 'me',
        plaintext:
            'MSGID:m-exp-1:EXP:${trueExpiry.millisecondsSinceEpoch}:bir saat omurlu mesaj',
      );
      signaling.addIncoming(
        EncryptedSignalMessage(
          senderId: 'alice',
          recipientId: 'me',
          timestamp: serverNow,
          envelope: envelope,
          deliveryToken: 'E' * 43,
        ),
      );
      await incoming.waitForIdle();

      expect(
        await database.messages.getById('m-exp-1'),
        isNotNull,
        reason:
            'Gercek zamanda 1 saat omru olan kaybolan mesaj, cihaz saati +1 gun ileride diye suresi dolmus sayilmamali',
      );
    },
  );

  test(
    'cihaz saati bir gun ileri alindiginda planli mesaj vaktinden once tetiklenmez',
    () async {
      var deviceClock = DateTime(2026, 11, 20, 10, 0);
      await database.conversations.insert(
        const ConversationEntity(
          id: 'alice',
          peerId: 'alice',
          peerName: 'Alice',
          peerPhone: '',
        ),
      );
      final service = ScheduledMessageService(
        dao: database.scheduledMessages,
        sender: SendMessageUseCase(
          database: database,
          signaling: signaling,
          session: session,
          crypto: crypto,
        ),
        signaling: signaling,
        session: session,
        scheduler: _NoopScheduler(),
        now: DeliveryClock(wallTime: () => deviceClock).read,
      );

      // 10:00'da 12:00 icin (2 saat sonraya) plan olusturulur.
      await service.save(
        const ScheduledMessageDraft(
          content: 'oglen hatirlatma',
          recipients: ['alice'],
          recipientNames: ['Alice'],
          hour: 12,
          minute: 0,
        ),
      );

      // Cihaz saati aniden +1 gun ileri sicrar; gercek saat henuz 10:00 (12:00 degil).
      deviceClock = deviceClock.add(const Duration(days: 1));
      final dispatched = await service.processDue();

      expect(
        dispatched,
        0,
        reason:
            'Cihaz saati +1 gun ileri alindiginda planli mesaj vaktinden once gonderilmemeli',
      );
      expect(
        signaling.sentMessages.whereType<EncryptedSignalMessage>(),
        isEmpty,
      );
    },
  );
}
