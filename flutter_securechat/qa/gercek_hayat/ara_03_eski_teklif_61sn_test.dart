import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/media/native_call_integration.dart';
import 'package:flutter_securechat/src/notifications/message_notification_service.dart';
import 'package:flutter_securechat/src/notifications/missed_call_tracker.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'ARA-03: 61 saniye eski teklif telefonu caldirmaz ve cevapsiz arama kaydi dusurur',
    () async {
      final root = await Directory.systemTemp.createTemp('ara_03_stale_61s_');
      addTearDown(() => root.delete(recursive: true));
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 3)),
      );
      final db = await SecureChatDatabase.open(
        file: File('${root.path}/bob.db'),
        crypto: crypto,
      );
      addTearDown(db.close);

      final signaling = InMemorySignalingService();
      await signaling.connect(
        userId: 'bob',
        url: 'wss://test.invalid',
        accessToken: 't',
      );
      addTearDown(signaling.dispose);

      final native = _FakeNative();
      final presenter = _FakeMissedPresenter();
      final missedTracker = MissedCallTracker(
        conversations: db.conversations,
        callLogs: db.callLogs,
        presenter: presenter,
        onCallback: (_) async {},
      );
      addTearDown(missedTracker.close);

      final manager = CallManager(
        session: SessionStore(userId: 'bob', accessToken: 't'),
        signaling: signaling,
        media: _FakeMedia(),
        iceServers: const StaticIceServerProvider([]),
        callLogs: db.callLogs,
        nativeCalls: native,
        missedCalls: missedTracker,
        peerNameResolver: (id) async => 'name:$id',
      );
      addTearDown(manager.dispose);

      const callId = 'cc-33333333333333333333333333333333';
      final offerRef = incomingDirectCallLogId('alice', callId)!;
      signaling.addIncoming(
        SdpOfferSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now().subtract(const Duration(seconds: 61)),
          sdp: 'v=0\r\ns=stale-offer\r\n',
          callType: 'VOICE',
          callId: callId,
          offerRef: offerRef,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(
        manager.currentSession,
        isNull,
        reason: '61 saniye eski teklif telefonu caldirmamali',
      );
      expect(
        native.reported,
        isEmpty,
        reason: '61 saniye eski teklif native arama ekrani acmamali',
      );

      final logs = await db.callLogs.getAll().first;
      expect(
        logs,
        hasLength(1),
        reason:
            '61 saniye eski teklif sessizce atilmak yerine cevapsiz arama kaydi dusurmeli; '
            'gozlenen callLogs=${logs.length}, presenter=${presenter.shown.length}',
      );
      expect(logs.single.status, 'MISSED');
      expect(logs.single.peerId, 'alice');
    },
  );
}

class _FakeMedia extends Fake implements MediaEngine {
  final states = StreamController<MediaConnectionState>.broadcast();

  @override
  Stream<MediaConnectionState> get connectionStates => states.stream;

  @override
  Future<void> close() async {}

  @override
  Future<void> dispose() => states.close();
}

class _FakeNative extends Fake implements NativeCallIntegration {
  final reported = <CallSession>[];

  @override
  Stream<NativeCallAction> get actions => const Stream.empty();

  @override
  Future<void> reportIncoming(CallSession session) async {
    reported.add(session);
  }
}

class _FakeMissedPresenter implements MissedCallNotificationPresenter {
  final shown = <MissedCallNotification>[];
  final _callbacks = StreamController<MissedCallAction>.broadcast();

  @override
  Stream<MissedCallAction> get missedCallCallbacks => _callbacks.stream;

  @override
  Future<void> showMissedCall(MissedCallNotification notification) async {
    shown.add(notification);
  }
}
