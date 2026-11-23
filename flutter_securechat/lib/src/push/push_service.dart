import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../background/background_run_guard.dart';
import '../background/background_scheduler.dart';
import '../background/background_tasks.dart';
import '../config/app_config.dart';
import '../services/session_store.dart';
import '../services/async_operation_tracker.dart';
import '../services/signaling_service.dart';

class PushWakeEvent {
  const PushWakeEvent({required this.type});

  final String type;

  factory PushWakeEvent.fromMap(Map<String, dynamic> data) =>
      PushWakeEvent(type: data['type']?.toString() ?? '');

  bool get isWakeUp => type == 'securechat_wake_v2';
}

abstract interface class PushTransport {
  Stream<String> get tokenRefreshes;
  Stream<PushWakeEvent> get foregroundMessages;
  Future<bool> requestPermission();
  Future<String?> getToken();
  Future<void> deleteToken();
}

class FirebasePushTransport implements PushTransport {
  FirebasePushTransport(this._messaging);

  final FirebaseMessaging _messaging;

  static Future<FirebasePushTransport?> create() async {
    final options = SecureChatFirebaseOptions.current;
    if (options == null) return null;
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(options: options);
    }
    if (!kIsWeb && Platform.isIOS) {
      // On plandaki mesaj sunumunu WebSocket uzerinden Dart koordinatoru
      // yonetir; gecikmeli gelen jenerik APNs "Yeni mesaj" uyarisini iOS'un
      // gostermesi okundu/yaziyor sirasinda yanlis bildirim izlenimi verir.
      await FirebaseMessaging.instance
          .setForegroundNotificationPresentationOptions(
            alert: false,
            badge: false,
            sound: false,
          );
    }
    FirebaseMessaging.onBackgroundMessage(firebasePushBackgroundHandler);
    return FirebasePushTransport(FirebaseMessaging.instance);
  }

  @override
  Stream<PushWakeEvent> get foregroundMessages => FirebaseMessaging.onMessage
      .map((message) => PushWakeEvent.fromMap(message.data));

  @override
  Stream<String> get tokenRefreshes => _messaging.onTokenRefresh;

  @override
  Future<String?> getToken() async {
    // iOS'ta FCM jetonu yalnizca APNs jetonu geldikten sonra uretilebilir;
    // erken cagri "apns-token-not-set" ile firlar. Bekle, yoksa null don.
    if (!kIsWeb && Platform.isIOS && await _awaitApnsToken() == null) {
      return null;
    }
    return _messaging.getToken();
  }

  Future<String?> _awaitApnsToken() async {
    for (var attempt = 0; attempt < apnsTokenAttempts; attempt++) {
      final token = await _messaging.getAPNSToken();
      if (token != null && token.isNotEmpty) return token;
      await Future<void>.delayed(apnsTokenRetryDelay);
    }
    return null;
  }

  /// Cihaz kaydi (2026-11-05): bes saniye yetmiyordu ve dolunca kayit kalici
  /// olarak atlaniyordu. Soguk acilista APNs jetonu daha uzun surebiliyor;
  /// pencere iki katina cikarildi. Kaydin KENDISI artik AppDelegate'te
  /// acikca isteniyor, yani bu bekleme yalniz gecikmeyi karsilamali.
  static const apnsTokenAttempts = 20;
  static const apnsTokenRetryDelay = Duration(milliseconds: 500);

  @override
  Future<bool> requestPermission() async {
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<void> deleteToken() => _messaging.deleteToken();
}

class SecureChatFirebaseOptions {
  static const _apiKey = String.fromEnvironment(
    'SECURECHAT_FIREBASE_API_KEY',
    defaultValue: 'AIzaSyAu1GrkhnKgiI7eNcsXDG-mZ4tudmrN6u0',
  );
  static const _senderId = String.fromEnvironment(
    'SECURECHAT_FIREBASE_SENDER_ID',
    defaultValue: '791820453236',
  );
  static const _projectId = String.fromEnvironment(
    'SECURECHAT_FIREBASE_PROJECT_ID',
    defaultValue: 'chat-3e219',
  );
  static const _bucket = String.fromEnvironment(
    'SECURECHAT_FIREBASE_STORAGE_BUCKET',
    defaultValue: 'chat-3e219.firebasestorage.app',
  );
  // Firebase API anahtari uygulama bazli. Android anahtarini iOS'ta kullanmak
  // anahtarda platform kisitlamasi varsa Installations cagrisini reddettirir
  // ve push jetonu alinamaz. iOS kaydinin kendi anahtari ayri tutuluyor.
  static const _iosApiKey = String.fromEnvironment(
    'SECURECHAT_FIREBASE_IOS_API_KEY',
    defaultValue: 'AIzaSyD_29wbQqshJtq2M435NEw2wF_-t9-B1ec',
  );

