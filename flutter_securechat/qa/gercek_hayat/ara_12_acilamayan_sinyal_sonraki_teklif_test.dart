import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/encrypted_call_signaling.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/media/native_call_integration.dart';
import 'package:flutter_securechat/src/media/peer_capabilities.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'ARA-12: acilamayan sifreli sinyal ardindan gelen gecerli teklif islenir',
    () async {
      final root = await Directory.systemTemp.createTemp('ara_12_corrupt_');
      addTearDown(() => root.delete(recursive: true));
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 12)),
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

      final aliceInner = InMemorySignalingService();
      final bobInner = InMemorySignalingService();
      await aliceInner.connect(
        userId: 'alice',
        url: 'wss://test.invalid',
        accessToken: 't',
      );
      await bobInner.connect(
        userId: 'bob',
        url: 'wss://test.invalid',
        accessToken: 't',
      );
      addTearDown(aliceInner.dispose);
      addTearDown(bobInner.dispose);

      await PeerCapabilities(
        aliceDb.cryptoState,
      ).recordOne('bob', callSignalEncryptionCapability);

      final failures = <String>[];
      final aliceSig = EncryptedCallSignaling(
        inner: aliceInner,
        crypto: crypto,
        cryptoState: aliceDb.cryptoState,
      );
      final bobSig = EncryptedCallSignaling(
        inner: bobInner,
        crypto: crypto,
        cryptoState: bobDb.cryptoState,
        onFailure: (op, _, _) async => failures.add(op),
      );
      addTearDown(aliceSig.dispose);
      addTearDown(bobSig.dispose);

      final bobNative = _FakeNative();
      final bobManager = CallManager(
        session: SessionStore(userId: 'bob', accessToken: 't'),
        signaling: bobSig,
        media: _FakeMedia(),
        iceServers: const StaticIceServerProvider([]),
        callLogs: bobDb.callLogs,
        nativeCalls: bobNative,
        peerNameResolver: (id) async => 'name:$id',
      );
      addTearDown(bobManager.dispose);

      const validCallId = 'aa12-11111111111111111111111111111111';
      final validRef = incomingDirectCallLogId('alice', validCallId)!;
      final sent = await aliceSig.send(
        SdpOfferSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          sdp: 'v=0\r\ns=valid-offer\r\n',
          callType: 'VOICE',
          callId: validCallId,
          offerRef: validRef,
        ),
      );
      expect(sent, isTrue);
      final validWireOffer =
          aliceInner.sentMessages.whereType<SdpOfferSignal>().single;

      // 1) Once bozuk / acilamayan bir sifreli teklif ve bozuk ICE adayi gelsin.
      bobInner.addIncoming(
        SdpOfferSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          sdp: '',
          callType: 'VOICE',
          e2ee: 'bozuk-acilamayan-zarf-1',
        ),
      );
      bobInner.addIncoming(
        IceCandidateSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          candidate: '',
          sdpMLineIndex: 0,
          e2ee: 'bozuk-acilamayan-zarf-2',
        ),
      );

      // 2) Hemen ardindan gecerli sifreli teklif gelsin.
      bobInner.addIncoming(validWireOffer);

      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(
        failures,
        isNotEmpty,
        reason: 'Bozuk sifreli sinyaller hata olarak raporlanmis olmali',
      );
      expect(
        bobManager.currentSession?.state,
        CallState.ringing,
        reason: 'Acilamayan sinyal kuyrugu durdurmamali, sonraki gecerli teklif islenmeli',
      );
      expect(bobManager.currentSession?.callId, validRef);
      expect(bobNative.reported.map((s) => s.callId), [validRef]);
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
