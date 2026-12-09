import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/auth/auth_api.dart';
import 'package:flutter_securechat/src/auth/secure_account_recovery_coordinator.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/olm_pre_key_publisher.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/securechat_crypto_ffi.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_protocol_store.dart';
import 'package:flutter_securechat/src/network/network_monitor.dart';
import 'package:flutter_securechat/src/services/app_lifecycle_coordinator.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_management_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'REH-12: kurtarmada anahtar yayını düştüğünde giriş korunur ve bağlantı gelince yayın tamamlanır',
    () async {
      final extension = Platform.isMacOS ? 'dylib' : 'so';
      final library = File(
        'native/securechat_crypto/target/release/libsecurechat_crypto.$extension',
      );
      expect(
        library.existsSync(),
        isTrue,
        reason: 'native vodozemac kütüphanesi derlenmiş olmalı',
      );

      final dir = await Directory.systemTemp.createTemp('reh12_');
      addTearDown(() => dir.delete(recursive: true));
      final masterKey = List<int>.filled(32, 12);
      final database = await SecureChatDatabase.open(
        file: File('${dir.path}/store.db'),
        crypto: LocalAeadCryptoService(SecretKey(masterKey)),
      );
      addTearDown(database.close);

      final store = VodozemacProtocolStore(
        database: database,
        crypto: SecureChatCrypto.open(libraryPath: library.absolute.path),
        pickleKey: await VodozemacProtocolStore.derivePickleKey(masterKey),
      );
      await store.withAccount((_) {});

      // Yerel HTTP prekey uç noktası: ilk yayın denemesi kesinti (503) görür,
      // bağlantı dönünce 200 kabul eder.
      var prekeyOnline = false;
      final prekeyAttempts = <int>[];
      final uploadedSigningKeys = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final rawBody = await utf8.decoder.bind(request).join();
        if (request.uri.path == '/api/v1/prekeys/upload') {
          if (!prekeyOnline) {
            prekeyAttempts.add(HttpStatus.serviceUnavailable);
            request.response.statusCode = HttpStatus.serviceUnavailable;
            request.response.write('{"error":"unavailable"}');
          } else {
            final map = jsonDecode(rawBody) as Map<String, Object?>;
            uploadedSigningKeys.add(map['olmSigningKey'] as String);
            prekeyAttempts.add(HttpStatus.ok);
            request.response.statusCode = HttpStatus.ok;
            request.response.write('{"status":"ok"}');
          }
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });

      final httpClient = HttpClient();
      addTearDown(() => httpClient.close(force: true));

      final session = SessionStore();
      final signaling = _ControllableSignalingService();
      addTearDown(signaling.dispose);
      final networkMonitor = _FakeNetworkMonitor(
        const NetworkSnapshot.disconnected(),
      );
      addTearDown(networkMonitor.dispose);

      final preKeyPublisher = OlmPreKeyPublisher(
        database: database,
        store: store,
        apiBaseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
        httpClient: httpClient,
        accessTokenProvider: () async => session.accessToken,
        createAccountIfMissing: true,
      );

      // app_container.dart:1159-1190 ile birebir aynı yaşam döngüsü bağlaması.
      final lifecycle = AppLifecycleCoordinator(
        session: session,
        signaling: signaling,
        signalingUrl: 'ws://127.0.0.1:${server.port}/ws',
        foregroundMaintenance: () async {
          await preKeyPublisher.publishIfNeeded();
        },
        publishCryptoKeys: preKeyPublisher.publishIfNeeded,
        refreshPushRegistration: () async {},
        networkMonitor: networkMonitor,
      );
      addTearDown(lifecycle.dispose);

      // Uygulama ön planda açıkken kullanıcı kurtarma ekranına giriyor.
      await lifecycle.enterForeground();
      expect(lifecycle.isForeground, isTrue);

      final recovery = SecureAccountRecoveryCoordinator(
        api: _RecoveryApi(pinned: base64Encode(List<int>.filled(32, 9))),
        session: session,
        recoveryKeys: preKeyPublisher,
        signaling: signaling,
        signalingUrl: 'ws://127.0.0.1:${server.port}/ws',
        refreshAccessToken: () async => null,
        now: () => DateTime.utc(2026, 12, 8),
      );

      final challenge = await recovery.requestLogin('user@example.com');
      final approval = await recovery.verifyLogin(challenge, '123456');

      // 1. Kurtarma tamamlanır; sunucu kimlik bilgilerini verir ama
      //    anahtar yayını (prekeys) ağ kesintisi nedeniyle 503 ile düşer.
      await recovery.completeLogin(approval, acceptIdentityReplacement: true);

      // Giriş korunmuş olmalı, bekleyen kurtarma temizlenmeli ve
      // başarısız olan anahtar paketi yerelde pendingUpload olarak saklanmalı.
      expect(session.isLoggedIn, isTrue);
      expect(session.userId, _accountId);
      expect(await recovery.hasPendingLogin(), isFalse);
      expect(prekeyAttempts, [HttpStatus.serviceUnavailable]);
      expect(
        await database.writeProtocol((tx) => tx.account?.pendingUpload),
        isNotNull,
      );

      // 2. Bağlantı geri geliyor (ağ online + WebSocket yeniden bağlandı).
      prekeyOnline = true;
      networkMonitor.emit(NetworkSnapshot(const {NetworkTransport.wifi}));
      signaling.emitStatus(
        const SignalingStatus(SignalingConnectionState.connected),
      );

      // Yaşam döngüsü ve yeniden bağlanma kancalarının tamamlanması için bekle.
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(
        uploadedSigningKeys,
        isNotEmpty,
        reason:
            'Bağlantı geri geldiğinde (ağ online / sinyal yeniden bağlı) '
            'kurtarma sonrası bekleyen Olm anahtar yayını tamamlanmalıdır.',
      );
      expect(
        await database.writeProtocol((tx) => tx.account?.pendingUpload),
        isNull,
        reason: 'Yayın tamamlandığında pendingUpload temizlenmiş olmalı.',
      );
    },
  );
}

