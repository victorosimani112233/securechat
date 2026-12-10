import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/encrypted_call_signaling.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/push/push_service.dart';
import 'package:flutter_securechat/src/push/voip_push_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('VoIP registration carries the device token and no hint key', () async {
    final harness = await _Harness.start();
    addTearDown(harness.close);

    await harness.coordinator.initialize();

    final request = harness.requests.single;
    expect(request.path, '/api/v1/apns/voip/register');
    expect(request.authorization, 'Bearer access');
    expect(request.body, {
      'userId': 'me',
      'voipToken': 'voip-token-1',
      'pushHintKey': 'synthetic-test-key',
    });
  });

  test(
    'first sign-in registers an existing native token and retries a 401 for the same user',
    () async {
      final session = SessionStore();
      final harness = await _Harness.start(
        session: session,
        rejectAccess: 'expired',
        refresh: () async => session.accessToken = 'current',
      );
      addTearDown(harness.close);
      await harness.coordinator.initialize();
      expect(harness.requests, isEmpty);
      session.userId = 'me';
      session.accessToken = 'expired';
      expect(await harness.coordinator.refreshRegistration(), isTrue);
      expect(harness.requests.map((r) => r.authorization), [
        'Bearer expired',
        'Bearer current',
      ]);
      expect(await harness.coordinator.refreshRegistration(), isTrue);
      expect(harness.requests.length, 2);
    },
  );

  test('a new token replaces the registration', () async {
    final harness = await _Harness.start();
    addTearDown(harness.close);
    await harness.coordinator.initialize();

    harness.transport.emitToken('voip-token-2');
    await pumpEventQueue();

    expect(harness.requests.length, 2);
    expect(harness.requests.last.body, {
      'userId': 'me',
      'voipToken': 'voip-token-2',
      'pushHintKey': 'synthetic-test-key',
    });
  });

  test(
    'a late registration cannot overwrite a rotated token or cancel its retry',
    () async {
      final oldStarted = Completer<void>();
      final releaseOld = Completer<void>();
      final recovered = Completer<void>();
      var attempts = 0;
      final harness = await _Harness.start(
        retryDelays: const [Duration(milliseconds: 5)],
        statusForRequest: (request) async {
          if (request.body['voipToken'] == 'voip-token-1') {
            oldStarted.complete();
            await releaseOld.future;
            return HttpStatus.ok;
          }
          if (++attempts == 1) return HttpStatus.serviceUnavailable;
          recovered.complete();
          return HttpStatus.ok;
        },
      );
      addTearDown(harness.close);
      final starting = harness.coordinator.initialize();
      await oldStarted.future;
      harness.transport.emitToken('voip-token-2');
      await pumpEventQueue();
      final requestsWhileOldPending = harness.requests.length;
      releaseOld.complete();
      await starting;
      await recovered.future.timeout(const Duration(seconds: 3));
      expect(requestsWhileOldPending, 1);
      expect(attempts, 2);
    },
  );

  test('the same token is not re-registered inside the window', () async {
    final harness = await _Harness.start();
    addTearDown(harness.close);
    await harness.coordinator.initialize();

    harness.transport.emitToken('voip-token-1');
    await pumpEventQueue();
    expect(await harness.coordinator.refreshRegistration(), isTrue);

    expect(harness.requests.length, 1);
  });

  test(
    'foreground repairs a lost server registration even after a cached success',
    () async {
      var serverHasRegistration = false;
      var unavailable = false;
      var registrationLost = false;
      final restored = Completer<void>();
      final harness = await _Harness.start(
        retryDelays: const [Duration(milliseconds: 10)],
        statusForRequest: (_) {
          if (unavailable) {
            unavailable = false;
            return HttpStatus.serviceUnavailable;
          }
          serverHasRegistration = true;
          if (registrationLost && !restored.isCompleted) restored.complete();
          return HttpStatus.ok;
        },
      );
      addTearDown(harness.close);
      await harness.coordinator.initialize();
      expect(serverHasRegistration, isTrue);
      serverHasRegistration = false;
      registrationLost = true;
      unavailable = true;
      expect(
        await harness.coordinator.refreshRegistration(verifyWithServer: true),
        isFalse,
      );
      await restored.future.timeout(const Duration(seconds: 3));
      expect(serverHasRegistration, isTrue);
      expect(harness.requests, hasLength(3));
    },
  );

  test(
    'an invalidated token unregisters so no dead row is pushed to',
    () async {
      final harness = await _Harness.start();
      addTearDown(harness.close);
      await harness.coordinator.initialize();

      // Native taraf bos dizgi ile "kayit gecersizlesti" diyor.
      harness.transport.emitToken('');
      await pumpEventQueue();

      expect(harness.requests.last.path, '/api/v1/apns/voip/unregister');
      expect(harness.requests.last.body, {'userId': 'me'});
    },
  );

  test('a call wake connects the socket so the offer can be read', () async {
    final harness = await _Harness.start();
    addTearDown(harness.close);
    harness.signaling.setConnected(false);
    await harness.coordinator.initialize();

    harness.transport.emitWake(
      const VoipCallWake(callId: 'call-1', hint: 'sealed'),
    );
    await pumpEventQueue();

    // Telefon CallKit ile zaten caliyor; Dart'in isi baglanmak, cunku
    // sdp_offer sifreli kuyrukta duruyor.
    expect(harness.signaling.currentStatus.isConnected, isTrue);
    expect(harness.signaling.currentUserId, 'me');
  });

  test(
    'a buffered cold-start wake receives the first offer and replies RINGING',
    () async {
      final dir = await Directory.systemTemp.createTemp('voip_cold_offer_');
      final crypto = LocalAeadCryptoService(SecretKey(List.filled(32, 1)));
      final db = await SecureChatDatabase.open(
        file: File('${dir.path}/db'),
        crypto: crypto,
      );
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      final socket = _RecordingSignaling(
        offerOnConnect: SdpOfferSignal(
          senderId: 'caller',
          recipientId: 'me',
          callId: 'call-cold',
          timestamp: DateTime.now(),
          sdp: 'test-offer',
          callType: 'VOICE',
        ),
      );
      addTearDown(socket.dispose);
      final session = SessionStore(userId: 'me', accessToken: 'access');
      final signaling = EncryptedCallSignaling(
        inner: socket,
        crypto: crypto,
        cryptoState: db.cryptoState,
      );
      addTearDown(signaling.dispose);
      final calls = CallManager(
        session: session,
        signaling: signaling,
        media: WebRtcMediaEngine(),
        iceServers: const StaticIceServerProvider([]),
        callLogs: db.callLogs,
      );
      addTearDown(calls.dispose);
      final harness = await _Harness.start(session: session, signaling: socket);
      addTearDown(harness.close);
      harness.transport.pendingWakes.add(
        const VoipCallWake(callId: 'call-cold', hint: 'sealed'),
      );
      await harness.coordinator.initialize();
      final response = await socket.ringing.future.timeout(
        const Duration(seconds: 5),
      );
      expect(response.recipientId, 'caller');
      expect(calls.currentSession?.state, CallState.ringing);
      expect(calls.currentSession?.peerId, 'caller');
      expect(socket.currentUserId, 'me');
      expect(harness.transport.pendingWakes, isEmpty);
    },
  );

  test(
    'a wake on an existing session reconnects without resetting it',
    () async {
      // Saha hatasi: uyandirma `connect()` cagiriyordu ve `refreshToken` geri
      // cagrisini null'a eziyordu. Sunucu 1008 ("Credentials superseded") ile
      // kapattiginda jeton bir daha yenilenemiyor, olu jetonla donup duruyordu.
      final socket = _RecordingSignaling();
      final harness = await _Harness.start(signaling: socket);
      addTearDown(harness.close);
      await socket.connect(userId: 'me', url: 'ws://x', accessToken: 'access');
      socket.setConnected(false);
      socket.connectCalls = 0;
      await harness.coordinator.initialize();

      harness.transport.emitWake(
        const VoipCallWake(callId: 'call-1', hint: 'sealed'),
      );
      await pumpEventQueue();

      expect(socket.retryCalls, 1);
      expect(socket.connectCalls, 0, reason: 'connect() oturumu sifirlar');
      expect(socket.currentStatus.isConnected, isTrue);
    },
  );

  test('a wake refreshes a socket that carries nothing', () async {
    // Kuyruk YALNIZ yeni baglanti kabul edilirken bosaltiliyor. Uyandirma
    // push'u geldigine gore sunucu bu kullaniciyi cevrimdisi saymis ve
    // teklifi kuyruga yazmis; istemcinin "bagli" demesi ikisinin ayni anda
    // dogru olamayacagi anlamina geliyor. iOS arka plandaki uygulamayi
    // donduruyor, TCP acik kaliyor ve o soketle oturmak teklifin HIC
    // gelmemesi demek (2026-11-05: uyandirmadan 80 saniye sonra uc teklif
    // birden geldi).
    final socket = _RecordingSignaling();
    final harness = await _Harness.start(signaling: socket);
    addTearDown(harness.close);
    await socket.connect(userId: 'me', url: 'ws://x', accessToken: 'access');
    socket.setConnected(true);
    socket.retryCalls = 0;
    socket.connectCalls = 0;
    await harness.coordinator.initialize();

    harness.transport.emitWake(
      const VoipCallWake(callId: 'call-1', hint: 'sealed'),
    );
    await Future<void>.delayed(
      VoipPushCoordinator.inboundProbeTimeout +
          const Duration(milliseconds: 300),
    );
    await pumpEventQueue();

    expect(socket.retryCalls, 1, reason: 'sessiz soket tazelenmeli');
  });

  test('a wake keeps a socket that answers', () async {
    // Soket gercekten calisiyorsa teklif saniyenin altinda geliyor; o zaman
    // baglantiyi yikmak, sunucunun ONA bosalttigi cerceveleri atmak olurdu.
    final socket = _RecordingSignaling();
    final harness = await _Harness.start(signaling: socket);
    addTearDown(harness.close);
    await socket.connect(userId: 'me', url: 'ws://x', accessToken: 'access');
    socket.setConnected(true);
    socket.retryCalls = 0;
    await harness.coordinator.initialize();

    harness.transport.emitWake(
      const VoipCallWake(callId: 'call-1', hint: 'sealed'),
    );
    await pumpEventQueue();
    socket.addIncoming(
      PresenceUpdateSignal(
        senderId: 'peer',
        recipientId: 'me',
        timestamp: DateTime.fromMillisecondsSinceEpoch(1),
        isOnline: true,
        lastSeen: null,
      ),
    );
    await Future<void>.delayed(
      VoipPushCoordinator.inboundProbeTimeout +
          const Duration(milliseconds: 300),
    );
    await pumpEventQueue();

    expect(socket.retryCalls, 0, reason: 'calisan soket yikilmamali');
  });

  test('a late wake keeps the socket after the offer was processed', () async {
    final socket = _RecordingSignaling();
    final harness = await _Harness.start(
      signaling: socket,
      hasIncomingCall: () => true,
    );
    addTearDown(harness.close);
    await socket.connect(userId: 'me', url: 'ws://x', accessToken: 'access');
    socket.setConnected(true);
    await harness.coordinator.initialize();
    harness.transport.emitWake(const VoipCallWake(callId: 'call-1', hint: ''));

    await Future<void>.delayed(
      VoipPushCoordinator.inboundProbeTimeout +
          const Duration(milliseconds: 100),
    );
    expect(socket.retryCalls, 0);
  });

  test('a logged out session never registers a device token', () async {
    final harness = await _Harness.start(session: SessionStore());
    addTearDown(harness.close);

    await harness.coordinator.initialize();
    harness.transport.emitToken('voip-token-9');
    await pumpEventQueue();

    expect(harness.requests, isEmpty);
  });

  test(
    'transient 503 failure schedules increasing retries and recovers automatically',
    () async {
      var status = HttpStatus.serviceUnavailable;
      final harness = await _Harness.start(
        statusForRequest: (_) => status,
        retryDelays: const [
          Duration(milliseconds: 25),
          Duration(milliseconds: 50),
        ],
      );
      addTearDown(harness.close);

      await harness.coordinator.initialize();
      expect(harness.requests, hasLength(1));

      // Sunucu ilk tekrar aninda hala 503 doner; ikinciden once duzelir.
      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(harness.requests, hasLength(2));

      status = HttpStatus.ok;
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(harness.requests, hasLength(3));

      // Basarili kayittan sonra 24 saat penceresinde yeni istek cikmaz.
      expect(await harness.coordinator.refreshRegistration(), isTrue);
      expect(harness.requests, hasLength(3));
    },
  );

  test(
    'network error during registration reports failure, retries and succeeds',
    () async {
      final failures = <String>[];
      var dropSocket = true;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <_Request>[];
      server.listen((request) async {
        if (dropSocket) {
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.destroy();
          return;
        }
        final body = await utf8.decoder.bind(request).join();
        requests.add(
          _Request(
            request.uri.path,
            request.headers.value(HttpHeaders.authorizationHeader),
            jsonDecode(body) as Map<String, dynamic>,
          ),
        );
        request.response.statusCode = HttpStatus.ok;
        await request.response.close();
      });
      final transport = _FakeVoipTransport('voip-token-net');
      final signaling = InMemorySignalingService();
      final coordinator = VoipPushCoordinator(
        hintKeys: _VoipHintKeys(),
        transport: transport,
        api: PushTokenApi(
          baseUrl: 'http://${server.address.host}:${server.port}',
        ),
        session: SessionStore(userId: 'me', accessToken: 'access'),
        signaling: signaling,
        retryDelays: const [Duration(milliseconds: 25)],
        onAsyncFailure: (op, _, _) async => failures.add(op),
      );
      addTearDown(() async {
        await coordinator.close();
        await transport.close();
        await server.close(force: true);
      });

      await coordinator.initialize();
      expect(failures, ['voip.register-token']);
      expect(requests, isEmpty);

      dropSocket = false;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(requests, hasLength(1));
      expect(requests.single.body['voipToken'], 'voip-token-net');
    },
  );

  test(
    'permanent 401 rejection without refresh does not loop retries',
    () async {
      final harness = await _Harness.start(
        statusForRequest: (_) => HttpStatus.unauthorized,
        retryDelays: const [
          Duration(milliseconds: 20),
          Duration(milliseconds: 20),
        ],
      );
      addTearDown(harness.close);

      await harness.coordinator.initialize();
      await Future<void>.delayed(const Duration(milliseconds: 70));

      expect(harness.requests, hasLength(1));
    },
  );

  test(
    'signing out or invalidating token cancels scheduled registration retry',
    () async {
      final session = SessionStore(userId: 'me', accessToken: 'access');
      var status = HttpStatus.serviceUnavailable;
      final harness = await _Harness.start(
        session: session,
        statusForRequest: (_) => status,
        retryDelays: const [Duration(milliseconds: 40)],
      );
      addTearDown(harness.close);

      await harness.coordinator.initialize();
      expect(harness.requests, hasLength(1));

      session.userId = null;
      session.accessToken = null;
      status = HttpStatus.ok;
      await Future<void>.delayed(const Duration(milliseconds: 70));

      expect(harness.requests, hasLength(1));
    },
  );

  test(
    'signaling reconnect recovers VoIP registration after initial retries exhausted',
    () async {
      var status = HttpStatus.serviceUnavailable;
      final socket = InMemorySignalingService()..setConnected(false);
      final harness = await _Harness.start(
        signaling: socket,
        statusForRequest: (_) => status,
        retryDelays: const [Duration(milliseconds: 15)],
      );
      addTearDown(harness.close);

      await harness.coordinator.initialize();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(harness.requests, hasLength(2));

      status = HttpStatus.ok;
      socket.setConnected(true);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(harness.requests, hasLength(3));
    },
  );

  test(
    'connected wake never dismisses a delayed incoming call prematurely',
    () async {
      var connectFailedCalled = 0;
      final socket = InMemorySignalingService()..setConnected(false);
      final harness = await _Harness.start(
        signaling: socket,
        hasIncomingCall: () => false,
      );
      addTearDown(harness.close);
      harness.coordinator.onConnectFailed(() async => connectFailedCalled++);

      await harness.coordinator.initialize();
      harness.transport.emitWake(
        const VoipCallWake(callId: 'offer-delayed-10s', hint: 'sealed'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(socket.currentStatus.isConnected, isTrue);
      expect(connectFailedCalled, 0);
    },
  );
}

class _VoipHintKeys implements PushHintKeyProvider {
  @override
  Future<String?> getOrCreateKey() async => 'synthetic-test-key';
}

class _Harness {
  _Harness({
    required this.server,
    required this.requests,
    required this.transport,
    required this.signaling,
    required this.coordinator,
  });

  final HttpServer server;
  final List<_Request> requests;
  final _FakeVoipTransport transport;
  final InMemorySignalingService signaling;
  final VoipPushCoordinator coordinator;

  static Future<_Harness> start({
    SessionStore? session,
    String? rejectAccess,
    Future<String?> Function()? refresh,
    InMemorySignalingService? signaling,
    bool Function()? hasIncomingCall,
    FutureOr<int> Function(_Request)? statusForRequest,
    List<Duration>? retryDelays,
  }) async {
    final requests = <_Request>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      final recorded = _Request(
        request.uri.path,
        request.headers.value(HttpHeaders.authorizationHeader),
        jsonDecode(body) as Map<String, dynamic>,
      );
      requests.add(recorded);
      request.response.statusCode = statusForRequest != null
          ? await statusForRequest(recorded)
          : rejectAccess != null &&
                recorded.authorization == 'Bearer $rejectAccess'
          ? HttpStatus.unauthorized
          : HttpStatus.ok;
      await request.response.close();
    });
    final transport = _FakeVoipTransport('voip-token-1');
    final socket = signaling ?? InMemorySignalingService();
    final coordinator = VoipPushCoordinator(
      hintKeys: _VoipHintKeys(),
      transport: transport,
      api: PushTokenApi(
        baseUrl: 'http://${server.address.host}:${server.port}',
      ),
      session: session ?? SessionStore(userId: 'me', accessToken: 'access'),
      signaling: socket,
      hasIncomingCall: hasIncomingCall,
      refreshToken: refresh,
      retryDelays:
          retryDelays ??
          const [
            Duration(seconds: 2),
            Duration(seconds: 5),
            Duration(seconds: 15),
            Duration(seconds: 30),
            Duration(minutes: 2),
          ],
    );
    return _Harness(
      server: server,
      requests: requests,
      transport: transport,
      signaling: socket,
      coordinator: coordinator,
    );
  }

  Future<void> close() async {
    await coordinator.close();
    await transport.close();
    await server.close(force: true);
  }
}

