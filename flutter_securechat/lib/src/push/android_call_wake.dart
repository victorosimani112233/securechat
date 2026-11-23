import 'dart:async';

import '../config/app_config.dart';
import '../media/native_call_integration.dart';
import '../services/async_operation_tracker.dart';
import '../services/session_store.dart';
import '../services/signaling_service.dart';

/// Android'de arka planda gelen arama push ipucunda (`k='c'`) ana motorun
/// `callCapable: true` sinyal soketini uyandirir.
///
/// Arka plan FCM izolati yalniz mesaj bosaltir (`callCapable: false`), bu
/// yuzden sunucu `sdp_offer` teklifini ona vermez. Ana motor burada kisa bir
/// uyandirma penceresiyle baglanip teklifi cozer ve ustteki "Elcim aramasi"
/// bildirimini arayanin gercek adi ve sesli/goruntulu turuyle gunceller.
class AndroidCallWakeCoordinator {
  AndroidCallWakeCoordinator({
    required NativeCallIntegration nativeCalls,
    required SessionStore session,
    required SignalingService signaling,
    AccessTokenProvider? refreshToken,
    bool Function()? hasIncomingCall,
    AsyncOperationFailureHandler? onAsyncFailure,
    DateTime Function() now = DateTime.now,
    Duration? inboundProbeTimeout,
  }) : _nativeCalls = nativeCalls,
       _session = session,
       _signaling = signaling,
       _refreshToken = refreshToken,
       _hasIncomingCall = hasIncomingCall,
       _now = now,
       _inboundProbeTimeout = inboundProbeTimeout ?? defaultInboundProbeTimeout,
       _operations = AsyncOperationTracker(onFailure: onAsyncFailure);

  static const wakeWindow = Duration(seconds: 10);
  static const defaultInboundProbeTimeout = Duration(milliseconds: 1500);

  final NativeCallIntegration _nativeCalls;
  final SessionStore _session;
  final SignalingService _signaling;
  final AccessTokenProvider? _refreshToken;
  final bool Function()? _hasIncomingCall;
  final DateTime Function() _now;
  final Duration _inboundProbeTimeout;
  final AsyncOperationTracker _operations;

  StreamSubscription<NativeCallAction>? _subscription;
  DateTime? _wakeAt;
  bool _closed = false;

  void start() {
    if (_closed) throw StateError('Android call wake coordinator is closed');
    _subscription ??= _nativeCalls.actions.listen((action) {
      if (action.type != NativeCallActionType.wake) return;
      _operations.run('android-call-wake', _wake(action.callId));
    });
  }

  /// Yasam dongusunun soketi arka planda hemen kapatmamasini saglayan kisa pencere.
  bool get wakePending {
    final at = _wakeAt;
    if (at == null) return false;
    if (_now().difference(at) >= wakeWindow) {
      _wakeAt = null;
      return false;
    }
    return true;
  }

  Future<void> _wake(String callId) async {
    _wakeAt = _now();
    if (_closed || !_session.isLoggedIn) return;
    final userId = _session.userId;
    final accessToken = _session.accessToken;
    if (userId == null || accessToken == null || accessToken.isEmpty) return;

    final status = _signaling.currentStatus;
    if (status.state == SignalingConnectionState.connecting) {
      // Devam eden baglantiyi yikma.
    } else if (!status.isConnected) {
      if (_signaling.currentUserId == userId) {
        await _signaling.retryConnection();
      } else {
        await _signaling.connect(
          userId: userId,
          url: AppConfig.current.signalingUrl,
          accessToken: accessToken,
          tokenProvider: () async => _session.accessToken,
          refreshToken: _refreshToken,
        );
      }
    } else {
      // Soket bagli gorunup arka planda donmus olabilir; kisa sure cerceve
      // gelmezse tazele ki sunucu kuyruktaki sdp_offer'i yeni sokete bosaltsin.
      if (_hasIncomingCall?.call() != true &&
          !await _awaitInboundFrame() &&
          _hasIncomingCall?.call() != true) {
        await _signaling.retryConnection();
      }
    }
    final connected = await _signaling.ensureConnected(
      timeout: const Duration(seconds: 10),
    );
    if (_closed) return;
    if (!connected) {
      await _nativeCalls.dismissPendingIncoming(callId: callId);
    }
  }

  Future<bool> _awaitInboundFrame() async {
    try {
      await _signaling.incoming.first.timeout(_inboundProbeTimeout);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> close() async {
    _closed = true;
    _wakeAt = null;
    await _subscription?.cancel();
    _subscription = null;
    await _operations.close();
  }
}