const _accountId = '12345678-1234-4234-8234-123456789abc';
const _registrationId = 1234;
final _challengeId = base64UrlEncode(List.filled(32, 1)).replaceAll('=', '');
final _capability = base64UrlEncode(List.filled(32, 2)).replaceAll('=', '');

class _RecoveryApi extends AuthApi {
  _RecoveryApi({required this.pinned}) : super(baseUrl: 'http://unused');

  final String pinned;

  @override
  Future<Map<String, Object?>> recoveryRequest(
    String endpoint,
    Map<String, Object?> body, {
    String? accessToken,
  }) async {
    if (endpoint.endsWith('/login/request')) {
      return {'challengeId': _challengeId, 'expiresIn': 600};
    }
    if (endpoint.endsWith('/login/verify')) {
      return {
        'userId': _accountId,
        'recoveryToken': _capability,
        'identityProtocol': 'olm',
        'identityPublicKey': pinned,
        'registrationId': _registrationId,
        'expiresIn': 300,
      };
    }
    if (endpoint.endsWith('/login/complete')) {
      return {
        'userId': _accountId,
        'token': 'recovered-access-token',
        'refreshToken': 'recovered-refresh-token',
        'identityReplaced': body['mode'] == 'replace',
      };
    }
    throw StateError('Unexpected endpoint $endpoint');
  }
}

class _FakeNetworkMonitor implements NetworkStatusMonitor {
  _FakeNetworkMonitor(this._current);

  NetworkSnapshot _current;
  final _changes = StreamController<NetworkSnapshot>.broadcast();

  @override
  NetworkSnapshot get current => _current;

  @override
  Stream<NetworkSnapshot> get changes => _changes.stream;

  @override
  NetworkKind get currentNetworkKind => _current.kind;

  void emit(NetworkSnapshot snapshot) {
    _current = snapshot;
    _changes.add(snapshot);
  }

  @override
  Future<NetworkSnapshot> start() async => _current;

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() => _changes.close();
}

class _ControllableSignalingService extends InMemorySignalingService {
  final _customStatuses = StreamController<SignalingStatus>.broadcast();
  SignalingStatus _status = const SignalingStatus(
    SignalingConnectionState.disconnected,
  );
  bool networkAvailable = false;

  @override
  Stream<SignalingStatus> get statuses => _customStatuses.stream;

  @override
  SignalingStatus get currentStatus => _status;

  @override
  Future<void> connect({
    required String userId,
    required String url,
    required String accessToken,
    Future<String?> Function()? tokenProvider,
    Future<String?> Function()? refreshToken,
  }) async {
    // İlk kurtarma anında ağ kapalı olduğu için bağlantı kurulamaz.
    if (!networkAvailable) {
      emitStatus(
        const SignalingStatus(SignalingConnectionState.disconnected),
      );
      return;
    }
    await super.connect(
      userId: userId,
      url: url,
      accessToken: accessToken,
      tokenProvider: tokenProvider,
      refreshToken: refreshToken,
    );
    emitStatus(const SignalingStatus(SignalingConnectionState.connected));
  }

  @override
  Future<void> onNetworkChanged({required bool isAvailable}) async {
    networkAvailable = isAvailable;
    if (isAvailable) {
      emitStatus(const SignalingStatus(SignalingConnectionState.connected));
    } else {
      emitStatus(
        const SignalingStatus(SignalingConnectionState.disconnected),
      );
    }
  }

  void emitStatus(SignalingStatus status) {
    _status = status;
    if (!_customStatuses.isClosed) _customStatuses.add(status);
  }

  @override
  Future<void> dispose() async {
    await _customStatuses.close();
    await super.dispose();
  }
}
