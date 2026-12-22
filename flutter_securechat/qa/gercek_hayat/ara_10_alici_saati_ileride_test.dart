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

import '../../test/support/server_time.dart';

void main() {
  test(
    'ARA-10: alicinin saati sunucudan 90 saniye ilerideyken sifreli birebir arama teklifi calar',
    () async {
      final root = await Directory.systemTemp.createTemp('ara_10_clock_e2ee_');
      addTearDown(() => root.delete(recursive: true));
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 10)),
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
      final aliceSig = EncryptedCallSignaling(
        inner: aliceInner,
        crypto: crypto,
        cryptoState: aliceDb.cryptoState,
      );
      final bobSig = EncryptedCallSignaling(
        inner: bobInner,
        crypto: crypto,
        cryptoState: bobDb.cryptoState,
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

      // Sunucu zaman damgasi alicinin saatinden 90 saniye geride
      // (esdeger: alicinin cihaz saati sunucudan 90 saniye ileride).
      final serverTimestamp = DateTime.now().subtract(
        const Duration(seconds: 90),
      );
      // Model the authenticated Date header separately from the peer's timestamp.
      useServerDate(serverTimestamp);
      const callId = 'aa10-11111111111111111111111111111111';
      final offerRef = incomingDirectCallLogId('alice', callId)!;

      final sent = await aliceSig.send(
        SdpOfferSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: serverTimestamp,
          sdp: 'v=0\r\na=fingerprint:sha-256 AA:BB\r\n',
          callType: 'VOICE',
          callId: callId,
          offerRef: offerRef,
        ),
      );
      expect(sent, isTrue);

      final wireOffer = aliceInner.sentMessages.whereType<SdpOfferSignal>().single;
      expect(wireOffer.e2ee, isNotNull);

      // Sunucu bu cerceveyi aliciya kendi saat damgasiyla (90sn geride) iletir.
      bobInner.addIncoming(wireOffer);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(
        bobManager.currentSession?.state,
        CallState.ringing,
        reason:
            'Alici saati sunucudan 90sn ilerideyken (sunucu damgasi 90sn geride) '
            'telefon calmali; gozlenen session=${bobManager.currentSession}, '
            'nativeReported=${bobNative.reported.length}, '
            'callLogs=${(await bobDb.callLogs.getAll().first).length}',
      );
      expect(bobNative.reported, hasLength(1));
    },
  );

  test(
    'ARA-10: alicinin saati sunucudan 90 saniye ilerideyken duz (offerRef\'li) teklif de CallManager tarafindan caldirilir',
    () async {
      final root = await Directory.systemTemp.createTemp('ara_10_clock_plain_');
      addTearDown(() => root.delete(recursive: true));
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 11)),
      );
      final bobDb = await SecureChatDatabase.open(
        file: File('${root.path}/bob.db'),
        crypto: crypto,
      );
      addTearDown(bobDb.close);

      final bobSig = InMemorySignalingService();
      await bobSig.connect(
        userId: 'bob',
        url: 'wss://test.invalid',
        accessToken: 't',
      );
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

      useServerDate(DateTime.now().subtract(const Duration(seconds: 90)));
      const callId = 'bb10-22222222222222222222222222222222';
      final offerRef = incomingDirectCallLogId('alice', callId)!;
      bobSig.addIncoming(
        SdpOfferSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now().subtract(const Duration(seconds: 90)),
          sdp: 'v=0\r\ns=plain-offer\r\n',
          callType: 'VOICE',
          callId: callId,
          offerRef: offerRef,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(
        bobManager.currentSession?.state,
        CallState.ringing,
        reason:
            'Alici saati sunucudan 90sn ilerideyken CallManager teklifi dusurmemeli; '
            'gozlenen session=${bobManager.currentSession}, '
            'nativeReported=${bobNative.reported.length}',
      );
      expect(bobNative.reported, hasLength(1));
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
