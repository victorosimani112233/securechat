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
    'ARA-01: iki arama yoneticisi ayni anda teklif gonderdiginde tek arama kurulur ya da iki taraf tutarli mesgul gorur',
    () async {
      final root = await Directory.systemTemp.createTemp('ara_01_glare_');
      addTearDown(() => root.delete(recursive: true));
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 1)),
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

      final hub = _GlareSignalingHub();
      final aliceSig = hub.endpoint('alice');
      final bobSig = hub.endpoint('bob');
      await aliceSig.connect(
        userId: 'alice',
        url: 'wss://test.invalid',
        accessToken: 't',
      );
      await bobSig.connect(
        userId: 'bob',
        url: 'wss://test.invalid',
        accessToken: 't',
      );
      addTearDown(aliceSig.dispose);
      addTearDown(bobSig.dispose);

      final aliceMedia = _FakeMedia();
      final bobMedia = _FakeMedia();
      final aliceNative = _FakeNative();
      final bobNative = _FakeNative();

      final alice = CallManager(
        session: SessionStore(userId: 'alice', accessToken: 't'),
        signaling: aliceSig,
        media: aliceMedia,
        iceServers: const StaticIceServerProvider([]),
        callLogs: aliceDb.callLogs,
        nativeCalls: aliceNative,
        peerNameResolver: (id) async => 'name:$id',
        terminalVisibility: const Duration(minutes: 1),
        ringTimeout: const Duration(minutes: 1),
      );
      final bob = CallManager(
        session: SessionStore(userId: 'bob', accessToken: 't'),
        signaling: bobSig,
        media: bobMedia,
        iceServers: const StaticIceServerProvider([]),
        callLogs: bobDb.callLogs,
        nativeCalls: bobNative,
        peerNameResolver: (id) async => 'name:$id',
        terminalVisibility: const Duration(minutes: 1),
        ringTimeout: const Duration(minutes: 1),
      );
      addTearDown(alice.dispose);
      addTearDown(bob.dispose);

      // Her iki tarafin teklifini once kuyrukta tut, sonra es zamanli karsi tarafa teslim et.
      hub.paused = true;
      final results = await Future.wait([
        alice.initiateCall(
          peerId: 'bob',
          peerName: 'Bob',
          callType: CallType.voice,
        ),
        bob.initiateCall(
          peerId: 'alice',
          peerName: 'Alice',
          callType: CallType.voice,
        ),
      ]);
      expect(results, [true, true]);
      expect(
        hub.pending.whereType<SdpOfferSignal>(),
        hasLength(2),
        reason: 'iki taraf da ayni anda sdp_offer gondermis olmali',
      );

      hub.flushAndResume();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final a = alice.currentSession;
      final b = bob.currentSession;

      final bothBusy = a?.state == CallState.busy && b?.state == CallState.busy;
      final singleCallEstablished =
          a != null &&
          b != null &&
          ((a.direction == CallDirection.outgoing &&
                  b.direction == CallDirection.incoming) ||
              (a.direction == CallDirection.incoming &&
                  b.direction == CallDirection.outgoing)) &&
          !a.isTerminal &&
          !b.isTerminal;

      expect(
        singleCallEstablished || bothBusy,
        isTrue,
        reason:
            'Es zamanli teklif (glare) durumunda ya tek arama kurulmali ya da iki taraf '
            'tutarli BUSY gormeli; gozlenen: '
            'alice=(${a?.direction}, ${a?.state}), bob=(${b?.direction}, ${b?.state}), '
            'controls=${hub.allSent.whereType<CallControlSignal>().map((c) => '${c.senderId}->${c.recipientId}:${c.action}').toList()}',
      );
    },
  );
}

class _GlareSignalingHub {
  bool paused = false;
  final pending = <SignalMessage>[];
  final allSent = <SignalMessage>[];
  final _endpoints = <String, _HubEndpoint>{};

  _HubEndpoint endpoint(String userId) {
    final ep = _HubEndpoint(this, userId);
    _endpoints[userId] = ep;
    return ep;
  }

  void route(SignalMessage message) {
    allSent.add(message);
    if (message is CallControlSignal && message.messageId != null) {
      _endpoints[message.senderId]?.addIncoming(
        CallControlAckSignal(
          recipientId: message.senderId,
          timestamp: DateTime.now(),
          messageId: message.messageId!,
          action: message.action,
        ),
      );
    }
    if (paused) {
      pending.add(message);
      return;
    }
    _endpoints[message.recipientId]?.addIncoming(message);
  }

  void flushAndResume() {
    paused = false;
    final batch = List<SignalMessage>.from(pending);
    pending.clear();
    for (final msg in batch) {
      _endpoints[msg.recipientId]?.addIncoming(msg);
    }
  }
}

class _HubEndpoint extends InMemorySignalingService {
  _HubEndpoint(this._hub, this._owner);
  final _GlareSignalingHub _hub;
  final String _owner;

  @override
  Future<bool> send(SignalMessage message) async {
    final sent = await super.send(message);
    if (sent && message.senderId == _owner) {
      _hub.route(message);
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
  Future<String> acceptOffer({
    required String offerSdp,
    required bool video,
    required List<IceServerConfig> iceServers,
    required LocalIceCandidateHandler onIceCandidate,
  }) async => 'v=0\r\ns=answer\r\n';

  @override
  Future<void> applyAnswer(String answerSdp) async {}

  @override
  Future<void> addIceCandidate({
    required String candidate,
    required String? sdpMid,
    required int sdpMLineIndex,
  }) async {}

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
}
