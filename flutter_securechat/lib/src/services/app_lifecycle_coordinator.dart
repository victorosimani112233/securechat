import 'dart:async';

import '../core/signal_message.dart';
import '../network/network_monitor.dart';
import 'async_operation_tracker.dart';
import 'session_store.dart';
import 'signaling_service.dart';

typedef LifecycleTask = Future<void> Function();

class AppLifecycleCoordinator {
  AppLifecycleCoordinator({
    required SessionStore session,
    required SignalingService signaling,
    required String signalingUrl,
    required LifecycleTask foregroundMaintenance,
    LifecycleTask? publishCryptoKeys,
    required LifecycleTask refreshPushRegistration,
    LifecycleTask? refreshLocalState,
    Future<String?> Function()? refreshAccessToken,
    NetworkStatusMonitor? networkMonitor,
    bool allowLoopbackWhenOffline = false,
    Stream<bool>? callActivity,
    Stream<bool>? transferActivity,
    bool Function()? callWakePending,
    AsyncOperationFailureHandler? onAsyncFailure,
  }) : _session = session,
       _signaling = signaling,
       _signalingUrl = signalingUrl,
       _foregroundMaintenance = foregroundMaintenance,
       _publishCryptoKeys = publishCryptoKeys,
       _refreshPushRegistration = refreshPushRegistration,
       _refreshLocalState = refreshLocalState,
       _refreshAccessToken = refreshAccessToken,
       _networkMonitor = networkMonitor,
       _callWakePending = callWakePending,
       _allowLoopbackWhenOffline = allowLoopbackWhenOffline,
       _onAsyncFailure = onAsyncFailure {
    _callSubscription = callActivity?.distinct().listen((active) {
      if (!_disposed) unawaited(_applyActivity(active, isCall: true));
    });
    _transferSubscription = transferActivity?.distinct().listen((active) {
      if (!_disposed) unawaited(_applyActivity(active, isCall: false));
    });
    _statusSubscription = signaling.statuses.listen(_onSignalingStatus);
  }

  StreamSubscription<SignalingStatus>? _statusSubscription;
  bool _wasConnected = false;

  /// Gecerli baglanti icin cevrimici durum bildirildi mi.
  bool _presenceAnnounced = false;

  /// Sunucu cevrimici durumu baglanti basina tutar ve kopmada siler. Soket
  /// on plandayken kendiliginden yeniden baglaninca (ag degisimi, sunucu
  /// yeniden baslatma) durum yeniden bildirilmezse karsi taraf bu kullaniciyi
  /// cevrimdisi ve "son gorulme 1 Oca 1970" gorur (QA 2026-10-12 Bulgu 2).
  void _onSignalingStatus(SignalingStatus status) {
    final connected = status.isConnected;
    final reconnected = connected && !_wasConnected;
    _wasConnected = connected;
    if (!connected) _presenceAnnounced = false;
    if (!reconnected || _disposed || !_foregroundRequested || !_foreground)
      return;
    _retryKeyPublication();
    unawaited(
      _serialize(() async {
        // On plana gecis kendi bildirimini yapar; bu yalniz kendiliginden
        // yeniden baglanmayi kapsar.
        if (_presenceAnnounced) return;
        if (_disposed ||
            !_foregroundRequested ||
            !_foreground ||
            !_session.isLoggedIn)
          return;
        if (!_signaling.currentStatus.isConnected) return;
        if (await _signaling.send(_presence(isOnline: _session.shareOnline))) {
          _presenceAnnounced = true;
        }
      }).catchError((Object error, StackTrace stackTrace) async {
        try {
          await _onAsyncFailure?.call(
            'lifecycle.presence-reconnect',
            error,
            stackTrace,
          );
        } catch (_) {
          // Teshis hatasi akis geri cagrisindan kacmamali.
        }
      }),
    );
  }

