import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/encrypted_call_signaling.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/media/native_call_integration.dart';
import 'package:flutter_securechat/src/notifications/message_notification_service.dart';
import 'package:flutter_securechat/src/notifications/missed_call_tracker.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'ARA-06: cevrimdisi aliciya yapilan arama zaman asimina ugrayip alici sonradan baglandiginda cevapsiz arama kaydi tam bir kez duser',
    () async {
      final root = await Directory.systemTemp.createTemp('ara_06_offline_');
      addTearDown(() => root.delete(recursive: true));
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 6)),
      );
      final aliceDb = await SecureChatDatabase.open(
        file: File('${root.path}/alice.db'),
        crypto: crypto,
      );
      final bobDb = await SecureChatDatabase.open(
        file: File('${root.path}/bob.db'),
        crypto: crypto,
      );
      addTearDown(aliceDb.close);
      addTearDown(bobDb.close);

      // Arayan (Alice) cevrime acik; alici (Bob) cevrimdisi, gelenler kuyrukta birikiyor.
      final queuedForBob = <SignalMessage>[];
      final aliceInner = _OfflineQueueSignaling(
        owner: 'alice',
        queuedForPeer: queuedForBob,
      );
      await aliceInner.connect(
        userId: 'alice',
        url: 'wss://test.invalid',
        accessToken: 't',
      );
      addTearDown(aliceInner.dispose);

      final aliceSig = EncryptedCallSignaling(
        inner: aliceInner,
        crypto: crypto,
        cryptoState: aliceDb.cryptoState,
      );
      addTearDown(aliceSig.dispose);

      final aliceManager = CallManager(
        session: SessionStore(userId: 'alice', accessToken: 't'),
        signaling: aliceSig,
        media: _FakeMedia(),
        iceServers: const StaticIceServerProvider([]),
        callLogs: aliceDb.callLogs,
        nativeCalls: _FakeNative(),
        ringTimeout: const Duration(milliseconds: 80),
        terminalVisibility: const Duration(minutes: 1),
      );
      addTearDown(aliceManager.dispose);

      expect(
        await aliceManager.initiateCall(
          peerId: 'bob',
          peerName: 'Bob',
          callType: CallType.voice,
        ),
        isTrue,
      );

      // Arayanin calma zaman asimi dolsun (HANGUP + sifreli MissedCallSignal kuyruga yazilir).
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(aliceManager.currentSession?.state, CallState.noAnswer);
      expect(
        queuedForBob.whereType<EncryptedSignalMessage>(),
        hasLength(1),
        reason: 'Zaman asiminda sifreli cevapsiz arama bildirimi kuyruga yazilmali',
      );

      // Simdi Bob baglaniyor; hem IncomingMessageHandler hem CallManager kuyrugu bosaltir.
      final bobInner = InMemorySignalingService();
      await bobInner.connect(
        userId: 'bob',
        url: 'wss://test.invalid',
        accessToken: 't',
      );
      addTearDown(bobInner.dispose);

      final bobSig = EncryptedCallSignaling(
        inner: bobInner,
        crypto: crypto,
        cryptoState: bobDb.cryptoState,
      );
      addTearDown(bobSig.dispose);

      final recoveredNotices = <CallLogEntity>[];
      final incomingHandler = IncomingMessageHandler(
        signaling: bobInner,
        crypto: crypto,
        database: bobDb,
        session: SessionStore(userId: 'bob', accessToken: 't'),
        onMissedCall: (entry) async => recoveredNotices.add(entry),
      )..start();
      addTearDown(incomingHandler.close);

      final bobNative = _FakeNative();
      final missedPresenter = _FakeMissedPresenter();
      final missedTracker = MissedCallTracker(
        conversations: bobDb.conversations,
        callLogs: bobDb.callLogs,
        presenter: missedPresenter,
        onCallback: (_) async {},
      );
      addTearDown(missedTracker.close);

      final bobManager = CallManager(
        session: SessionStore(userId: 'bob', accessToken: 't'),
        signaling: bobSig,
        media: _FakeMedia(),
        iceServers: const StaticIceServerProvider([]),
        callLogs: bobDb.callLogs,
        nativeCalls: bobNative,
        missedCalls: missedTracker,
        peerNameResolver: (id) async => 'name:$id',
      );
      addTearDown(bobManager.dispose);

      // Sunucu HANGUP geldiginde bekleyen sdp_offer'i temizler; kuyrukta HANGUP + sifreli
      // MissedCallSignal (ve olasi bir tekrar teslim) aliciya ulasir.
      final hangup = queuedForBob.whereType<CallControlSignal>().single;
      final missedEnvelope = queuedForBob.whereType<EncryptedSignalMessage>().single;

      bobInner.addIncoming(hangup);
      bobInner.addIncoming(missedEnvelope);
      // Ayni zarfin yeniden teslimi de cift kayit uretmemeli.
      bobInner.addIncoming(missedEnvelope);

      await incomingHandler.waitForIdle();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final logs = await bobDb.callLogs.getAll().first;
      expect(
        logs,
        hasLength(1),
        reason: 'Cevapsiz arama kaydi tam bir kez dusmeli',
      );
      expect(logs.single.status, 'MISSED');
      expect(logs.single.direction, 'INCOMING');
      expect(logs.single.peerId, 'alice');
      expect(recoveredNotices, hasLength(1));
      expect(bobNative.reported, isEmpty);
      expect(missedPresenter.shown, isEmpty);
    },
  );
}

class _OfflineQueueSignaling extends InMemorySignalingService {
  _OfflineQueueSignaling({required this.owner, required this.queuedForPeer});
  final String owner;
  final List<SignalMessage> queuedForPeer;

  @override
  Future<bool> send(SignalMessage message) async {
    final sent = await super.send(message);
    if (sent) {
      queuedForPeer.add(message);
      if (message is CallControlSignal && message.messageId != null) {
        addIncoming(
          CallControlAckSignal(
            recipientId: owner,
            timestamp: DateTime.now(),
            messageId: message.messageId!,
            action: message.action,
          ),
        );
      }
    }
    return sent;
  }
}

class _FakeMedia extends Fake implements MediaEngine {
  final states = StreamController<MediaConnectionState>.broadcast();

  @override
  Stream<MediaConnectionState> get connectionStates => states.stream;

  @override
  Future<String> createOffer({
    required bool video,
    required List<IceServerConfig> iceServers,
    required LocalIceCandidateHandler onIceCandidate,
  }) async => 'v=0\r\ns=offer\r\n';

  @override
  Future<void> close() async {}

  @override
  Future<void> dispose() => states.close();
}

class _FakeNative extends Fake implements NativeCallIntegration {
  final reported = <CallSession>[];
  final ended = <String>[];

  @override
  Stream<NativeCallAction> get actions => const Stream.empty();

  @override
  Future<void> reportIncoming(CallSession session) async {
    reported.add(session);
  }

  @override
  Future<void> reportOutgoing(CallSession session) async {}

  @override
  Future<void> end(
    String callId, {
    NativeCallEndReason reason = NativeCallEndReason.local,
  }) async {
    ended.add(callId);
  }

  @override
  Future<void> dismissPendingIncoming({String? callId}) async {}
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
