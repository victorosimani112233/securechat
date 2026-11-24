import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/background/background_scheduler.dart';
import 'package:flutter_securechat/src/background/background_tasks.dart';
import 'package:flutter_securechat/src/background/scheduled_message_service.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/domain/send_message_use_case.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/private_chat_control_support.dart';

import 'support/storage_at_rest.dart';

void main() {
  test('background runtime owns an initialized notification coordinator', () {
    final source = File(
      'lib/src/background/background_tasks.dart',
    ).readAsStringSync();
    final start = source.indexOf('await notifications.start()');
    final background = source.indexOf('notifications.setAppForeground(false)');
    final registration = source.indexOf(
      "resources.register('background-notifications', notifications.close)",
    );

    expect(
      source,
      contains('final MessageNotificationCoordinator notifications;'),
    );
    expect(source, contains('required this.notifications'));
    expect(source, contains('PluginLocalNotificationPresenter('));
    expect(
      source,
      contains(
        'showNotificationContent: () => session.showNotificationContent',
      ),
    );
    expect(source, contains('presenter: notificationPresenter'));
    expect(source, contains('callCapable: false'));
    expect(source, contains("'BG-INCOMING'"));
    expect(source, contains("'BG-NOTIF'"));
    expect(source, contains('onAsyncFailure:'));
    expect(start, greaterThanOrEqualTo(0));
    expect(background, greaterThan(start));
    expect(registration, greaterThan(background));
  });

  test('push handler logs failures including runtime bootstrap', () {
    final source = File('lib/src/push/push_service.dart').readAsStringSync();
    final handler = source.indexOf(
      'Future<void> firebasePushBackgroundHandler',
    );
    final tryBlock = source.indexOf('try {', handler);
    // QA 2026-10-14: runtime surecteki tek arka plan calistiricisi olarak
    // acilir; acilis hatasi da ayni try icinde loglanir.
    final guarded = source.indexOf('BackgroundRunGuard.run(', tryBlock);
    final runtimeOpen = source.indexOf(
      'await SecureChatBackgroundRuntime.open(',
      guarded,
    );
    final failureLog = source.indexOf("debugPrint('BG-RUNTIME FAIL:");

    expect(handler, greaterThanOrEqualTo(0));
    expect(guarded, greaterThan(tryBlock));
    expect(runtimeOpen, greaterThan(guarded));
    expect(failureLog, greaterThan(runtimeOpen));
    expect(source, contains("label: 'BG-RUNTIME STACK'"));
  });

  test(
    'push drain waits for silence after the latest accepted message',
    () async {
      final activity = StreamController<Object?>.broadcast();
      var completed = false;
      final wait = waitForBackgroundDrainIdle(
        activity.stream,
        idleFor: const Duration(milliseconds: 80),
        maxWait: const Duration(milliseconds: 500),
      ).then((_) => completed = true);

      await Future<void>.delayed(const Duration(milliseconds: 55));
      activity.add(Object());
      await Future<void>.delayed(const Duration(milliseconds: 55));
      expect(completed, isFalse);

      await wait;
      await activity.close();
      expect(completed, isTrue);
    },
  );

  test('custom schedule chooses the next selected weekday', () {
    final next = ScheduledMessageService.calculateNextTrigger(
      hour: 9,
      minute: 30,
      repeat: ScheduledRepeat.custom,
      days: {1, 5},
      now: DateTime(2026, 8, 13, 10), // Thursday.
    );
    expect(next, DateTime(2026, 8, 14, 9, 30));
  });

  test('one-off scheduled message sends encrypted and removes plan', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    final now = DateTime(2026, 8, 13, 10);
    final scheduler = _FakeScheduler();
    final service = fixture.scheduled(scheduler, now);
    final plan = await service.save(
      const ScheduledMessageDraft(
        content: 'later secret',
        recipients: ['alice'],
        recipientNames: ['Alice'],
        hour: 11,
        minute: 0,
      ),
    );

    expect(scheduler.scheduled.single.id, plan.id);
    expect(await service.processPlan(plan.id), isTrue);
    expect(await fixture.database.scheduledMessages.getById(plan.id), isNull);
    expect(
      fixture.signaling.sentMessages.whereType<EncryptedSignalMessage>(),
      hasLength(1),
    );
    expect(await storageAtRest(fixture.file), isNot(contains('later secret')));
  });

  test('daily scheduled message advances and is re-registered', () async {
    final fixture = await _Fixture.open();
    addTearDown(fixture.close);
    final now = DateTime(2026, 8, 13, 10);
    final scheduler = _FakeScheduler();
    final service = fixture.scheduled(scheduler, now);
    final plan = await service.save(
      const ScheduledMessageDraft(
        content: 'daily secret',
        recipients: ['alice'],
        recipientNames: ['Alice'],
        hour: 9,
        minute: 0,
        repeat: ScheduledRepeat.daily,
      ),
    );
    scheduler.scheduled.clear();

    await service.processPlan(plan.id);

    final updated = await fixture.database.scheduledMessages.getById(plan.id);
    expect(
      updated?.nextTriggerTime,
      DateTime(2026, 8, 14, 9).millisecondsSinceEpoch,
    );
    expect(scheduler.scheduled.single.id, plan.id);
  });

  test('timer update persists offline then flushes after reconnect', () async {
    final fixture = await _Fixture.open(connected: false);
    addTearDown(fixture.close);
    final service = PendingTimerUpdateService(
      dao: fixture.database.pendingTimerUpdates,
      signaling: fixture.signaling,
      session: fixture.session,
      crypto: fixture.crypto,
    );
    await service.sendOrQueue(
      targetUserId: 'alice',
      conversationId: 'alice',
      durationMs: 60000,
    );
    expect(await fixture.database.pendingTimerUpdates.getAll(), hasLength(1));

    await fixture.connect();
    expect(await service.flush(), 1);
    expect(await fixture.database.pendingTimerUpdates.getAll(), isEmpty);
    final wire = fixture.signaling.sentMessages.single;
    expect(wire, isA<EncryptedSignalMessage>());
    expect(
      await decryptTestPrivateChatControl(
        crypto: fixture.crypto,
        wire: wire as EncryptedSignalMessage,
      ),
      isA<DisappearingTimerSignal>(),
    );
  });

  // Bu test eskiden `fixture.crypto`'yu (bir `LocalAeadCryptoService`)
  // veriyordu. O sinif grup kriptosu uygulamadigi icin test, rotasyonun
  // HAM RASTGELE anahtar ureten yedek dalini kosuyor ve uretilen 32 baytin
  // libsignal deposuna yazildigini dogruluyordu. Yani bozuk yolu dogru
  // davranis olarak kayitlamis; vodozemac devreye girdiginde rotasyonun
  // sessizce bozuldugunu bu yuzden hicbir test yakalamadi.
  //
  // Artik olculen sey gercek degismez: rotasyon kripto servisinin urettigi
  // DAGITIM ZARFINI dagitir ve bunu yapmadan once yerel anahtari sifirlar.
  test(
    'sender key rotation resets then distributes the real envelope',
    () async {
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      await fixture.database.conversations.insert(
        const ConversationEntity(
          id: 'group-1',
          peerId: 'group-1',
          peerName: 'Group',
          peerPhone: '',
          isGroup: true,
          groupMembers: 'me,alice,bob',
        ),
      );
      final crypto = _RecordingGroupCrypto(fixture.crypto);
      final service = SenderKeyRotationService(
        database: fixture.database,
        crypto: crypto,
        signaling: fixture.signaling,
        session: fixture.session,
      );

      expect(await service.rotate('group-1'), isTrue);

      // Sifirlama dagitimdan ONCE olmali: tersi, eski anahtarin dagitilip
      // ardindan yerelde degismesi demek olurdu.
      expect(crypto.resetCalls, ['group-1/me']);
      expect(crypto.distributionCalls, ['group-1/me']);
      final deliveries = fixture.signaling.sentMessages
          .whereType<EncryptedSignalMessage>()
          .toList();
      expect(deliveries.map((message) => message.recipientId).toSet(), {
        'alice',
        'bob',
      });
      // Her aliciya kripto servisinin urettigi zarfin KENDISI gitmeli.
      //
      // `LocalAeadCryptoService` anahtari karsi tarafin kimliginden turetiyor
      // (`direct:<peerId>`), bu yuzden cozme de aliciyla ayni kimlikle
      // yapiliyor.
      for (final delivery in deliveries) {
        expect(
          await fixture.crypto.decryptDirect(
            senderId: delivery.recipientId,
            envelope: delivery.envelope,
          ),
          _RecordingGroupCrypto.distribution,
        );
      }
    },
  );

  test(
    'rotation fails loudly when the crypto service has no group support',
    () async {
      // Sessizce ise yaramaz bir anahtar uretmek, bu yolun butun hatasiydi.
      final fixture = await _Fixture.open();
      addTearDown(fixture.close);
      await fixture.database.conversations.insert(
        const ConversationEntity(
          id: 'group-1',
          peerId: 'group-1',
          peerName: 'Group',
          peerPhone: '',
          isGroup: true,
          groupMembers: 'me,alice,bob',
        ),
      );
      final service = SenderKeyRotationService(
        database: fixture.database,
        crypto: fixture.crypto,
        signaling: fixture.signaling,
        session: fixture.session,
      );

      await expectLater(service.rotate('group-1'), throwsStateError);
      expect(fixture.signaling.sentMessages, isEmpty);
    },
  );
}