  PresenceUpdateSignal _presence({required bool isOnline}) {
    final now = DateTime.now();
    return PresenceUpdateSignal(
      senderId: _session.userId!,
      recipientId: 'server',
      timestamp: now,
      isOnline: isOnline,
      lastSeen: now,
      hideLastSeen: !_session.shareLastSeen,
    );
  }

  final SessionStore _session;
  final SignalingService _signaling;
  final String _signalingUrl;
  final LifecycleTask _foregroundMaintenance;

  /// Acik kripto anahtarlarinin yayini.
  ///
  /// Bakimdan AYRI tutuluyor ve `connect`'ten ONCE kosuyor. Anahtarlar HTTP
  /// uzerinden yayinlaniyor, WebSocket'e ihtiyaclari yok; bakimin icinde
  /// kaldiklarinda `connect` basarisiz olursa ya da takilirsa yayin hic
  /// kosmaz ve hesaba kimse mesaj gonderemez.
  ///
  /// Ayrica `_runMaintenance` butun hatalari `catch (_) {}` ile yutuyor;
  /// yayin oraya bagli kalsaydi basarisizligi da iz birakmazdi. Bu yuzden
  /// ayri bir kanci ve ayri bir hata bildirimi var.
  final LifecycleTask? _publishCryptoKeys;
  final LifecycleTask _refreshPushRegistration;
  final LifecycleTask? _refreshLocalState;
  final Future<String?> Function()? _refreshAccessToken;
  final NetworkStatusMonitor? _networkMonitor;
  final bool Function()? _callWakePending;
  final bool _allowLoopbackWhenOffline;
  final AsyncOperationFailureHandler? _onAsyncFailure;
  StreamSubscription<NetworkSnapshot>? _networkSubscription;
  StreamSubscription<bool>? _callSubscription;
  StreamSubscription<bool>? _transferSubscription;
  bool _callActive = false;
  bool _transferActive = false;
  Future<void> _transition = Future.value();
  Future<void>? _disposeTask;
  bool _foreground = false;
  // Visibility changes immediately, even while a previous transition awaits I/O.
  bool _foregroundRequested = false;
  bool _disposed = false;

  bool get isForeground => _foreground;

  /// VoIP uyandirmasi ile acilan uygulama ARKA PLANDA baslar ve iOS hemen bir
  /// yasam dongusu olayi gonderir. O an arama henuz "aktif" degil, cunku
  /// teklif gelmedi; eski kod bu yuzden uyandirmanin az once actigi soketi
  /// kapatiyordu. Sunucu kuyrugu O sokete bosaltip Redis'ten sildigi icin
  /// `sdp_offer` kalici olarak kayboluyor, telefon caliyor ama arama hic
  /// kurulmuyordu (2026-11-05 cihaz olcumu: `open superseded` ardindan
  /// `manual=true hasUser=false`, ve kayitta tek bir SdpOfferSignal yok).
  ///
  /// Durum YUKLEM olarak okunuyor, bir geri cagriyla yazilmiyor: ilk
  /// uyandirma uygulama kurulumu bitmeden gelebiliyor ve o anda kanca
  /// baglanmamis olurdu. Pencerenin sahibi `VoipPushService`.
  bool get _hasBackgroundActivity =>
      _session.isLoggedIn &&
      (_callActive || _transferActive || (_callWakePending?.call() ?? false));

  /// Bekleyen uyandirma penceresi kapandiginda soketi bir kez daha gozden
  /// gecirir; aksi halde cozulmeyen bir uyandirma soketi arka planda
  /// sonraki yasam dongusu olayina kadar acik tutardi.
  Timer? _wakeRecheckTimer;

  Future<void> enterForeground() {
    _ensureUsable();
    _foregroundRequested = true;
    return _serialize(_enterForeground);
  }

  Future<void> enterBackground() {
    _ensureUsable();
    _foregroundRequested = false;
    return _serialize(_enterBackground);
  }