  static FirebaseOptions? get current {
    if (kIsWeb) return null;
    if (Platform.isAndroid) {
      return const FirebaseOptions(
        apiKey: _apiKey,
        appId: String.fromEnvironment(
          'SECURECHAT_FIREBASE_ANDROID_APP_ID',
          defaultValue: '1:791820453236:android:d570570ff740a58e685821',
        ),
        messagingSenderId: _senderId,
        projectId: _projectId,
        storageBucket: _bucket,
      );
    }
    if (Platform.isIOS) {
      // Android tarafinda varsayilan gomulu oldugu icin kutudan calisiyordu;
      // iOS'ta varsayilan yoktu ve define verilmeyince FirebaseOptions null
      // donuyordu. Sonuc: iOS'ta push SESSIZCE devre disi kaliyordu. Ayni
      // Firebase projesindeki (chat-3e219) iOS uygulamasinin app id'si
      // varsayilan yapildi; ozel dagitimlar define ile ezebilir.
      const appId = String.fromEnvironment(
        'SECURECHAT_FIREBASE_IOS_APP_ID',
        defaultValue: '1:791820453236:ios:6cac4b0415538d6b685821',
      );
      if (appId.isEmpty) return null;
      return const FirebaseOptions(
        apiKey: _iosApiKey,
        appId: appId,
        messagingSenderId: _senderId,
        projectId: _projectId,
        storageBucket: _bucket,
        iosBundleId: 'com.elcim.app',
      );
    }
    return null;
  }
}

enum PushRegistrationOutcome { registered, transientFailure, rejected }

class PushTokenApi {
  PushTokenApi({required this.baseUrl, HttpClient? client})
    : _client = client ?? HttpClient();
  final String baseUrl;
  final HttpClient _client;
  static const requestTimeout = Duration(seconds: 15);
  static const responseTimeout = Duration(seconds: 20);

  Future<bool> register({
    required String userId,
    required String token,
    required String accessToken,
    String? pushHintKey,
  }) => _post('/api/v1/fcm/register', {
    'userId': userId,
    'fcmToken': token,
    if (pushHintKey != null) 'pushHintKey': pushHintKey,
  }, accessToken);

  Future<bool> unregister({
    required String userId,
    required String accessToken,
  }) => _post('/api/v1/fcm/unregister', {'userId': userId}, accessToken);

  /// iOS PushKit cihaz tokeni. FCM tokeninden ayri bir degerdir ve ayni cihaz
  /// ikisine birden sahiptir: mesajlar FCM ile, aramalar VoIP push ile
  /// uyandirir. VoIP kaydi FCM jetonundan bagimsiz bir ipucu anahtari tasir.
  Future<bool> registerVoip({
    required String userId,
    required String token,
    required String accessToken,
    String? pushHintKey,
    Future<String?> Function()? onUnauthorized,
  }) async =>
      await registerVoipOutcome(
        userId: userId,
        token: token,
        accessToken: accessToken,
        pushHintKey: pushHintKey,
        onUnauthorized: onUnauthorized,
      ) ==
      PushRegistrationOutcome.registered;

  Future<PushRegistrationOutcome> registerVoipOutcome({
    required String userId,
    required String token,
    required String accessToken,
    String? pushHintKey,
    Future<String?> Function()? onUnauthorized,
  }) => _postOutcome(
    '/api/v1/apns/voip/register',
    {
      'userId': userId,
      'voipToken': token,
      if (pushHintKey != null) 'pushHintKey': pushHintKey,
    },
    accessToken,
    onUnauthorized: onUnauthorized,
  );

