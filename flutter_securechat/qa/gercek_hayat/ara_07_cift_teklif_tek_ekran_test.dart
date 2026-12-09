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
    'ARA-07: ayni teklif hem soketten hem kuyruktan geldiginde tek arama ekrani acilir',
    () async {
      final root = await Directory.systemTemp.createTemp('ara_07_dup_offer_');
      addTearDown(() => root.delete(recursive: true));
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 7)),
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
      final secondaryEvents = <CallSession?>[];
      final sessionEvents = <CallSession?>[];

      // Isim cozumlemesine kucuk gecikme vererek soket+kuyruk yarisini simule et.
      final manager = CallManager(
        session: SessionStore(userId: 'bob', accessToken: 't'),
        signaling: signaling,
        media: _FakeMedia(),
        iceServers: const StaticIceServerProvider([]),
        callLogs: db.callLogs,
        nativeCalls: native,
        peerNameResolver: (id) async {
          await Future<void>.delayed(const Duration(milliseconds: 15));
          return 'name:$id';
        },
      );
      final sub1 = manager.sessions.listen(sessionEvents.add);
      final sub2 = manager.secondarySessions.listen(secondaryEvents.add);
      addTearDown(() async {
        await sub1.cancel();
        await sub2.cancel();
        await manager.dispose();
      });

      const callId = 'aa07-11111111111111111111111111111111';
      final ref = incomingDirectCallLogId('alice', callId)!;
      final offer = SdpOfferSignal(
        senderId: 'alice',
        recipientId: 'bob',
        timestamp: DateTime.now(),
        sdp: 'v=0\r\ns=dup-offer\r\n',
        callType: 'VOICE',
        callId: callId,
        offerRef: ref,
      );

      // 1) Soket ve kuyruktan art arda (isim cozumlemesi surerken) iki kopya.
      signaling.addIncoming(offer);
      signaling.addIncoming(offer);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      // 2) Calarken ucuncu bir kopya daha (kuyruk yeniden bosaltimi).
      signaling.addIncoming(offer);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(manager.currentSession?.callId, ref);
      expect(manager.currentSession?.state, CallState.ringing);
      expect(
        native.reported,
        hasLength(1),
        reason: 'Ayni teklif icin yalnizca tek arama ekrani/native bildirim acilmali',
      );
      expect(manager.secondarySession, isNull);
      expect(secondaryEvents.whereType<CallSession>(), isEmpty);
      expect(
        sessionEvents.whereType<CallSession>().map((s) => s.callId).toSet(),
        {ref},
      );
      expect(
        signaling.sentMessages
            .whereType<CallControlSignal>()
            .where((c) => c.action == 'BUSY'),
        isEmpty,
        reason: 'Ayni teklifin kopyasi BUSY uretmemeli',
      );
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