  Future<void> _enterForeground() async {
    if (_foreground || !_foregroundRequested || _disposed) return;
    // Background isolates may have committed messages and Signal ratchets.
    // Read their state before reconnecting or running foreground cleanup.
    await _refreshLocalState?.call();
    if (!_foregroundRequested || _disposed) return;
    _foreground = true;
    await _startNetworkMonitor();
    if (!_session.isLoggedIn) {
      await _runMaintenance();
      return;
    }
    // Anahtar yayini baglantidan ONCE. Bkz. [_publishCryptoKeys].
    await _runPublishCryptoKeys();
    final userId = _session.userId!;
    final token = _session.accessToken!;
    if (!_signaling.currentStatus.isConnected ||
        _signaling.currentUserId != userId) {
      await _signaling.connect(
        userId: userId,
        url: _signalingUrl,
        accessToken: token,
        tokenProvider: () async => _session.accessToken,
        refreshToken: _refreshAccessToken,
      );
    }
    await _runMaintenance();
    if (!_foregroundRequested || _disposed) return;
    final connected = await _signaling.ensureConnected(
      timeout: const Duration(seconds: 10),
    );
    if (!_foregroundRequested || _disposed || _session.userId != userId) return;
    if (connected) {
      if (await _signaling.send(_presence(isOnline: _session.shareOnline))) {
        _presenceAnnounced = true;
      }
    }
    try {
      await _refreshPushRegistration();
    } catch (_) {
      // Push kaydi WebSocket yasam dongusunu bozmamali; sonraki resume dener.
    }
  }

  Future<void> _applyNetworkChange(NetworkSnapshot snapshot) async {
    try {
      await _serialize(() async {
        if (_disposed || (!_foreground && !_hasBackgroundActivity)) return;
        final available = _isSignalingTransportAvailable(snapshot);
        if (available) _retryKeyPublication();
        await _signaling.onNetworkChanged(isAvailable: available);
      });
    } catch (error, stackTrace) {
      final handler = _onAsyncFailure;
      if (handler != null) {
        try {
          await handler('lifecycle.network-change', error, stackTrace);
        } catch (_) {
          // Diagnostics failures must not escape a stream callback.
        }
      }
    }
  }

  bool _isSignalingTransportAvailable(NetworkSnapshot snapshot) =>
      snapshot.isAvailable || _allowLoopbackWhenOffline;

  Future<void> _startNetworkMonitor() async {
    final monitor = _networkMonitor;
    if (monitor == null || _networkSubscription != null) return;
    final snapshot = await monitor.start();
    await _signaling.onNetworkChanged(
      isAvailable: _isSignalingTransportAvailable(snapshot),
    );
    _networkSubscription = monitor.changes.listen((snapshot) {
      if (_disposed || (!_foreground && !_hasBackgroundActivity)) return;
      unawaited(_applyNetworkChange(snapshot));
    });
  }

  Future<void> _applyActivity(bool active, {required bool isCall}) async {
    try {
      await _serialize(() async {
        if (_disposed) return;
        final callEnded = isCall && _callActive && !active;
        if (isCall) {
          _callActive = active;
        } else {
          _transferActive = active;
        }
        if (_foreground) return;
        // Only an active -> idle transition means a call ended. The first
        // CallManager.sessions snapshot is also idle during a PushKit cold
        // start, while the wake is still waiting for its offer. Preserve
        // that wake's socket; ending a real call releases it immediately.
        if (callEnded) {
          await _releaseBackgroundConnection(ignorePendingWake: true);
          return;
        }
        if (_hasBackgroundActivity) {
          await _startNetworkMonitor();
        } else {
          await _releaseBackgroundConnection();
        }
      });
    } catch (error, stackTrace) {
      try {
        await _onAsyncFailure?.call(
          isCall ? 'lifecycle.call-activity' : 'lifecycle.transfer-activity',
          error,
          stackTrace,
        );
      } catch (_) {
        // A diagnostic failure must not escape the session stream callback.
      }
    }
  }

