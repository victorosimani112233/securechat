import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/media/native_call_integration.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'ARA-02: HANGUP sonrasinda ayni teklif yeniden teslim edildiginde telefon calmaz',
    () async {
      final root = await Directory.systemTemp.createTemp('ara_02_hangup_');
      addTearDown(() => root.delete(recursive: true));
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 2)),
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
      final manager = CallManager(
        session: SessionStore(userId: 'bob', accessToken: 't'),
        signaling: signaling,
        media: _FakeMedia(),
        iceServers: const StaticIceServerProvider([]),
        callLogs: db.callLogs,
        nativeCalls: native,
        peerNameResolver: (id) async => 'name:$id',
        terminalVisibility: const Duration(milliseconds: 50),
      );
      addTearDown(manager.dispose);

      // 1) Teklif gelip caliyor, ardindan HANGUP geliyor, sonra ayni teklif yeniden teslim ediliyor.
      const callId1 = 'aa-11111111111111111111111111111111';
      final ref1 = incomingDirectCallLogId('alice', callId1)!;
      final offer1 = SdpOfferSignal(
        senderId: 'alice',
        recipientId: 'bob',
        timestamp: DateTime.now(),
        sdp: 'v=0\r\ns=offer1\r\n',
        callType: 'VOICE',
        callId: callId1,
        offerRef: ref1,
      );

      signaling.addIncoming(offer1);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(manager.currentSession?.state, CallState.ringing);
      expect(native.reported.map((s) => s.callId), [ref1]);

      signaling.addIncoming(
        CallControlSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          action: 'HANGUP',
          offerRef: ref1,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(manager.currentSession, isNull);
      expect(native.ended, [ref1]);

      // Ayni teklif yeniden teslim ediliyor.
      signaling.addIncoming(offer1);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(
        manager.currentSession,
        isNull,
        reason: 'HANGUP sonrasi ayni teklif oturum acmamali',
      );
      expect(
        native.reported,
        hasLength(1),
        reason: 'HANGUP sonrasi ayni teklif telefonu yeniden caldirmamali',
      );

      // 2) HANGUP tekliften once gelirse ve teklif hemen ardindan teslim edilirse de calmamali.
      const callId2 = 'bb-22222222222222222222222222222222';
      final ref2 = incomingDirectCallLogId('alice', callId2)!;
      signaling.addIncoming(
        CallControlSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          action: 'HANGUP',
          offerRef: ref2,
        ),
      );
      signaling.addIncoming(
        SdpOfferSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          sdp: 'v=0\r\ns=offer2\r\n',
          callType: 'VOICE',
          callId: callId2,
          offerRef: ref2,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(manager.currentSession, isNull);
      expect(native.reported, hasLength(1));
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
  final ended = <String>[];
  int dismissed = 0;

  @override
  Stream<NativeCallAction> get actions => const Stream.empty();

  @override
  Future<void> reportIncoming(CallSession session) async {
    reported.add(session);
  }

  @override
  Future<void> end(
    String callId, {
    NativeCallEndReason reason = NativeCallEndReason.local,
  }) async {
    ended.add(callId);
  }

  @override
  Future<void> dismissPendingIncoming({String? callId}) async {
    dismissed++;
  }
}