  Future<bool> unregisterVoip({
    required String userId,
    required String accessToken,
  }) => _post('/api/v1/apns/voip/unregister', {'userId': userId}, accessToken);

  Future<bool> _post(
    String path,
    Map<String, Object?> body,
    String accessToken, {
    Future<String?> Function()? onUnauthorized,
  }) async =>
      await _postOutcome(
        path,
        body,
        accessToken,
        onUnauthorized: onUnauthorized,
      ) ==
      PushRegistrationOutcome.registered;

  Future<PushRegistrationOutcome> _postOutcome(
    String path,
    Map<String, Object?> body,
    String accessToken, {
    Future<String?> Function()? onUnauthorized,
  }) async {
    final request = await _client
        .postUrl(Uri.parse('$baseUrl$path'))
        .timeout(requestTimeout);
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
    request.write(jsonEncode(body));
    final response = await request.close().timeout(responseTimeout);
    final statusCode = response.statusCode;
    await response.drain<void>().timeout(responseTimeout);
    if (statusCode == HttpStatus.unauthorized && onUnauthorized != null) {
      final fresh = await onUnauthorized();
      if (fresh != null && fresh.isNotEmpty && fresh != accessToken) {
        return _postOutcome(path, body, fresh);
      }
    }
    if (statusCode >= 200 && statusCode < 300) {
      return PushRegistrationOutcome.registered;
    }
    if (statusCode == HttpStatus.requestTimeout ||
        statusCode == HttpStatus.tooManyRequests ||
        statusCode >= 500) {
      return PushRegistrationOutcome.transientFailure;
    }
    return PushRegistrationOutcome.rejected;
  }
}

abstract interface class PushHintKeyProvider {
  Future<String?> getOrCreateKey();
}

