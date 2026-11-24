import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config/app_config.dart';
import '../services/async_operation_tracker.dart';
import '../services/session_store.dart';
import '../services/signaling_service.dart';
import 'push_service.dart';

/// VoIP yolunun izlenmesi.
///
/// Istemci bilerek hicbir sey loglamiyor ve bu, kapali uygulamaya gelen
/// aramanin neden baglanmadigini sahada gormeyi imkansiz kildi. Bu izleme
/// `--dart-define=SECURECHAT_VOIP_TRACE=true` ile aciliyor, varsayilan
/// kapali. Yazilan satirlar yalniz asama adi ve bayrak: arama kimligi,
/// jeton, kisi ve mesaj icerigi GECMEZ.
const _voipTrace = bool.fromEnvironment('SECURECHAT_VOIP_TRACE');

void _trace(String stage) {
  if (_voipTrace) debugPrint('[voip] $stage');
}

/// iOS PushKit tasimasi.
///
/// Ayri bir kanal kullanilir (`com.securechat/voip`). `com.securechat/native`
/// kanalinin Dart tarafinda tek bir handler'i var ve ikinci bir handler onu
/// sessizce degistirir — CallKit eylemleri o anda calismaz hale gelirdi.
abstract interface class VoipPushTransport {
  /// Yeni cihaz tokeni. Bos dizgi "kayit gecersizlesti" demektir.
  Stream<String> get tokenUpdates;

  /// Gelen cagri uyandirmasi. Telefon bu noktada NATIVE tarafta zaten
  /// caliyor; Dart'in isi baglanip ciphertext'i cozmek.
  Stream<VoipCallWake> get callWakes;

  /// Native tarafin en son gordugu token; henuz yoksa null.
  Future<String?> currentToken();

  /// Dart dinleyicisi baglanmadan once gelen uyandirmalar.
  ///
  /// Uygulama oldurulmusken gelen VoIP push'u iOS uygulamayi baslatarak
  /// teslim ediyor; native taraf kanali hemen kuruyor ama bu sinifin
  /// handler'i ancak konteyner kurulduktan sonra bagliyor. Arada atilan
  /// olay aliciSIZ kalip dusuyordu. Tampon acilista bir kez cekilir.
  Future<List<VoipCallWake>> drainPendingWakes();
}

class VoipCallWake {
  const VoipCallWake({required this.callId, required this.hint});

  final String callId;

  /// Muhurlenmis tur ipucu; sunucu govdeye yalniz bunu koyar. Kimlik
  /// tasimaz ve bos olabilir.
  final String hint;
}

class MethodChannelVoipPushTransport implements VoipPushTransport {
  MethodChannelVoipPushTransport({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.securechat/voip') {
    _channel.setMethodCallHandler(_handle);
  }

  final MethodChannel _channel;
  final StreamController<String> _tokens = StreamController<String>.broadcast();
  final StreamController<VoipCallWake> _wakes =
      StreamController<VoipCallWake>.broadcast();

  @override
  Stream<String> get tokenUpdates => _tokens.stream;

  @override
  Stream<VoipCallWake> get callWakes => _wakes.stream;

  @override
  Future<String?> currentToken() async {
    if (kIsWeb || !Platform.isIOS) return null;
    return _channel.invokeMethod<String>('getVoipPushToken');
  }

  @override
  Future<List<VoipCallWake>> drainPendingWakes() async {
    if (kIsWeb || !Platform.isIOS) return const [];
    final raw = await _channel.invokeListMethod<Object?>('drainVoipPushes');
    if (raw == null) return const [];
    final wakes = <VoipCallWake>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final values = Map<Object?, Object?>.from(entry);
      final callId = values['callId']?.toString();
      if (callId == null || callId.isEmpty) continue;
      wakes.add(
        VoipCallWake(callId: callId, hint: values['hint']?.toString() ?? ''),
      );
    }
    return wakes;
  }

  Future<void> _handle(MethodCall call) async {
    final values = call.arguments is Map
        ? Map<Object?, Object?>.from(call.arguments as Map)
        : const <Object?, Object?>{};
    switch (call.method) {
      case 'onVoipPushToken':
        _tokens.add(values['token']?.toString() ?? '');
      case 'onVoipPush':
        final callId = values['callId']?.toString();
        _trace(
          'channel onVoipPush; hasCallId=${callId != null && callId.isNotEmpty}',
        );
        if (callId == null || callId.isEmpty) return;
        _wakes.add(
          VoipCallWake(callId: callId, hint: values['hint']?.toString() ?? ''),
        );
    }
  }