/// Grup kriptosu yetenegini kaydeden sahte servis.
///
/// Dogrudan sifrelemeyi gercek `LocalAeadCryptoService`'e devreder; test
/// zarfin icerigini cozup dogrulayabilsin diye.
class _RecordingGroupCrypto implements GroupCryptoService {
  _RecordingGroupCrypto(this._inner);

  static const distribution = 'SKDM:v2:group-1:dGVzdC1zZXNzaW9uLWtleQ==';

  final CryptoService _inner;
  final List<String> resetCalls = [];
  final List<String> distributionCalls = [];

  @override
  Future<void> resetLocalSenderKey(String groupId, String senderId) async =>
      resetCalls.add('$groupId/$senderId');

  @override
  Future<String> createSenderKeyDistribution({
    required String groupId,
    required String senderId,
  }) async {
    distributionCalls.add('$groupId/$senderId');
    return distribution;
  }

  @override
  Future<void> processSenderKeyDistribution({
    required String senderId,
    required String plaintext,
  }) async {}

  @override
  Future<String> encryptGroupWire({
    required String senderId,
    required String groupId,
    required String plaintext,
  }) async => plaintext;

  @override
  Future<String> encryptDirect({
    required String recipientId,
    required String plaintext,
  }) => _inner.encryptDirect(recipientId: recipientId, plaintext: plaintext);