class _Request {
  const _Request(this.path, this.authorization, this.body);
  final String path;
  final String? authorization;
  final Map<String, dynamic> body;
}

class _FakeVoipTransport implements VoipPushTransport {
  _FakeVoipTransport(this._token);

  String? _token;
  final StreamController<String> _tokens = StreamController<String>.broadcast();
  final StreamController<VoipCallWake> _wakes =
      StreamController<VoipCallWake>.broadcast();

  @override
  Stream<String> get tokenUpdates => _tokens.stream;

  @override
  Stream<VoipCallWake> get callWakes => _wakes.stream;

  @override
  Future<String?> currentToken() async => _token;

  final List<VoipCallWake> pendingWakes = [];

  @override
  Future<List<VoipCallWake>> drainPendingWakes() async {
    final drained = List<VoipCallWake>.from(pendingWakes);
    pendingWakes.clear();
    return drained;
  }

  void emitToken(String token) {
    _token = token.isEmpty ? null : token;
    _tokens.add(token);
  }

  void emitWake(VoipCallWake wake) => _wakes.add(wake);

  Future<void> close() async {
    await _tokens.close();
    await _wakes.close();
  }
}

class _RecordingSignaling extends InMemorySignalingService {
  _RecordingSignaling({this.offerOnConnect});

  final SdpOfferSignal? offerOnConnect;
  final ringing = Completer<CallControlSignal>();
  int connectCalls = 0;
  int retryCalls = 0;

  @override
  Future<void> connect({
    required String userId,
    required String url,
    required String accessToken,
    AccessTokenProvider? tokenProvider,
    AccessTokenProvider? refreshToken,
  }) {
    connectCalls++;
    final connection = super.connect(
      userId: userId,
      url: url,
      accessToken: accessToken,
      tokenProvider: tokenProvider,
      refreshToken: refreshToken,
    );
    if (offerOnConnect case final offer?) addIncoming(offer);
    return connection;
  }

  @override
  Future<bool> send(SignalMessage message) async {
    final sent = await super.send(message);
    if (sent &&
        message is CallControlSignal &&
        message.action == 'RINGING' &&
        !ringing.isCompleted) {
      ringing.complete(message);
    }
    return sent;
  }

  @override
  Future<void> retryConnection() {
    retryCalls++;
    return super.retryConnection();
  }
}