  Future<void> close() async {
    _channel.setMethodCallHandler(null);
    await _tokens.close();
    await _wakes.close();
  }
}

/// PushKit tokenini sunucuya kaydeder ve cagri uyandirmasinda baglanir.
///
/// `PushCoordinator` ile ayni desen, iki bilincli farkla:
///
///  * Kayit damgasi kalici depoda tutulmaz. FCM kaydi `SessionStore`'da bir
///    parmak izi sakliyor; VoIP icin ayni alanlari eklemek oturum
///    kalicilik semasini degistirmek olurdu. Sunucu tarafi upsert oldugu
///    icin acilis basina bir fazladan istek zararsiz, semayi degistirmek
///    degil.
///  * VoIP ve FCM aynı cihaz anahtarını bağımsız kaydeder. Arama, FCM
///    jetonunun hazır olmasını beklemez.
class VoipPushCoordinator {
  VoipPushCoordinator({
    required VoipPushTransport transport,
    required PushTokenApi api,
    required SessionStore session,
    required SignalingService signaling,
    AccessTokenProvider? refreshToken,
    this.hintKeys = const PlatformPushHintKeyProvider(),
    bool Function()? hasIncomingCall,
    AsyncOperationFailureHandler? onAsyncFailure,
    DateTime Function() now = DateTime.now,
    this.retryDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 15),
      Duration(seconds: 30),
      Duration(minutes: 2),
    ],
  }) : _transport = transport,
       _api = api,
       _session = session,
       _signaling = signaling,
       _refreshToken = refreshToken,
       _hasIncomingCall = hasIncomingCall,
       _onAsyncFailure = onAsyncFailure,
       _now = now,
       _operations = AsyncOperationTracker(onFailure: onAsyncFailure);

  /// Ayni token bu sure icinde yeniden kaydedilmez.
  static const registrationRefreshInterval = Duration(hours: 24);

  final VoipPushTransport _transport;
  final PushTokenApi _api;
  final SessionStore _session;
  final SignalingService _signaling;

  /// Ilk baglantiyi uyandirma kurabiliyor ve yasam dongusu, soketi zaten
  /// bagli bulursa kendi `connect()` cagrisini atliyor. Geri cagri burada
  /// verilmezse sunucu 1008 ile kapattiginda jeton bir daha yenilenemez.
  final AccessTokenProvider? _refreshToken;
  final bool Function()? _hasIncomingCall;
  final AsyncOperationFailureHandler? _onAsyncFailure;
  final DateTime Function() _now;
  final AsyncOperationTracker _operations;
  final List<Duration> retryDelays;

  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<VoipCallWake>? _wakeSubscription;
  StreamSubscription<SignalingStatus>? _statusSubscription;
  bool _wasSignalingConnected = false;
  Timer? _registrationRetry;
  Future<void> _registrationTail = Future.value();
  int _tokenGeneration = 0;

  // The server has one registration per account. Finish an older write before
  // sending its replacement, including unregister on token invalidation.
  Future<bool> _queueRegistration(Future<bool> Function() operation) {
    final next = _registrationTail.then((_) => operation());
    _registrationTail = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }

  int _attempt = 0;
  final PushHintKeyProvider hintKeys;
  (String, String, String?)? _registeredToken;
  DateTime? _registeredAt;
  bool _closed = false;

  Future<void> initialize() async {
    if (_closed) throw StateError('VoIP push coordinator is closed');
    _wasSignalingConnected = _signaling.currentStatus.isConnected;
    _statusSubscription ??= _signaling.statuses.listen(_onSignalingStatus);
    _tokenSubscription ??= _transport.tokenUpdates.listen((token) {
      _operations.run('voip.token-update', _applyToken(token));
    });
    _wakeSubscription ??= _transport.callWakes.listen((wake) {
      _operations.run('voip.call-wake', _wake(wake));
    });
    // Dinleyici kurulmadan gelmis uyandirmalar: bunlari islemek, kapali
    // uygulamaya gelen aramanin TEK calisan yolu. Hata yolu kayit
    // tazelemesini engellememeli.
    final pending = await _drainPendingWakes();
    _trace('initialize; drained=${pending.length}');
    for (final wake in pending) {
      _operations.run('voip.call-wake', _wake(wake));
    }
    await refreshRegistration();
  }

  void _onSignalingStatus(SignalingStatus status) {
    final reconnected = status.isConnected && !_wasSignalingConnected;
    _wasSignalingConnected = status.isConnected;
    if (!reconnected || _closed || !_session.isLoggedIn) return;
    if (_registeredToken?.$1 == _session.userId) return;
    _operations.run('voip.reconnect-refresh', refreshRegistration());
  }

  Future<List<VoipCallWake>> _drainPendingWakes() async {
    try {
      return await _transport.drainPendingWakes();
    } catch (_) {
      return const [];
    }
  }

  Future<String?> _readCurrentToken() async {
    try {
      return await _transport.currentToken();
    } catch (_) {
      return null;
    }
  }

  Future<bool> refreshRegistration({bool verifyWithServer = false}) async {
    _cancelRetry();
    _attempt = 0;
    final generation = _tokenGeneration;
    final token = await _readCurrentToken();
    if (generation != _tokenGeneration || token == null || token.isEmpty)
      return false;
    if (verifyWithServer) {
      // APNs may have invalidated the server's row while the app was away.
      // No local success can satisfy this check or a retry after it fails.
      _registeredToken = null;
      _registeredAt = null;
    }
    return registerToken(token);
  }

  Future<bool> registerToken(String token) async {
    final userId = _session.userId;
    final accessToken = _session.accessToken;
    if (_closed ||
        userId == null ||
        accessToken == null ||
        accessToken.isEmpty) {
      return false;
    }
    final generation = _tokenGeneration;
    bool isCurrent() =>
        !_closed && _session.userId == userId && generation == _tokenGeneration;
    return _queueRegistration(() async {
      if (!isCurrent()) return false;
      String? key;
      try {
        key = await hintKeys.getOrCreateKey();
      } catch (_) {
        // Register a reachable call token even before iOS unlocks the Keychain.
      }
      if (!isCurrent()) return false;
      final device = (userId, token, key);
      final last = _registeredAt;
      if (_registeredToken == device &&
          last != null &&
          _now().difference(last) < registrationRefreshInterval) {
        _cancelRetry();
        _attempt = 0;
        return true;
      }
      PushRegistrationOutcome outcome;
      try {
        outcome = await _api.registerVoipOutcome(
          userId: userId,
          token: token,
          accessToken: accessToken,
          pushHintKey: key,
          onUnauthorized: () async {
            if (!isCurrent()) return null;
            final fresh = _session.accessToken != accessToken
                ? _session.accessToken
                : await _refreshToken?.call();
            return await _readCurrentToken() == token && isCurrent()
                ? fresh
                : null;
          },
        );
      } catch (error, stackTrace) {
        await _reportFailure('voip.register-token', error, stackTrace);
        outcome = PushRegistrationOutcome.transientFailure;
      }
      if (!isCurrent()) return false;
      if (outcome == PushRegistrationOutcome.registered) {
        _cancelRetry();
        _attempt = 0;
        _registeredToken = device;
        _registeredAt = _now();
        return true;
      }
      if (outcome == PushRegistrationOutcome.transientFailure) {
        await _scheduleRetryIfCurrent(userId: userId, token: token);
      }
      return false;
    });
  }

  Future<void> _scheduleRetryIfCurrent({
    required String userId,
    required String token,
  }) async {
    if (_closed ||
        _registrationRetry != null ||
        _attempt >= retryDelays.length ||
        _session.userId != userId ||
        _session.accessToken == null ||
        _session.accessToken!.isEmpty) {
      return;
    }
    final generation = _tokenGeneration;
    final current = await _readCurrentToken();
    if (generation != _tokenGeneration ||
        _closed ||
        _registrationRetry != null ||
        _session.userId != userId ||
        current != token) {
      return;
    }
    final delay = retryDelays[_attempt++];
    _trace('registration retry scheduled; attempt=$_attempt');
    _registrationRetry = Timer(delay, () {
      _registrationRetry = null;
      if (_closed || _session.userId != userId) return;
      _operations.run(
        'voip.retry-registration',
        _retryToken(userId: userId, token: token),
      );
    });
  }

  Future<void> _retryToken({
    required String userId,
    required String token,
  }) async {
    if (_closed || _session.userId != userId) return;
    final generation = _tokenGeneration;
    if (await _readCurrentToken() != token || generation != _tokenGeneration)
      return;
    await registerToken(token);
  }

  void _cancelRetry() {
    _registrationRetry?.cancel();
    _registrationRetry = null;
  }

  Future<void> _reportFailure(
    String operation,
    Object error,
    StackTrace stackTrace,
  ) async {
    debugPrint('VOIP-FAIL [$operation]: ${error.runtimeType}');
    final handler = _onAsyncFailure;
    if (handler == null) return;
    try {
      await handler(operation, error, stackTrace);
    } catch (_) {
      // Diagnostics must never replace a recoverable registration failure.
    }
  }

  Future<bool> unregister() async {
    ++_tokenGeneration;
    _registeredToken = null;
    _registeredAt = null;
    _cancelRetry();
    _attempt = 0;
    final userId = _session.userId;
    final accessToken = _session.accessToken;
    if (userId == null || accessToken == null || accessToken.isEmpty) {
      return false;
    }
    return _queueRegistration(() async {
      try {
        return await _api.unregisterVoip(
          userId: userId,
          accessToken: accessToken,
        );
      } catch (error, stackTrace) {
        await _reportFailure('voip.unregister-token', error, stackTrace);
        return false;
      }
    });
  }

  Future<void> _applyToken(String token) async {
    _cancelRetry();
    _attempt = 0;
    // Bos token native tarafin "kayit gecersizlesti" bildirimidir; olu bir
    // satiri birakmak her aramada bosa bir APNs istegi demek.
    if (token.isEmpty) {
      await unregister();
      return;
    }
    ++_tokenGeneration;
    if (_registeredToken?.$2 != token) {
      _registeredToken = null;
      _registeredAt = null;
    }
    await registerToken(token);
  }

  /// Telefon bu noktada CallKit ile zaten caliyor. Burada yapilan tek is
  /// baglanmak: `sdp_offer` sifreli kuyrukta duruyor ve ancak baglandiktan
  /// sonra cozulup gercek arayan CallKit'e yazilabiliyor.
  Future<void> _wake(VoipCallWake wake) async {
    _trace('wake received; hint=${wake.hint.isNotEmpty}');
    // Uyandirma ile acilan uygulama arka planda basliyor ve yasam dongusu
    // o anda "arama yok" gordugu icin soketi kapatiyordu. Bekleyen
    // uyandirma da arka plan etkinligi sayilmali; yoksa teklif, sunucu onu
    // kuyruktan silmis olarak kaybediliyor.
    //
    // Pencere BURADA tutuluyor, bir geri cagriyla disari verilmiyor: ilk
    // uyandirma `initialize()` icinde, yani uygulama kurulumu bitmeden
    // gelebiliyor ve o anda kanca henuz baglanmamis oluyordu (2026-11-05).
    _wakeAt = DateTime.now();
    if (!_session.isLoggedIn) {
      _trace('wake aborted: session not logged in');
      return;
    }
    final status = _signaling.currentStatus;
    // Acilis yolu zaten baglaniyorsa onu YIKMA: `connect()` soketi kapatip
    // yeniden kurar ve neredeyse tamamlanmis bir el sikismayi bosa cikarir.
    if (status.state == SignalingConnectionState.connecting) {
      _trace('wake waiting for in-flight connect');
    } else if (!status.isConnected) {
      // Oturum zaten bu kullaniciya bagliysa `connect()` CAGRILMAZ: o yol
      // `refreshToken` geri cagrisini null'a ezer ve sunucu 1008 ile
      // kapattiginda jeton bir daha yenilenemez. `retryConnection()`
      // saklanan parametreleri, yenileme geri cagrisi dahil, korur.
      if (_signaling.currentUserId == _session.userId) {
        _trace('wake retrying');
        await _signaling.retryConnection();
      } else {
        _trace('wake connecting');
        await _signaling.connect(
          userId: _session.userId!,
          url: AppConfig.current.signalingUrl,
          accessToken: _session.accessToken!,
          tokenProvider: () async => _session.accessToken,
          refreshToken: _refreshToken,
        );
      }
    } else {
      // Soket "bagli" gorunuyor, ama uyandirma push'u geldigine gore sunucu
      // bu kullaniciyi CEVRIMDISI saymis ve teklifi kuyruga yazmis. Ikisi
      // ayni anda dogru olamaz: iOS arka plandaki uygulamayi donduruyor,
      // TCP acik kaliyor ve yerel durum hala "bagli" diyor.
      //
      // Kuyruk YALNIZ yeni baglanti kabul edilirken bosaltiliyor
      // (`ConnectionManager.addConnection`), yani bu soketle oturmak
      // teklifin hic gelmemesi demek. Once kisa bir sure cerceve beklenir --
      // soket gercekten calisiyorsa teklif saniyenin altinda gelir ve
      // baglantiyi yikmaya gerek kalmaz. Gelmezse soket tazelenir ve kuyruk
      // o yeni baglantida bosaltilir (2026-11-05 cihaz olcumu: uyandirmadan
      // 80 saniye sonra uc teklif birden geldi).
      _trace('wake already connected; probing');
      if (_hasIncomingCall?.call() != true &&
          !await _awaitInboundFrame() &&
          _hasIncomingCall?.call() != true) {
        _trace('wake refreshing a silent socket');
        await _signaling.retryConnection();
      }
    }
    final connected = await _signaling.ensureConnected(
      timeout: const Duration(seconds: 10),
    );
    _trace('wake finished; connected=$connected');
    if (!connected) {
      // CallKit zaten caliyor ama teklif asla gelmeyecek. Bildirilmezse
      // ekran sonsuza kadar calar; Apple da baglanti kurulamadiginda
      // aramanin basarisiz olarak kapatilmasini istiyor.
      await _onConnectFailed?.call();
    }
  }

  /// Uyandirma baglanamadiginda cagrilir; native taraftaki bekleyen push
  /// calmasini kapatir.
  Future<void> Function()? _onConnectFailed;
  DateTime? _wakeAt;

  /// Cozulmeyi bekleyen bir arama uyandirmasi var mi.
  ///
  /// Yasam dongusu bunu okuyup soketi arka planda ayakta tutar: teklif o
  /// sokete bosaltiliyor ve sunucu onu kuyruktan siliyor, yani kapatilan
  /// soketle birlikte teklif de kalici olarak kayboluyor.
  ///
  /// Suresiz degil: pencere, native tarafin bekleyen calmayi bitirdigi sure
  /// ile ayni. Aksi halde cozulmeyen tek bir uyandirma soketi sonsuza kadar
  /// acik tutardi.
  bool get wakePending {
    final at = _wakeAt;
    if (at == null) return false;
    if (DateTime.now().difference(at) >= wakeWindow) {
      _wakeAt = null;
      return false;
    }
    return true;
  }

  /// Pencerenin tek isi "uyandirma geldi" ile "arama oturumu kuruldu"
  /// arasini koprulemek; olcumde teklif, baglantidan ~0,3 saniye sonra
  /// geliyor. Once 30 saniyeydi ve asil zarari o veriyordu: iOS uygulamayi
  /// askiya alana kadar soket SUNUCUDA KAYITLI kaliyor, sunucu telefonu
  /// cevrimici sayip sonraki teklifi o olu sokete yaziyor ve teklif yok
  /// oluyor. Calan arama penceresi degil, `callActivity` tarafindan ayakta
  /// tutulur.
  static const wakeWindow = Duration(seconds: 10);

  /// "Bagli" gorunen soketin gercekten cerceve tasidigini sinar.
  ///
  /// Saglikli bir soketten teklif, uyandirmadan sonra saniyenin altinda
  /// geliyor; bu yuzden pencere kisa. Donmus soket hicbir sey tasimaz ve
  /// cagiran onu tazeler.
  static const inboundProbeTimeout = Duration(milliseconds: 1500);

  Future<bool> _awaitInboundFrame() async {
    try {
      await _signaling.incoming.first.timeout(inboundProbeTimeout);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ignore: use_setters_to_change_properties
  void onConnectFailed(Future<void> Function() handler) {
    _onConnectFailed = handler;
  }

  Future<void> close() async {
    _closed = true;
    _cancelRetry();
    await _statusSubscription?.cancel();
    await _tokenSubscription?.cancel();
    await _wakeSubscription?.cancel();
    _statusSubscription = null;
    _tokenSubscription = null;
    _wakeSubscription = null;
    await _operations.close();
    await _registrationTail;
  }
}