  Future<void> _releaseBackgroundConnection({
    bool ignorePendingWake = false,
  }) async {
    final busy = ignorePendingWake
        ? _session.isLoggedIn && (_callActive || _transferActive)
        : _hasBackgroundActivity;
    if (!_disposed && (_foreground || busy)) {
      if (!_disposed &&
          !_foreground &&
          !ignorePendingWake &&
          (_callWakePending?.call() ?? false)) {
        _scheduleWakeRecheck();
      }
      return;
    }
    try {
      await _signaling.disconnect();
    } finally {
      await _stopNetworkMonitor();
    }
  }

  void _scheduleWakeRecheck() {
    if (_wakeRecheckTimer != null) return;
    _wakeRecheckTimer = Timer(wakeRecheckInterval, () {
      _wakeRecheckTimer = null;
      if (_disposed) return;
      unawaited(_serialize(_releaseBackgroundConnection));
    });
  }

  static const wakeRecheckInterval = Duration(seconds: 5);

  Future<void> _enterBackground() async {
    if (!_foreground) return _releaseBackgroundConnection();
    _foreground = false;
    try {
      if (_session.isLoggedIn && _signaling.currentStatus.isConnected) {
        final now = DateTime.now();
        await _signaling.send(
          PresenceUpdateSignal(
            senderId: _session.userId!,
            recipientId: 'server',
            timestamp: now,
            isOnline: false,
            lastSeen: now,
            hideLastSeen: !_session.shareLastSeen,
          ),
        );
      }
    } finally {
      // Keep active calls/transfers connected without advertising online presence.
      await _releaseBackgroundConnection();
    }
  }

  Future<void> _serialize(Future<void> Function() action) {
    final next = _transition.then((_) => action());
    _transition = next.catchError((_) {});
    return next;
  }

  Future<void> _runMaintenance() async {
    try {
      await _foregroundMaintenance();
    } catch (_) {
      // Tek bir cleanup hatasi reconnect/presence akisini engellememelidir.
    }
  }

  Future<void>? _keyPublication;
  int? _publicationEpoch;

  void _retryKeyPublication() {
    if (_disposed ||
        !_foregroundRequested ||
        !_foreground ||
        !_session.isLoggedIn)
      return;
    unawaited(_runPublishCryptoKeys());
  }

  Future<void> _runPublishCryptoKeys() {
    final current = _keyPublication;
    if (current != null && _publicationEpoch == _session.sessionEpoch)
      return current;
    _publicationEpoch = _session.sessionEpoch;
    final task = _publishKeys();
    _keyPublication = task;
    return task.whenComplete(() {
      if (identical(_keyPublication, task)) _keyPublication = null;
    });
  }

  Future<void> _publishKeys() async {
    final publish = _publishCryptoKeys;
    if (publish == null) return;
    try {
      await publish();
    } catch (error, stackTrace) {
      // Yutulmaz. Anahtar yayini basarisizsa hesaba kimse mesaj
      // gonderemez; bunun sessiz kalmasi teshisi en pahali hata sinifi.
      try {
        await _onAsyncFailure?.call('publish-crypto-keys', error, stackTrace);
      } catch (_) {
        // A failed diagnostic sink must not stop reconnection.
      }
    }
  }

  Future<void> _stopNetworkMonitor() async {
    try {
      await _networkSubscription?.cancel();
    } finally {
      _networkSubscription = null;
      await _networkMonitor?.stop();
    }
  }

  Future<void> dispose() {
    final active = _disposeTask;
    if (active != null) return active;
    _disposed = true;
    _wakeRecheckTimer?.cancel();
    _wakeRecheckTimer = null;
    final operation = _serialize(() async {
      await _statusSubscription?.cancel();
      _statusSubscription = null;
      try {
        await _callSubscription?.cancel();
      } finally {
        _callSubscription = null;
        try {
          await _transferSubscription?.cancel();
        } finally {
          _transferSubscription = null;
          await _enterBackground();
        }
      }
    });
    _disposeTask = operation;
    return operation;
  }

  void _ensureUsable() {
    if (_disposed) throw StateError('Application lifecycle is disposed');
  }
}
