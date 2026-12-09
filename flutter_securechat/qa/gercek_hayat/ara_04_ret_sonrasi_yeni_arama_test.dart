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
    'ARA-04: ret sonrasinda 5 saniye sonra ayni kisiden gelen farkli arama calar',
    () async {
      final root = await Directory.systemTemp.createTemp('ara_04_reject_');
      addTearDown(() => root.delete(recursive: true));
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 4)),
      );
      final db = await SecureChatDatabase.open(
        file: File('${root.path}/bob.db'),
        crypto: crypto,
      );
      addTearDown(db.close);

      final signaling = _AutoAckSignaling();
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
      );
      addTearDown(manager.dispose);

      // 1) Ilk arama gelir ve reddedilir.
      const callId1 = 'aa04-11111111111111111111111111111111';
      final ref1 = incomingDirectCallLogId('alice', callId1)!;
      signaling.addIncoming(
        SdpOfferSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          sdp: 'v=0\r\ns=offer-1\r\n',
          callType: 'VOICE',
          callId: callId1,
          offerRef: ref1,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(manager.currentSession?.state, CallState.ringing);
      expect(native.reported.map((s) => s.callId), [ref1]);

      await manager.rejectCall();
      expect(native.endReasons, [NativeCallEndReason.rejected]);
      expect(
        signaling.sentMessages
            .whereType<CallControlSignal>()
            .where((c) => c.action == 'REJECT' && c.offerRef == ref1),
        hasLength(1),
      );

      // 2) 5 saniye sonra ayni kisiden farkli bir arama gelir.
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(manager.currentSession, isNull);

      const callId2 = 'bb04-22222222222222222222222222222222';
      final ref2 = incomingDirectCallLogId('alice', callId2)!;
      signaling.addIncoming(
        SdpOfferSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          sdp: 'v=0\r\ns=offer-2\r\n',
          callType: 'VOICE',
          callId: callId2,
          offerRef: ref2,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        manager.currentSession?.state,
        CallState.ringing,
        reason: 'Ret sonrasinda 5sn sonra gelen farkli arama calmali',
      );
      expect(manager.currentSession?.callId, ref2);
      expect(native.reported.map((s) => s.callId), [ref1, ref2]);
      expect(
        signaling.sentMessages
            .whereType<CallControlSignal>()
            .where((c) => c.action == 'RINGING' && c.offerRef == ref2),
        hasLength(1),
      );
    },
  );
}

class _AutoAckSignaling extends InMemorySignalingService {
  @override
  Future<bool> send(SignalMessage message) async {
    final sent = await super.send(message);
    if (message is CallControlSignal && message.messageId != null) {
      addIncoming(
        CallControlAckSignal(
          recipientId: 'bob',
          timestamp: DateTime.now(),
          messageId: message.messageId!,
          action: message.action,
        ),
      );
    }
    return sent;
  }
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
  final endReasons = <NativeCallEndReason>[];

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
    endReasons.add(reason);
  }
}