class PlatformPushHintKeyProvider implements PushHintKeyProvider {
  const PlatformPushHintKeyProvider({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.securechat/native');

  final MethodChannel _channel;

  @override
  Future<String?> getOrCreateKey() async {
    // iOS de bu anahtari uretiyor: VoIP push'un govdesindeki tur ipucu
    // onunla muhurleniyor ve anahtar yoksa push ipucusuz gider — telefon
    // calar ama istemci turu ancak baglandiktan sonra ogrenir.
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return null;
    final value = await _channel.invokeMethod<String>('getOrCreatePushHintKey');
    if (value == null || value.isEmpty) {
      throw StateError('Device push hint key is unavailable');
    }
    return value;
  }
}

class PushCoordinator {
  PushCoordinator({
    required PushTransport transport,
    required PushTokenApi api,
    required SessionStore session,
    required SignalingService signaling,
    PushHintKeyProvider? pushHintKeys,
    AsyncOperationFailureHandler? onAsyncFailure,
    DateTime Function() now = DateTime.now,
    this.refreshAccessToken,
    this.retryDelays = const [
      Duration(seconds: 5),
      Duration(seconds: 30),
      Duration(minutes: 2),
    ],
  }) : _transport = transport,
       _api = api,
       _session = session,
       _signaling = signaling,
       _pushHintKeys = pushHintKeys ?? const PlatformPushHintKeyProvider(),
       _onAsyncFailure = onAsyncFailure,
       _now = now,
       _operations = AsyncOperationTracker(onFailure: onAsyncFailure);

  /// Ayni kayit bu sure icinde yeniden gonderilmez. Kayit her acilista ve
  /// her on plana donuste sunucuya gidiyordu. Sunucu kaydi son
  /// guncellemeden gunler sonra siler; gunluk yenileme onu canli tutar.
  /// Jeton, hesap ya da ipucu anahtari degisince hemen yeniden kaydolunur.
  static const registrationRefreshInterval = Duration(hours: 24);

  final DateTime Function() _now;

  final PushTransport _transport;
  final PushTokenApi _api;
  final SessionStore _session;
  final SignalingService _signaling;
  final PushHintKeyProvider _pushHintKeys;
  final AsyncOperationFailureHandler? _onAsyncFailure;
  final AsyncOperationTracker _operations;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<PushWakeEvent>? _messageSubscription;
  Future<void>? _closeTask;
  bool _closed = false;
  final Future<String?> Function()? refreshAccessToken;
  final List<Duration> retryDelays;
  Timer? _registrationRetry;
  int _attempt = 0;

  Future<void> initialize() async {
    if (_closed) throw StateError('Push coordinator is closed');
    _tokenSubscription ??= _transport.tokenRefreshes.listen((token) {
      _operations.run('push.register-refreshed-token', _registerSafely(token));
    });
    _messageSubscription ??= _transport.foregroundMessages.listen((event) {
      _operations.run('push.foreground-wake', _wakeSafely(event));
    });
    await refreshRegistration();
  }

  Future<bool> requestPermissionAndRegister() async {
    return (await requestRegistration()).registered;
  }

  Future<({bool permissionGranted, bool registered})>
  requestRegistration() async {
    final granted = await _transport.requestPermission();
    if (!granted) return (permissionGranted: false, registered: false);
    return (permissionGranted: true, registered: await refreshRegistration());
  }

  Future<bool> registerToken(String token) async {
    _session.pushToken = token;
    if (_session is PersistentSessionStore) {
      await _session.persist();
    }
    final userId = _session.userId;
    final accessToken = _session.accessToken;
    if (userId == null || accessToken == null || accessToken.isEmpty)
      return false;
    final pushHintKey = await _pushHintKeys.getOrCreateKey();
    final fingerprint = crypto.sha256
        .convert(
          utf8.encode(
            'owner-v2\u0000$userId\u0000$token\u0000${pushHintKey ?? ''}',
          ),
        )
        .toString();
    final last = _session.pushRegisteredAt;
    if (_session.pushRegistrationFingerprint == fingerprint &&
        last != null &&
        _now().difference(DateTime.fromMillisecondsSinceEpoch(last)) <
            registrationRefreshInterval) {
      return true;
    }
    final registered = await _api.register(
      userId: userId,
      token: token,
      accessToken: accessToken,
      pushHintKey: pushHintKey,
    );
    if (registered &&
        (_session.userId != userId || _session.pushToken != token))
      return false;
    if (registered) {
      _registrationRetry?.cancel();
      _registrationRetry = null;
      _attempt = 0;
      _session
        ..pushRegistrationFingerprint = fingerprint
        ..pushRegisteredAt = _now().millisecondsSinceEpoch;
      if (_session is PersistentSessionStore) {
        await _session.persist();
      }
    }
    // Iz BUTUN platformlarda: eskiden yalniz Android yaziyordu ve iOS'ta
    // kaydin hic yapilmadigi, cihaz kaydinda gorunmeyen bir hataydi.
    debugPrint(
      registered
          ? 'PUSH-REGISTRATION hint_submitted'
          : 'PUSH-REGISTRATION request_rejected',
    );
    return registered;
  }

  Future<bool> refreshRegistration() async {
    _registrationRetry?.cancel();
    _registrationRetry = null;
    _attempt = 0;
    return _attemptRegistration();
  }

  Future<bool> _attemptRegistration() async {
    final user = _session.userId;
    final ok = await _readTokenAndRegister();
    if (!ok &&
        !_closed &&
        user != null &&
        user == _session.userId &&
        _registrationRetry == null &&
        _attempt < retryDelays.length) {
      _registrationRetry = Timer(retryDelays[_attempt++], () {
        _registrationRetry = null;
        if (!_closed && _session.userId == user) {
          _operations.run('push.retry-registration', _attemptRegistration());
        }
      });
    }
    return ok;
  }

  Future<bool> _readTokenAndRegister() async {
    try {
      final token = await _transport.getToken();
      if (token == null || token.isEmpty) {
        // Sessiz `return false` en pahali hata sinifiydi: jeton alinamayinca
        // kayit hic yapilmiyor, mesaj push'u hic gelmiyor ve kayitta tek
        // satir iz kalmiyordu. Firebase app id'si yanlis bundle'a bagliyken
        // tam bu oluyordu (2026-11-04).
        await _reportFailure(
          'push.token-unavailable',
          StateError('push token unavailable'),
          StackTrace.current,
        );
        return false;
      }
      return await registerToken(token);
    } catch (error, stackTrace) {
      await _reportFailure('push.register-current-token', error, stackTrace);
      return false;
    }
  }

  Future<bool> _registerSafely(String token) async {
    try {
      return await registerToken(token);
    } catch (error, stackTrace) {
      await _reportFailure('push.register-refreshed-token', error, stackTrace);
      return false;
    }
  }

  Future<bool> unregister() async {
    _registrationRetry?.cancel();
    _registrationRetry = null;
    final userId = _session.userId;
    final accessToken = _session.accessToken;
    if (userId == null || accessToken == null || accessToken.isEmpty)
      return false;
    final removed = await _api.unregister(
      userId: userId,
      accessToken: accessToken,
    );
    if (removed) {
      await _transport.deleteToken();
      _session
        ..pushToken = null
        ..pushRegistrationFingerprint = null
        ..pushRegisteredAt = null;
      if (_session is PersistentSessionStore) {
        await _session.persist();
      }
    }
    return removed;
  }

  Future<void> _wake(PushWakeEvent event) async {
    if (!event.isWakeUp || !_session.isLoggedIn) return;
    final status = _signaling.currentStatus;
    if (!status.isConnected &&
        status.state != SignalingConnectionState.connecting) {
      if (_signaling.currentUserId == _session.userId) {
        await _signaling.retryConnection();
      } else {
        await _signaling.connect(
          userId: _session.userId!,
          url: AppConfig.current.signalingUrl,
          accessToken: _session.accessToken!,
          tokenProvider: () async => _session.accessToken,
          refreshToken: refreshAccessToken,
        );
      }
    }
    await _signaling.ensureConnected(timeout: const Duration(seconds: 10));
  }

  Future<void> _wakeSafely(PushWakeEvent event) async {
    try {
      await _wake(event);
    } catch (error, stackTrace) {
      await _reportFailure('push.foreground-wake', error, stackTrace);
      // Foreground/lifecycle reconciliation retries the same encrypted queue.
    }
  }

  Future<void> _reportFailure(
    String operation,
    Object error,
    StackTrace stackTrace,
  ) async {
    debugPrint('PUSH-FAIL [$operation]: ${error.runtimeType}');
    final handler = _onAsyncFailure;
    if (handler == null) return;
    try {
      await handler(operation, error, stackTrace);
    } catch (_) {
      // Diagnostics must never replace the original recoverable push failure.
    }
  }

  Future<void> close() {
    final active = _closeTask;
    if (active != null) return active;
    _closed = true;
    _registrationRetry?.cancel();
    final operation = _close();
    _closeTask = operation;
    return operation;
  }

  Future<void> _close() async {
    await _tokenSubscription?.cancel();
    await _messageSubscription?.cancel();
    _tokenSubscription = null;
    _messageSubscription = null;
    await _operations.close();
  }
}

@pragma('vm:entry-point')
Future<void> firebasePushBackgroundHandler(RemoteMessage message) async {
  final event = PushWakeEvent.fromMap(message.data);
  if (!event.isWakeUp) return;
  try {
    final options = SecureChatFirebaseOptions.current;
    if (options != null && Firebase.apps.isEmpty) {
      await Firebase.initializeApp(options: options);
    }
    // Soguk baslangicta eklenti ikinci bir arka plan motoru acabiliyor;
    // iki motor ayni kuyrugu bosaltirsa ayni mesaj iki kez cozulmeye
    // calisilir. Sira bekleyen motor, oncekinin bitirdigi kuyrugu yeniden
    // bosaltir; bu sirada gelen mesaj kacmaz.
    await BackgroundRunGuard.run(() async {
      final runtime = await SecureChatBackgroundRuntime.open(
        systemShowsNotification: Platform.isIOS && message.notification != null,
      );
      try {
        await runtime.execute(
          WorkmanagerBackgroundScheduler.pushDrainTask,
          message.data,
        );
      } finally {
        await runtime.close();
      }
    });
  } catch (error, stackTrace) {
    debugPrint('BG-RUNTIME FAIL: $error');
    debugPrintStack(label: 'BG-RUNTIME STACK', stackTrace: stackTrace);
  }
}
