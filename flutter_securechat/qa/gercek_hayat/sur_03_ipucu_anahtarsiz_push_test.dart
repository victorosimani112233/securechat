import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/media/native_call_integration.dart';
import 'package:flutter_securechat/src/push/push_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

/// SUR-03 (istemci ucu): Alıcının sunucuda push ipucu anahtarı yok.
/// Sunucu push'u `k` alanı olmadan (`{"type": "securechat_wake_v2"}`) gönderir
/// (bkz. FcmPushSenderTest). Alıcı ipucusuz uyandırmayı aldığında soketi
/// bağlayıp kuyruktaki teklifi ömrü (<60s) içinde boşaltır ve telefon çalar.
void main() {
  test(
    'SUR-03: hintless securechat_wake_v2 push wakes signaling and rings on queued offer within TTL',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        await utf8.decoder.bind(request).join();
        request.response.statusCode = HttpStatus.ok;
        await request.response.close();
      });

      final transport = _FakePushTransport('synthetic-token');
      final session = SessionStore(
        userId: 'bob',
        accessToken: 'synthetic-access',
      );
      final queuedOffer = SdpOfferSignal(
        senderId: 'alice',
        recipientId: 'bob',
        timestamp: DateTime.now().subtract(const Duration(seconds: 15)),
        sdp: 'v=0\r\na=fingerprint:sha-256 AA:BB\r\n',
        callType: 'VOICE',
        callId: 'call-sur-03',
      );
      final signaling = _QueuedDrainSignaling(queuedOffer)..setConnected(false);
      addTearDown(signaling.dispose);

      final nativeCalls = _RecordingNativeCalls();
      addTearDown(nativeCalls.close);
      final media = _FakeMediaEngine();
      addTearDown(media.dispose);
      final calls = CallManager(
        session: session,
        signaling: signaling,
        media: media,
        iceServers: _FakeIceServers(),
        callLogs: _MemoryCallLogDao(),
        nativeCalls: nativeCalls,
      );
      addTearDown(calls.dispose);

      final push = PushCoordinator(
        transport: transport,
        api: PushTokenApi(baseUrl: 'http://127.0.0.1:${server.port}'),
        session: session,
        signaling: signaling,
        // Ipucu anahtari olmayan eski/anahtarsiz cihaz kaydi:
        pushHintKeys: const _NullPushHintKeyProvider(),
      );
      addTearDown(push.close);
      await push.initialize();

      // Sunucudan `k` alani olmadan gelen jenerik uyandirma:
      final rawPushData = <String, dynamic>{'type': 'securechat_wake_v2'};
      expect(rawPushData.containsKey('k'), isFalse);
      final event = PushWakeEvent.fromMap(rawPushData);
      expect(event.isWakeUp, isTrue);

      transport.emitWake(event);
      await _eventually(() => calls.currentSession?.state == CallState.ringing);

      expect(signaling.currentStatus.isConnected, isTrue);
      expect(calls.currentSession?.direction, CallDirection.incoming);
      expect(calls.currentSession?.peerId, 'alice');
      expect(calls.currentSession?.state, CallState.ringing);
      expect(nativeCalls.reportedIncoming, [calls.currentSession!.callId]);
    },
  );
}

class _QueuedDrainSignaling extends InMemorySignalingService {
  _QueuedDrainSignaling(this._queuedOffer);
  final SdpOfferSignal _queuedOffer;
  bool _drained = false;

  @override
  Future<void> connect({
    required String userId,
    required String url,
    required String accessToken,
    AccessTokenProvider? tokenProvider,
    AccessTokenProvider? refreshToken,
  }) async {
    await super.connect(
      userId: userId,
      url: url,
      accessToken: accessToken,
      tokenProvider: tokenProvider,
      refreshToken: refreshToken,
    );
    _drainOnce();
  }

  @override
  Future<void> retryConnection() async {
    await super.retryConnection();
    _drainOnce();
  }

  void _drainOnce() {
    if (_drained) return;
    _drained = true;
    scheduleMicrotask(() => addIncoming(_queuedOffer));
  }
}

class _NullPushHintKeyProvider implements PushHintKeyProvider {
  const _NullPushHintKeyProvider();

  @override
  Future<String?> getOrCreateKey() async => null;
}

class _FakePushTransport implements PushTransport {
  _FakePushTransport(this._token);
  final String? _token;
  final _tokens = StreamController<String>.broadcast();
  final _messages = StreamController<PushWakeEvent>.broadcast();

  @override
  Stream<PushWakeEvent> get foregroundMessages => _messages.stream;

  @override
  Stream<String> get tokenRefreshes => _tokens.stream;

  @override
  Future<void> deleteToken() async {}

  @override
  Future<String?> getToken() async => _token;

  @override
  Future<bool> requestPermission() async => true;

  void emitWake(PushWakeEvent event) => _messages.add(event);
}

class _RecordingNativeCalls extends Fake implements NativeCallIntegration {
  final _actions = StreamController<NativeCallAction>.broadcast();
  final reportedIncoming = <String>[];

  @override
  Stream<NativeCallAction> get actions => _actions.stream;

  @override
  Future<void> reportIncoming(CallSession session) async {
    reportedIncoming.add(session.callId);
  }

  @override
  Future<void> end(
    String callId, {
    NativeCallEndReason reason = NativeCallEndReason.local,
  }) async {}

  Future<void> close() => _actions.close();
}

class _FakeMediaEngine extends Fake implements MediaEngine {
  final _states = StreamController<MediaConnectionState>.broadcast();

  @override
  Stream<MediaConnectionState> get connectionStates => _states.stream;

  @override
  Future<void> close() async {}

  @override
  Future<void> dispose() => _states.close();
}

class _FakeIceServers implements IceServerProvider {
  @override
  Future<List<IceServerConfig>> fetch() async => const [];
}

class _MemoryCallLogDao extends Fake implements CallLogDao {
  @override
  Future<void> insert(CallLogEntity log) async {}
}

Future<void> _eventually(bool Function() predicate) async {
  for (var i = 0; i < 60; i++) {
    if (predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Condition was not satisfied before timeout');
}