  @override
  Future<String> decryptDirect({
    required String senderId,
    required String envelope,
  }) => _inner.decryptDirect(senderId: senderId, envelope: envelope);

  @override
  Future<String> encryptGroup({
    required String senderId,
    required String groupId,
    required String plaintext,
  }) => _inner.encryptGroup(
    senderId: senderId,
    groupId: groupId,
    plaintext: plaintext,
  );

  @override
  Future<String> decryptGroup({
    required String senderId,
    required String groupId,
    required String envelope,
  }) => _inner.decryptGroup(
    senderId: senderId,
    groupId: groupId,
    envelope: envelope,
  );
}

class _Fixture {
  _Fixture({
    required this.directory,
    required this.file,
    required this.database,
    required this.crypto,
    required this.signaling,
    required this.session,
  });

  final Directory directory;
  final File file;
  final SecureChatDatabase database;
  final LocalAeadCryptoService crypto;
  final InMemorySignalingService signaling;
  final SessionStore session;

  static Future<_Fixture> open({bool connected = true}) async {
    final directory = await Directory.systemTemp.createTemp('background_test_');
    final file = File('${directory.path}/storage.securejson');
    final crypto = LocalAeadCryptoService(
      SecretKey(List.generate(32, (index) => index + 1)),
    );
    final database = await SecureChatDatabase.open(file: file, crypto: crypto);
    await database.conversations.insert(
      const ConversationEntity(
        id: 'alice',
        peerId: 'alice',
        peerName: 'Alice',
        peerPhone: '',
      ),
    );
    final signaling = InMemorySignalingService();
    final session = SessionStore(userId: 'me', accessToken: 'token');
    final fixture = _Fixture(
      directory: directory,
      file: file,
      database: database,
      crypto: crypto,
      signaling: signaling,
      session: session,
    );
    if (connected) await fixture.connect();
    return fixture;
  }

  Future<void> connect() =>
      signaling.connect(userId: 'me', url: 'ws://local', accessToken: 'token');

  ScheduledMessageService scheduled(
    BackgroundScheduler scheduler,
    DateTime now,
  ) => ScheduledMessageService(
    dao: database.scheduledMessages,
    sender: SendMessageUseCase(
      database: database,
      signaling: signaling,
      session: session,
      crypto: crypto,
      maxRetryCount: 0,
      retryDelay: Duration.zero,
    ),
    signaling: signaling,
    session: session,
    scheduler: scheduler,
    now: () => now,
    random: Random(1),
  );

  Future<void> close() async {
    await database.close();
    await signaling.disconnect();
    await directory.delete(recursive: true);
  }
}

class _FakeScheduler implements BackgroundScheduler {
  final scheduled = <ScheduledMessageEntity>[];
  final cancelled = <String>[];

  @override
  Future<void> cancelScheduledMessage(String id) async => cancelled.add(id);

  @override
  Future<void> initialize() async {}

  @override
  Future<void> registerRecurringTasks() async {}

  @override
  Future<void> scheduleMessage(ScheduledMessageEntity message) async =>
      scheduled.add(message);
}
