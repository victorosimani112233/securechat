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
    'ARA-11: ICE adayi tekliften once, HANGUP teklifin hemen ardindan geldiginde sira korunur ve telefon yeniden calmaz',
    () async {
      final root = await Directory.systemTemp.createTemp('ara_11_order_');
      addTearDown(() => root.delete(recursive: true));
      final baseCrypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 11)),
      );
      final aliceDb = await SecureChatDatabase.open(
        file: File('${root.path}/alice.db'),
        crypto: baseCrypto,
      );
      final bobDb = await SecureChatDatabase.open(
        file: File('${root.path}/bob.db'),
        crypto: baseCrypto,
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
        crypto: baseCrypto,
        cryptoState: aliceDb.cryptoState,
      );
      // Teklifin sifre cozumu yavas, ICE hizli, HANGUP ise sifresiz (aninda):
      // kuyruk sirasi korunmazsa HANGUP teklifin onune gecer.
      final delayedCrypto = _DelayedOfferDecryptCrypto(baseCrypto);
      final bobSig = EncryptedCallSignaling(
        inner: bobInner,
        crypto: delayedCrypto,
        cryptoState: bobDb.cryptoState,
      );
      addTearDown(aliceSig.dispose);
      addTearDown(bobSig.dispose);

      final emittedOrder = <String>[];
      final orderSub = bobSig.incoming.listen((signal) {
        emittedOrder.add(
          signal is CallControlSignal
              ? '${signal.type}:${signal.action}'
              : signal.type,
        );
      });
      addTearDown(orderSub.cancel);

      final bobNative = _FakeNative();
      final bobManager = CallManager(
        session: SessionStore(userId: 'bob', accessToken: 't'),
        signaling: bobSig,
        media: _FakeMedia(),
        iceServers: const StaticIceServerProvider([]),
        callLogs: bobDb.callLogs,
        nativeCalls: bobNative,
        peerNameResolver: (id) async => 'name:$id',
        terminalVisibility: const Duration(milliseconds: 40),
      );
      addTearDown(bobManager.dispose);

      const callId = 'aa11-11111111111111111111111111111111';
      final ref = incomingDirectCallLogId('alice', callId)!;
      final now = DateTime.now();

      await aliceSig.send(
        IceCandidateSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: now,
          candidate: 'candidate:1 1 UDP 1 127.0.0.1 9 typ host',
          sdpMid: 'audio',
          sdpMLineIndex: 0,
        ),
      );
      await aliceSig.send(
        SdpOfferSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: now,
          sdp: 'v=0\r\ns=ordered-offer\r\n',
          callType: 'VOICE',
          callId: callId,
          offerRef: ref,
        ),
      );

      final wireIce = aliceInner.sentMessages.whereType<IceCandidateSignal>().single;
      final wireOffer = aliceInner.sentMessages.whereType<SdpOfferSignal>().single;
      final wireHangup = CallControlSignal(
        senderId: 'alice',
        recipientId: 'bob',
        timestamp: now,
        action: 'HANGUP',
        offerRef: ref,
      );

      // Sira: ICE -> Offer (yavas cozulen) -> HANGUP (aninda gecen)
      bobInner.addIncoming(wireIce);
      bobInner.addIncoming(wireOffer);
      bobInner.addIncoming(wireHangup);

      await Future<void>.delayed(const Duration(milliseconds: 220));

      expect(
        emittedOrder,
        ['ice_candidate', 'sdp_offer', 'call_control:HANGUP'],
        reason: 'EncryptedCallSignaling kuyrugu gelen sirayi bozmamali',
      );
      expect(
        bobManager.currentSession,
        isNull,
        reason: 'HANGUP sonrasinda telefon yeniden calmamali veya caliyor kalmamali',
      );
      // Eger teklif kisa sure caldiysa HANGUP onu kapatmis olmali; asla acik kalmamali.
      expect(
        bobNative.reported.length,
        lessThanOrEqualTo(1),
      );
      if (bobNative.reported.isNotEmpty) {
        expect(bobNative.ended, contains(ref));
      }

      // Ayni teklifin gec bir tekrari da telefonu yeniden caldirmamali.
      bobInner.addIncoming(wireOffer);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(bobManager.currentSession, isNull);
    },
  );
}

class _DelayedOfferDecryptCrypto implements CryptoService {
  _DelayedOfferDecryptCrypto(this._inner);
  final CryptoService _inner;

  @override
  Future<String> decryptDirect({
    required String senderId,
    required String envelope,
  }) async {
    final plain = await _inner.decryptDirect(
      senderId: senderId,
      envelope: envelope,
    );
    if (plain.contains('"sdp_offer"')) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    return plain;
  }

  @override
  Future<String> encryptDirect({
    required String recipientId,
    required String plaintext,
  }) => _inner.encryptDirect(recipientId: recipientId, plaintext: plaintext);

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
  Future<void> dismissPendingIncoming({String? callId}) async {}
}
