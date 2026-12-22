import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/delivery_clock.dart';
import '../core/signal_message.dart';
import '../services/crypto_service.dart';
import '../services/session_store.dart';
import '../services/async_operation_tracker.dart';
import '../services/signaling_service.dart';
import '../notifications/missed_call_tracker.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart';
import 'call_media_key.dart';
import 'call_models.dart';
import 'group_media_engine.dart';
import 'ice_server_fetcher.dart';
import 'media_engine.dart';
import 'native_call_integration.dart';

typedef PeerNameResolver = Future<String> Function(String peerId);
typedef GroupLocalIdResolver = Future<String?> Function(String routingToken);
typedef GroupCallPrivacyPreparation =
    Future<String> Function({
      required String groupId,
      required String groupName,
      required List<String> peerIds,
    });

Future<String?> _rejectUnknownGroup(String _) async => null;
Future<String> _identityPeerName(String id) async => id;

/// Cagri medya anahtarini tek bir aliciya E2EE olarak ulastiran sinir.
///
/// Anahtar sunucudan gecmez: mevcut direct Signal zarfi icinde gonderilir ve
/// sunucu ordinary bir `encrypted_message` gorur. Kripto ayrintisi
/// composition root'ta kalir; cagri yoneticisi yalniz bu sinirI cagirir.
typedef CallMediaKeyDistributor =
    Future<bool> Function({
      required String recipientId,
      required String payload,
    });

class _PendingCallMediaKey {
  const _PendingCallMediaKey({
    required this.senderId,
    required this.mediaKey,
    required this.receivedAt,
  });

  final String senderId;
  final CallMediaKey mediaKey;
  final DateTime receivedAt;
}

class CallManager {
  CallManager({
    required SessionStore session,
    required SignalingService signaling,
    required MediaEngine media,
    GroupMediaEngine? groupMedia,
    required IceServerProvider iceServers,
    required CallLogDao callLogs,
    NativeCallIntegration? nativeCalls,
    PeerNameResolver? peerNameResolver,
    Future<String?> Function(String peerId)? deviceCallName,
    GroupLocalIdResolver? groupLocalIdResolver,
    Future<List<String>> Function(String groupId)? groupCallTokens,
    Future<bool> Function(String groupId, String peerId)? groupMemberValidator,
    GroupCallPrivacyPreparation? preparePrivateGroupCall,
    CallMediaKeyDistributor? distributeCallMediaKey,
    MissedCallLifecycle? missedCalls,
    bool Function(String userId)? isBlocked,
    this.ringTimeout = const Duration(seconds: 60),
    this.incomingRingGrace = const Duration(seconds: 5),
    this.reconnectTimeout = const Duration(seconds: 15),
    this.terminalVisibility = const Duration(milliseconds: 900),
    this.mediaKeyTimeout = const Duration(seconds: 8),
    AsyncOperationFailureHandler? onAsyncFailure,
    void Function(String stage)? onTrace,
  }) : _session = session,
       _signaling = signaling,
       _media = media,
       _groupMedia = groupMedia,
       _iceServers = iceServers,
       _callLogs = callLogs,
       _nativeCalls = nativeCalls,
       _missedCalls = missedCalls,
       _isBlocked = isBlocked,
       _peerNameResolver = peerNameResolver ?? _identityPeerName,
       _deviceCallName = deviceCallName,
       _groupLocalIdResolver = groupLocalIdResolver ?? _rejectUnknownGroup,
       _groupCallTokens = groupCallTokens,
       _groupMemberValidator = groupMemberValidator,
       _preparePrivateGroupCall = preparePrivateGroupCall,
       _distributeCallMediaKey = distributeCallMediaKey,
       _onTrace = onTrace,
       _operations = AsyncOperationTracker(onFailure: onAsyncFailure) {
    _signalSubscription = signaling.incoming.listen(
      _handleSignal,
      onError: _reportSignalStreamFailure,
    );
    _mediaSubscription = media.connectionStates.listen(_handleMediaState);
    videoTools?.onVideoReady = () {
      final session = _current;
      if (session == null || session.isGroupCall || session.isTerminal) return;
      _setSession(
        session.copyWith(
          callType: CallType.video,
          isCameraEnabled: true,
          isRemoteCameraEnabled: true,
        ),
      );
    };
    _nativeSubscription = nativeCalls?.actions.listen(_handleNativeAction);
    _groupMediaSubscription = groupMedia?.peerStates.listen(
      _handleGroupPeerState,
    );
  }

  final SessionStore _session;
  final SignalingService _signaling;
  final MediaEngine _media;
  final GroupMediaEngine? _groupMedia;
  final IceServerProvider _iceServers;
  final CallLogDao _callLogs;
  final NativeCallIntegration? _nativeCalls;
  final PeerNameResolver _peerNameResolver;
  final Future<String?> Function(String peerId)? _deviceCallName;
  final GroupLocalIdResolver _groupLocalIdResolver;
  final Future<List<String>> Function(String groupId)? _groupCallTokens;
  final Future<bool> Function(String groupId, String peerId)?
  _groupMemberValidator;
  final void Function(String stage)? _onTrace;
  final _statusRequests = <String, Completer<GroupCallStatusResponseSignal?>>{};
  bool _lateJoining = false;

  void openCurrentCall() => _requestCallOpen();

  /// Bu cihazin az once ayrildigi grup aramalari (callId -> ayrilma ani).
  final _recentlyLeftGroupCalls = <String, DateTime>{};

  /// Ayrildiktan sonra sunucunun bitisi isleyip yayinlamasi icin pay.
  static const recentlyLeftWindow = Duration(seconds: 30);

  /// "Katil" bandi gosterilebilir mi.
  ///
  /// Kullanici az once ayrildigi aramaya, sunucu henuz HANGUP'i islemeden
  /// sorulan durum yanitiyla geri cagrilmamali; katilimcisi olmayan ya da
  /// koordinatoru bu hesap olup burada canli olmayan (kendi bitmis aramamizin
  /// izi) arama da gosterilmez (QA 2026-10-12 Bulgu 9).
  bool isJoinable(ActiveGroupCall call) {
    if (call.participants.isEmpty) return false;
    final current = _current;
    final liveHere =
        current != null && !current.isTerminal && current.callId == call.callId;
    if (liveHere) return true;
    if (call.coordinatorId == _session.userId) return false;
    final left = _recentlyLeftGroupCalls[call.callId];
    return left == null ||
        DateTime.now().difference(left) >= recentlyLeftWindow;
  }

  Future<ActiveGroupCall?> activeGroupCall(String groupId) async {
    if (_disposed ||
        !await _signaling.ensureConnected(timeout: const Duration(seconds: 5)))
      return null;
    final tokens = <String>{
      if (_current?.groupId == groupId && _currentGroupRoutingToken != null)
        _currentGroupRoutingToken!,
      ...await _groupCallTokens?.call(groupId) ?? const <String>[],
    };
    for (final token in tokens) {
      final response = await _queryGroupCall(token);
      if (response == null ||
          !response.isActive ||
          response.callId == null ||
          response.coordinatorId == null ||
          !const ['VOICE', 'VIDEO'].contains(response.callType))
        continue;
      if (_groupMemberValidator != null &&
          !await _groupMemberValidator(groupId, response.coordinatorId!))
        continue;
      return ActiveGroupCall(
        groupId: groupId,
        routingToken: token,
        callId: response.callId!,
        coordinatorId: response.coordinatorId!,
        callType: response.callType == 'VIDEO'
            ? CallType.video
            : CallType.voice,
        mediaE2ee: response.mediaE2ee,
        participants: response.participants,
      );
    }
    return null;
  }

  Future<GroupCallStatusResponseSignal?> _queryGroupCall(String token) async {
    final running = _statusRequests[token];
    if (running != null) return running.future;
    final pending = Completer<GroupCallStatusResponseSignal?>();
    _statusRequests[token] = pending;
    try {
      if (!await _signaling.send(
        GroupCallStatusQuerySignal(
          senderId: _requireUserId(),
          timestamp: DateTime.now(),
          groupId: token,
        ),
      ))
        return null;
      return await pending.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
    } finally {
      _statusRequests.remove(token);
      if (!pending.isCompleted) pending.complete(null);
    }
  }

  Future<bool> joinActiveGroupCall(ActiveGroupCall expected) async {
    final current = _current;
    if (_hasLiveCall) {
      if (_terminating) return false;
      if (current!.callId != expected.callId) return false;
      return current.state == CallState.ringing &&
              current.direction == CallDirection.incoming
          ? acceptCall()
          : true;
    }
    final active = await activeGroupCall(expected.groupId);
    if (active == null ||
        active.callId != expected.callId ||
        active.routingToken != expected.routingToken ||
        _hasLiveCall)
      return false;
    // Koordinatoru bu cihaz olan ama burada canli olmayan bir arama, bitmis
    // kendi aramamizin sunucuda kalan izidir: koordinator anahtar
    // gondermeyecegi icin katilim medya anahtarini bekleyip zaman asimina
    // duserdi (QA 2026-10-12 Bulgu 8, 1. deneme).
    if (active.coordinatorId == _session.userId) return false;
    if (active.participants.length >= maxGroupCallParticipants &&
        !active.participants.contains(_session.userId))
      return false;
    _lateJoining = true;
    try {
      await _handleGroupInvite(
        GroupCallInviteSignal(
          senderId: active.coordinatorId,
          recipientId: _requireUserId(),
          timestamp: DateTime.now(),
          groupId: active.routingToken,
          callId: active.callId,
          callType: active.callType.name.toUpperCase(),
          participants: const [],
          mediaE2ee: active.mediaE2ee,
        ),
      );
      return await acceptCall();
    } finally {
      _lateJoining = false;
    }
  }

  final CallMediaKeyDistributor? _distributeCallMediaKey;

  /// Aktif cagrinin medya anahtari. Cagri bitince bellekten dusurulur.
  CallMediaKey? _mediaKey;

  /// Frame sifrelemesi bu cagri icin gercekten acildi mi.
  bool _mediaEncryptionActive = false;

  /// Koordinator bu cagriyi frame sifrelemeli olarak ilan etti mi.
  bool _mediaEncryptionRequired = false;

  static const _pendingMediaKeyTtl = Duration(minutes: 2);
  static const _pendingMediaKeyLimit = 16;
  final Map<String, _PendingCallMediaKey> _pendingMediaKeys = {};

  bool get mediaEncryptionActive => _mediaEncryptionActive;

  /// Cagri icin medya anahtari uretir, motorda acar ve alicilara dagitir.
  ///
  /// Fail-closed: dagitim kutusu yoksa, platform frame sifrelemesini
  /// desteklemiyorsa veya anahtar bir aliciya bile ulasmazsa `null` doner.
  /// O durumda arama frame sifrelemesi olmadan, yalniz DTLS-SRTP ile kurulur.
  Future<CallMediaKey?> _prepareMediaEncryption({
    required GroupMediaEngine groupMedia,
    required String callId,
    required List<String> recipients,
  }) async {
    final distribute = _distributeCallMediaKey;
    if (distribute == null) return null;
    final mediaKey = CallMediaKey.generate(callId: callId);
    final payload = mediaKey.encode();
    for (final recipient in recipients) {
      final delivered = await distribute(
        recipientId: recipient,
        payload: payload,
      ).catchError((_) => false);
      if (!delivered) {
        // Anahtari alamayan katilimci sifreli frame'leri cozemez. Yerel
        // motor henuz acilmadi; boylece kismi dagitim plaintext/encrypted
        // ayrismasina donusmez.
        _mediaEncryptionActive = false;
        return null;
      }
    }
    try {
      await groupMedia.enableMediaEncryption(mediaKey);
    } catch (error, stackTrace) {
      _reportCallFailure('prepare-media-encryption', error, stackTrace);
      // Alicilar anahtari ancak mediaE2ee=true davetinden sonra uygular.
      // Platform destegi yoksa davet false gider ve dagitilmis anahtar atilir.
      _mediaEncryptionActive = false;
      return null;
    }
    _mediaKey = mediaKey;
    _mediaEncryptionActive = true;
    return mediaKey;
  }

  /// Uyelik degisiminde yeni kusaga gecer.
  ///
  /// Katilan uye onceki frame'leri, ayrilan uye sonraki frame'leri
  /// cozememelidir; bunun icin her degisimde yeni anahtar uretilip kalan
  /// katilimcilara dagitilir.
  Future<bool> _rotateMediaKey(List<String> recipients) async {
    final current = _mediaKey;
    final groupMedia = _groupMedia;
    final distribute = _distributeCallMediaKey;
    if (!_mediaEncryptionActive) return true;
    if (!_isGroupCoordinator ||
        current == null ||
        groupMedia == null ||
        distribute == null) {
      return false;
    }
    final rotated = current.rotate();
    final payload = rotated.encode();
    final localUserId = _session.userId;
    for (final recipient in recipients.toSet()) {
      if (recipient == localUserId) continue;
      final delivered = await distribute(
        recipientId: recipient,
        payload: payload,
      ).catchError((_) => false);
      if (!delivered) return false;
    }
    try {
      await groupMedia.rotateMediaKey(rotated);
      _mediaKey = rotated;
      return true;
    } catch (error, stackTrace) {
      _reportCallFailure('rotate-media-key', error, stackTrace);
      _mediaEncryptionActive = false;
      return false;
    }
  }

  /// Karsi taraftan gelen medya anahtarini uygular.
  ///
  /// Cozulmus payload incoming pipeline tarafindan buraya verilir; anahtar
  /// yalniz aktif cagriya aitse kabul edilir.
  Future<bool> applyIncomingMediaKey({
    required String senderId,
    required String payload,
  }) async {
    // Incoming encrypted messages have a separate async pipeline. Serialize
    // key installation with membership cleanup so cryptors are not updated
    // while their peer connections are being disposed.
    var applied = false;
    await _queueGroupSignal(() async {
      applied = await _applyIncomingMediaKey(
        senderId: senderId,
        payload: payload,
      );
    });
    return applied;
  }

  Future<bool> _applyIncomingMediaKey({
    required String senderId,
    required String payload,
  }) async {
    final groupMedia = _groupMedia;
    if (groupMedia == null) return false;
    final mediaKey = CallMediaKey.tryParse(payload);
    if (mediaKey == null) return false;
    final session = _current;
    if (session == null ||
        (session.isTerminal && session.callId != mediaKey.callId)) {
      _stageIncomingMediaKey(senderId, mediaKey);
      return true;
    }
    if (!session.isGroupCall ||
        session.isTerminal ||
        mediaKey.callId != session.callId ||
        !_mediaEncryptionRequired ||
        _isGroupCoordinator) {
      return false;
    }
    if (senderId != session.peerId) {
      // Koordinator degisimi signaling akisi ile anahtar zarfini farkli
      // siralarda teslim edebilir. Anahtar, ancak sunucu yeni koordinatoru
      // bildirdikten sonra tekrar ele alinmak uzere sinirli tutulur.
      _stageIncomingMediaKey(senderId, mediaKey);
      return false;
    }
    final current = _mediaKey;
    if (current != null) {
      // Eski kusak yeniden oynatilamaz. Ayni kusak yalniz birebir ayni
      // anahtarsa idempotenttir; farkli anahtar key-substitution girisimidir.
      if (mediaKey.epoch < current.epoch) return false;
      if (mediaKey.epoch == current.epoch) {
        if (mediaKey == current) return true;
        _reportCallFailure(
          'media-key-conflict',
          StateError('Different media key for the same epoch'),
          StackTrace.current,
        );
        await _finish(CallState.failed, notifyPeer: true);
        return false;
      }
    }
    try {
      if (current == null) {
        await groupMedia.enableMediaEncryption(mediaKey);
      } else {
        await groupMedia.rotateMediaKey(mediaKey);
      }
    } catch (error, stackTrace) {
      _reportCallFailure('apply-incoming-media-key', error, stackTrace);
      _mediaEncryptionActive = false;
      await _finish(CallState.failed, notifyPeer: true);
      return false;
    }
    _mediaKey = mediaKey;
    _mediaEncryptionActive = true;
    if (!_mediaKeyReady.isCompleted) _mediaKeyReady.complete();
    return true;
  }

  String _pendingMediaKeyId(String callId, String senderId) =>
      '$callId\u0000$senderId';

  void _stageIncomingMediaKey(String senderId, CallMediaKey mediaKey) {
    final now = DateTime.now();
    _pendingMediaKeys.removeWhere(
      (_, pending) => now.difference(pending.receivedAt) > _pendingMediaKeyTtl,
    );
    if (_pendingMediaKeys.length >= _pendingMediaKeyLimit) {
      final oldest = _pendingMediaKeys.entries.reduce(
        (a, b) => a.value.receivedAt.isBefore(b.value.receivedAt) ? a : b,
      );
      _pendingMediaKeys.remove(oldest.key);
    }
    _pendingMediaKeys[_pendingMediaKeyId(
      mediaKey.callId,
      senderId,
    )] = _PendingCallMediaKey(
      senderId: senderId,
      mediaKey: mediaKey,
      receivedAt: now,
    );
  }

  _PendingCallMediaKey? _takePendingMediaKey(String callId, String senderId) =>
      _pendingMediaKeys.remove(_pendingMediaKeyId(callId, senderId));

  void _dropPendingMediaKeysForCall(String callId) {
    _pendingMediaKeys.removeWhere(
      (_, pending) => pending.mediaKey.callId == callId,
    );
  }

  final GroupCallPrivacyPreparation? _preparePrivateGroupCall;
  final MissedCallLifecycle? _missedCalls;

  /// Engellenen kisinin aramasi calmaz, cevapsiz olarak da kaydedilmez ve
  /// arayana RINGING/BUSY gonderilmez; arayan icin cagri cevapsiz kalir.
  /// Senkron: arada bekleme olursa ayni anda gelen ICE adaylari kaybolur.
  final bool Function(String userId)? _isBlocked;
  final Duration ringTimeout;

  /// Aranan tarafin calma suresine eklenen pay. Arayanin zaman asimi ve
  /// HANGUP'i once gelsin; iki taraf ayni anda dusup ikisi de "Basarisiz"
  /// yazmasin, aranan 61. saniyede cevaplayip olu bir aramaya baglanmasin.
  final Duration incomingRingGrace;
  final Duration reconnectTimeout;
  final Duration terminalVisibility;
  final Duration mediaKeyTimeout;
  final _sessions = StreamController<CallSession?>.broadcast();
  final _secondarySessions = StreamController<CallSession?>.broadcast();
  final _openRequests = StreamController<void>.broadcast();
  bool _hasPendingOpenRequest = false;
  final Map<String, Completer<void>> _controlAcks = {};
  final Map<String, DateTime> _busyCalls = {};
  final AsyncOperationTracker _operations;
  final List<IceCandidateSignal> _pendingIce = [];
  final Random _random = Random.secure();
  late final StreamSubscription<SignalMessage> _signalSubscription;
  late final StreamSubscription<MediaConnectionState> _mediaSubscription;
  StreamSubscription<NativeCallAction>? _nativeSubscription;
  StreamSubscription<GroupPeerState>? _groupMediaSubscription;
  CallSession? _current;
  CallSession? _secondary;
  String? _pendingOffer;
  String? _secondaryOffer;
  Timer? _ringTimer;
  Timer? _offerResponseTimer;
  String? _confirmedOfferId;
  static const _responseWindow = Duration(seconds: 45);
  Timer? _reconnectTimer;
  Timer? _terminalTimer;
  Future<void>? _finishingCall;
  bool get _terminating => _finishingCall != null;
  Future<String>? _directMediaSetup;
  String? _speakerDefaultedCallId;

  /// Oturumdan once (ya da baska bir callId icin) gelen son native rota
  /// olayi; oturum kurulunca uygulanir.
  (String, bool)? _earlyNativeSpeaker;

  /// CallKit karari, Dart'in arama oturumundan ONCE gelebilir.
  ///
  /// VoIP push ile uyanan aramada telefon hemen caliyor, ama `sdp_offer`
  /// hala sifreli kuyrukta: oturum ancak baglanip kuyruk bosalinca olusuyor
  /// (sahada 4 saniye olculdu). Kullanici o aralikta kabul ya da reddet
  /// derse eylem eski kodda SESSIZCE dusuyordu — CallKit aramayi kurulmus
  /// sayiyor, Dart hicbir sey yapmiyor, arayan taraf RINGING'de kaliyordu.
  (NativeCallActionType, DateTime, String)? _earlyNativeDecision;
  final _cancelledOffers = <(String, String), DateTime>{};
  static const earlyNativeDecisionWindow = Duration(seconds: 45);
  bool _isGroupCoordinator = false;
  String? _currentGroupRoutingToken;
  final Map<String, String> _pendingGroupOffers = {};
  final Map<String, List<IceCandidateSignal>> _pendingGroupIce = {};
  final Set<String> _joinedGroupPeers = {};
  final Set<String> _offeredGroupPeers = {};
  Future<void> _groupSignalTail = Future<void>.value();
  Completer<void> _mediaKeyReady = Completer<void>();
  bool _groupMediaReady = false;
  bool _disposed = false;
  Future<void>? _disposeTask;

  /// Signaling akisindaki hatalari sahipli async sinirina yonlendirir.
  ///
  /// Broadcast stream'e `addError` ile basilan hatalar, `onError` vermeyen bir
  /// dinleyicide islenmemis sayilip root zone'a kaciyor ve orada olumcul
  /// isaretli crash raporu uretiyordu. Buradan gecince ayni hata gizlilik
  /// guvenli teshis sinirinda, olumcul olmayan kayit olarak toplaniyor.
  /// Cagri hatasini teshis sinirina bildirir.
  ///
  /// Bu bloklar kullaniciya dogru davraniyordu (cagri `failed` durumuna
  /// geciyor, karsi taraf bilgilendiriliyor) ama HATANIN KENDISI kayboluyordu.
  /// Sahadan "arama basarisiz" raporu geldiginde nedeni bulunacak hicbir iz
  /// kalmiyordu. Davranis degismez; yalnizca iz birakilir.
  void _reportCallFailure(String stage, Object error, StackTrace stackTrace) {
    if (_disposed || _operations.isClosed) return;
    _operations.run(
      'call-manager.$stage',
      Future<void>.error(error, stackTrace),
    );
  }

  void _reportSignalStreamFailure(Object error, StackTrace stackTrace) {
    if (_disposed || _operations.isClosed) return;
    _operations.run(
      'call-manager.signal-stream',
      Future<void>.error(error, stackTrace),
    );
  }

  Stream<CallSession?> get sessions async* {
    yield _current;
    yield* _sessions.stream;
  }

  Stream<CallSession?> get secondarySessions async* {
    yield _secondary;
    yield* _secondarySessions.stream;
  }

  Stream<void> get openRequests async* {
    if (_hasPendingOpenRequest) {
      _hasPendingOpenRequest = false;
      yield null;
    }
    yield* _openRequests.stream;
  }

  CallSession? get currentSession => _current;
  CallSession? get secondarySession => _secondary;

  MediaEngine get media => _media;
  GroupMediaEngine? get groupMedia => _groupMedia;

  Future<bool> initiateCall({
    required String peerId,
    required String peerName,
    required CallType callType,
  }) async {
    final setupClock = Stopwatch()..start();
    _trace('outgoing start video=${callType == CallType.video}');
    final finishing = _finishingCall;
    if (finishing != null) {
      await finishing;
      _trace('outgoing prior-call-closed ms=${setupClock.elapsedMilliseconds}');
    }
    if (_disposed) return false;
    final userId = _requireUserId();
    if (_hasLiveCall) return false;
    var session = CallSession(
      callId: _newId(),
      peerId: peerId,
      peerName: peerName,
      callType: callType,
      direction: CallDirection.outgoing,
      state: CallState.initiating,
      createdAt: DateTime.now(),
    );
    _setSession(session);
    var stage = 'native-registration';
    // Start independent signaling readiness and ICE config fetch alongside
    // local contact lookup + CallKit registration. Each parallel leg records
    // its completion time as soon as it finishes, errors are captured so an
    // early native rejection never leaks an unhandled async error, and
    // neither media capture nor SDP offer starts until reportOutgoing succeeds.
    final connectFuture = _signaling
        .ensureConnected(timeout: const Duration(seconds: 8))
        .then<({bool ok, Object? error, StackTrace? stack})>(
          (ok) {
            if (_isLiveSession(session.callId)) {
              _trace(
                'outgoing signaling-ready ok=$ok '
                'ms=${setupClock.elapsedMilliseconds}',
              );
            }
            return (ok: ok, error: null, stack: null);
          },
          onError: (Object error, StackTrace stack) {
            if (_isLiveSession(session.callId)) {
              _trace(
                'outgoing signaling-failed '
                'ms=${setupClock.elapsedMilliseconds}',
              );
            }
            return (ok: false, error: error, stack: stack);
          },
        );
    final iceFuture = _iceServers
        .fetch()
        .then<
          ({List<IceServerConfig>? servers, Object? error, StackTrace? stack})
        >(
          (servers) {
            if (_isLiveSession(session.callId)) {
              _trace(
                'outgoing ice-ready servers=${servers.length} '
                'ms=${setupClock.elapsedMilliseconds}',
              );
            }
            return (servers: servers, error: null, stack: null);
          },
          onError: (Object error, StackTrace stack) {
            if (_isLiveSession(session.callId)) {
              _trace(
                'outgoing ice-failed '
                'ms=${setupClock.elapsedMilliseconds}',
              );
            }
            return (servers: null, error: error, stack: stack);
          },
        );
    try {
      final deviceName = await _deviceCallName?.call(peerId);
      if (!_isLiveSession(session.callId)) return false;
      if (_deviceCallName != null) {
        _trace('outgoing contact-ready ms=${setupClock.elapsedMilliseconds}');
      }
      if (deviceName != null) {
        session = session.copyWith(
          peerName: deviceName,
          hasDeviceContactName: true,
        );
        _setSession(session);
      }
      await _nativeCalls?.reportOutgoing(session);
      if (!_isLiveSession(session.callId)) return false;
      _trace('outgoing native-ready ms=${setupClock.elapsedMilliseconds}');
      stage = 'signaling-readiness';
      final connectResult = await connectFuture;
      if (connectResult.error != null) {
        Error.throwWithStackTrace(connectResult.error!, connectResult.stack!);
      }
      if (!connectResult.ok) {
        throw StateError('Signaling connection is unavailable');
      }
      if (!_isLiveSession(session.callId)) return false;
      stage = 'ice-configuration';
      final iceResult = await iceFuture;
      if (iceResult.error != null) {
        Error.throwWithStackTrace(iceResult.error!, iceResult.stack!);
      }
      final servers = iceResult.servers!;
      if (!_isLiveSession(session.callId)) return false;
      stage = 'media-offer';
      final setup = _directMediaSetup = _media.createOffer(
        video: callType == CallType.video,
        iceServers: servers,
        onIceCandidate: (candidate, mid, line) => _sendIce(
          userId: userId,
          peerId: peerId,
          candidate: candidate,
          sdpMid: mid,
          sdpMLineIndex: line,
        ),
      );
      final offer = await setup;
      if (!_isLiveSession(session.callId)) return false;
      _directMediaSetup = null;
      _trace('outgoing offer-ready ms=${setupClock.elapsedMilliseconds}');
      stage = 'offer-send';
      final sent = await _signaling.send(
        SdpOfferSignal(
          senderId: userId,
          recipientId: peerId,
          timestamp: DateTime.now(),
          sdp: offer,
          callType: callType.name.toUpperCase(),
          callId: session.callId,
          offerRef: incomingDirectCallLogId(userId, session.callId),
        ),
      );
      if (!_isLiveSession(session.callId)) return false;
      if (!sent) throw StateError('SDP offer could not be delivered');
      _trace('outgoing offer-sent ms=${setupClock.elapsedMilliseconds}');
      if (_current?.state == CallState.initiating) {
        _setSession(session.copyWith(state: CallState.ringing));
        _startRingTimeout();
        _awaitOfferResponse(session.callId);
      }
      return true;
    } catch (error, stackTrace) {
      if (!_isLiveSession(session.callId)) return false;
      _reportCallFailure('initiate-call.$stage', error, stackTrace);
      await _finish(CallState.failed, notifyPeer: false);
      return false;
    }
  }

  Future<bool> initiateGroupCall({
    required String groupId,
    required String groupName,
    required List<String> peerIds,
    required CallType callType,
  }) async {
    final finishing = _finishingCall;
    if (finishing != null) await finishing;
    if (_disposed) return false;
    final groupMedia = _groupMedia;
    final userId = _requireUserId();
    if (_hasLiveCall || groupMedia == null) return false;
    final recipients = peerIds.where((id) => id != userId).toSet().toList();
    if (recipients.isEmpty ||
        recipients.length + 1 > maxGroupCallParticipants) {
      return false;
    }
    _isGroupCoordinator = true;
    _resetGroupSetup();
    _mediaKey = null;
    _mediaEncryptionActive = false;
    _mediaEncryptionRequired = false;
    final session = CallSession(
      callId: _newId(),
      peerId: groupId,
      peerName: groupName,
      callType: callType,
      direction: CallDirection.outgoing,
      state: CallState.initiating,
      createdAt: DateTime.now(),
      isGroupCall: true,
      groupId: groupId,
      peerIds: recipients,
    );
    _setSession(session);
    try {
      await _nativeCalls?.reportOutgoing(session);
      // Privacy preparation sends encrypted control messages and needs a socket.
      if (!await _signaling.ensureConnected(
        timeout: const Duration(seconds: 8),
      )) {
        throw StateError('Signaling connection is unavailable');
      }
      final routingToken = _preparePrivateGroupCall == null
          ? await groupRoutingToken(groupId)
          : await _preparePrivateGroupCall(
              groupId: groupId,
              groupName: groupName,
              peerIds: [...recipients, userId],
            );
      if (!_isCurrentGroupCall(session.callId)) return false;
      _currentGroupRoutingToken = routingToken;
      if (!await _signaling.ensureConnected(
        timeout: const Duration(seconds: 8),
      )) {
        throw StateError('Signaling connection is unavailable');
      }
      await groupMedia.initialize(
        video: callType == CallType.video,
        iceServers: await _iceServers.fetch(),
      );
      if (!_isCurrentGroupCall(session.callId)) {
        if (_current?.callId == session.callId) await groupMedia.close();
        return false;
      }
      // Medya anahtari baglantilar kurulmadan once hazir olmali; sonra
      // acilirsa ilk frame'ler sifresiz giderdi. Platform destegi yoksa
      // veya anahtar bir aliciya ulasmazsa frame sifrelemesi kapali kalir;
      // mesh medyasi yine DTLS-SRTP ile uctan uca sifrelidir.
      final mediaKey = await _prepareMediaEncryption(
        groupMedia: groupMedia,
        callId: session.callId,
        recipients: recipients,
      );
      _mediaEncryptionRequired = mediaKey != null;
      if (!_isCurrentGroupCall(session.callId)) return false;
      _groupMediaReady = true;
      var allSent = true;
      for (final peerId in recipients) {
        final sent = await _signaling.send(
          GroupCallInviteSignal(
            senderId: userId,
            recipientId: peerId,
            timestamp: DateTime.now(),
            groupId: routingToken,
            callType: callType.name.toUpperCase(),
            callId: session.callId,
            // The target already appears in recipientId and the coordinator in
            // senderId. Repeating the full social graph here only leaks data.
            participants: const [],
            mediaE2ee: mediaKey != null,
          ),
        );
        allSent = allSent && sent;
      }
      if (!allSent) throw StateError('One or more group invites failed');
      if (!_isCurrentGroupCall(session.callId)) return false;
      if (_current!.state == CallState.initiating) {
        _setSession(_current!.copyWith(state: CallState.ringing));
        _startRingTimeout();
      }
      return true;
    } catch (error, stackTrace) {
      if (!_isLiveSession(session.callId)) return false;
      _reportCallFailure('initiate-group-call', error, stackTrace);
      await _finish(CallState.failed, notifyPeer: true);
      return false;
    }
  }

  Future<bool>? _acceptingCall;
  Future<void>? _incomingNativeReport;

  Future<void> _reportIncomingSession(CallSession session) async {
    try {
      await _nativeCalls?.reportIncoming(session).timeout(ringTimeout);
    } catch (error, stack) {
      _reportCallFailure('report-incoming-call', error, stack);
      if (_isLiveSession(session.callId)) await _finish(CallState.failed);
    }
  }

  Future<bool> acceptCall() => _acceptCallOnce(fromNative: false);

  Future<bool> _acceptCallOnce({required bool fromNative}) {
    final pending = _acceptingCall;
    if (pending != null) return pending;
    final task = _acceptCall(fromNative: fromNative);
    _acceptingCall = task;
    return task.whenComplete(() => _acceptingCall = null);
  }

  Future<bool> _acceptCall({required bool fromNative}) async {
    final session = _current;
    if (session == null ||
        session.direction != CallDirection.incoming ||
        session.state != CallState.ringing) {
      return false;
    }
    try {
      await _incomingNativeReport;
      if (!_isLiveSession(session.callId)) return false;
      if (!fromNative) await _nativeCalls?.answer(session.callId);
    } catch (error, stackTrace) {
      _reportCallFailure('answer-native-call', error, stackTrace);
      return false;
    }
    if (_current?.callId != session.callId || _current?.isTerminal == true) {
      return false;
    }
    if (session.isGroupCall) return _acceptGroupCall(session);
    final offer = _pendingOffer;
    if (offer == null) return false;
    final userId = _requireUserId();
    _ringTimer?.cancel();
    _missedCalls?.cancel(session.callId);
    _setSession(session.copyWith(state: CallState.connecting));
    _startRingTimeout();
    try {
      await _sendControl(session.peerId, 'ACCEPT', reliable: false);
      final servers = await _iceServers.fetch();
      if (!_isLiveSession(session.callId)) return false;
      final setup = _directMediaSetup = _media.acceptOffer(
        offerSdp: offer,
        video: session.callType == CallType.video,
        iceServers: servers,
        onIceCandidate: (candidate, mid, line) => _sendIce(
          userId: userId,
          peerId: session.peerId,
          candidate: candidate,
          sdpMid: mid,
          sdpMLineIndex: line,
        ),
      );
      final answer = await setup;
      if (!_isLiveSession(session.callId)) return false;
      _directMediaSetup = null;
      final sent = await _signaling.send(
        SdpAnswerSignal(
          senderId: userId,
          recipientId: session.peerId,
          timestamp: DateTime.now(),
          sdp: answer,
        ),
      );
      if (!_isLiveSession(session.callId)) return false;
      if (!sent) throw StateError('SDP answer could not be delivered');
      _pendingOffer = null;
      await _replayPendingIce();
      return true;
    } catch (error, stackTrace) {
      if (!_isLiveSession(session.callId)) return false;
      _reportCallFailure('accept-call', error, stackTrace);
      await _finish(CallState.failed, notifyPeer: true);
      return false;
    }
  }

  Future<bool> _acceptGroupCall(CallSession session) async {
    final groupMedia = _groupMedia;
    if (groupMedia == null) return false;
    _ringTimer?.cancel();
    _missedCalls?.cancel(session.callId);
    _setSession(session.copyWith(state: CallState.connecting));
    _startRingTimeout();
    try {
      if (!await _signaling.ensureConnected(
        timeout: const Duration(seconds: 8),
      )) {
        throw StateError('Signaling connection is unavailable');
      }
      await groupMedia.initialize(
        video: session.callType == CallType.video,
        iceServers: await _iceServers.fetch(),
      );
      if (!_isCurrentGroupCall(session.callId)) {
        if (_current?.callId == session.callId) await groupMedia.close();
        return false;
      }
      if (_lateJoining) {
        // Confirm local frame-crypto support before advertising it. No tracks
        // are published until the coordinator sends a fresh authenticated key.
        if (_mediaEncryptionRequired) {
          await groupMedia.enableMediaEncryption(
            CallMediaKey.generate(callId: session.callId),
          );
        }
        if (!await _signaling.send(
          GroupCallJoinRequestSignal(
            senderId: _requireUserId(),
            recipientId: session.peerId,
            timestamp: DateTime.now(),
            groupId: _currentGroupRoutingToken!,
            callId: session.callId,
            callType: session.callType.name.toUpperCase(),
            mediaE2ee: _mediaEncryptionRequired,
          ),
        ))
          throw StateError('Late join request could not be delivered');
      }
      if (_mediaEncryptionRequired && !_mediaEncryptionActive) {
        await _mediaKeyReady.future.timeout(mediaKeyTimeout);
      }
      if (!_isCurrentGroupCall(session.callId)) return false;
      // initialize closes the previous engine session, including its key ring.
      if (_mediaEncryptionRequired) {
        final key = _mediaKey;
        if (key == null) throw StateError('Required media key is unavailable');
        await groupMedia.enableMediaEncryption(key);
      }
      _groupMediaReady = true;
      final userId = _requireUserId();
      final capabilitySent =
          _lateJoining ||
          await _signaling.send(
            GroupCallJoinRequestSignal(
              senderId: userId,
              recipientId: session.peerId,
              timestamp: DateTime.now(),
              groupId: _currentGroupRoutingToken!,
              callId: session.callId,
              callType: session.callType.name.toUpperCase(),
              mediaE2ee: _mediaEncryptionActive,
            ),
          );
      if (!capabilitySent) {
        throw StateError('Media encryption capability could not be delivered');
      }
      await _sendControl(
        session.peerId,
        'ACCEPT',
        reliable: false,
        groupId: _currentGroupRoutingToken,
      );
      await _queueGroupSignal(() async {
        final offers = Map<String, String>.from(_pendingGroupOffers);
        _pendingGroupOffers.clear();
        for (final entry in offers.entries) {
          if (_current!.peerIds.contains(entry.key)) {
            await _acceptGroupPeerOffer(entry.key, entry.value);
          } else {
            _pendingGroupOffers[entry.key] = entry.value;
          }
        }
        for (final peer in _joinedGroupPeers.toList()) {
          if (userId.compareTo(peer) < 0) await _offerToGroupPeer(peer);
        }
      });
      return true;
    } catch (error, stackTrace) {
      _reportCallFailure('accept-group-call', error, stackTrace);
      await _finish(CallState.failed, notifyPeer: true);
      return false;
    }
  }

  Future<void> rejectCall() => _finish(CallState.rejected, action: 'REJECT');

  Future<void> endCall() => _finish(CallState.ended, action: 'HANGUP');

  Future<void> acceptSecondaryCall() async {
    final secondary = _secondary;
    final offer = _secondaryOffer;
    if (secondary == null || offer == null) return;
    await endCall();
    _secondary = null;
    _secondaryOffer = null;
    _secondarySessions.add(null);
    _pendingOffer = offer;
    _setSession(secondary);
    await acceptCall();
  }

  Future<void> rejectSecondaryCall() async {
    final secondary = _secondary;
    if (secondary == null) return;
    await _sendControl(
      secondary.peerId,
      'REJECT',
      reliable: true,
      offerRef: _directRef(secondary),
    );
    await _saveLog(secondary, CallState.rejected);
    _secondary = null;
    _secondaryOffer = null;
    _secondarySessions.add(null);
  }

  Future<void> toggleMute() async {
    final session = _current;
    if (session == null || session.isTerminal) return;
    final muted = !session.isMuted;
    if (session.isGroupCall) {
      await _groupMedia?.setMuted(muted);
    } else {
      await _media.setMuted(muted);
    }
    if (!_isLiveSession(session.callId)) return;
    _setSession(_current!.copyWith(isMuted: muted));
  }

  Future<void> toggleSpeaker() async {
    final session = _current;
    if (session == null || session.isTerminal) return;
    // `isSpeakerOn` gercek rotayi izler (native olaylar + basarili istekler);
    // hedef ondan hesaplanir.
    await _requestSpeaker(session.callId, !session.isSpeakerOn);
  }

  /// Ses rotasini ister; UI bayragi yalniz istek basarili olunca degisir.
  ///
  /// Telecom yonetimindeki cagrida rota Telecom'dandir; `AudioManager`
  /// istegi onun tarafindan ezilir. Native entegrasyon istegi ustlenmezse
  /// WebRTC yoluna dusulur.
  Future<void> _requestSpeaker(String callId, bool enabled) async {
    final session = _current;
    if (session == null || session.callId != callId || session.isTerminal) {
      return;
    }
    final handledNatively =
        await _nativeCalls?.setSpeaker(callId, enabled) ?? false;
    if (!_isLiveSession(callId)) return;
    if (!handledNatively) {
      if (session.isGroupCall) {
        await _groupMedia?.setSpeakerOn(enabled);
      } else {
        await _media.setSpeakerOn(enabled);
      }
    }
    final latest = _current;
    if (latest == null || latest.callId != callId || latest.isTerminal) return;
    _setSession(latest.copyWith(isSpeakerOn: enabled));
  }

  /// Goruntulu arama medya baglaninca bir kez hoparlore alinir.
  ///
  /// Onceden oturum `isSpeakerOn: true` ile aciliyordu ama Telecom'a istek
  /// gitmiyordu: ses ahizede, dugme "acik" gorunuyor, ilk dokunus "kapat"
  /// oluyordu (QA 2026-10-12 Bulgu 5). Istek native baglanti ACTIVE
  /// olduktan sonra gonderilir; Telecom ACTIVE'de varsayilan rotayi yeniden
  /// secebilir.
  void _routeVideoToSpeakerOnce(CallSession session, Future<void>? activation) {
    if (session.callType != CallType.video ||
        _speakerDefaultedCallId == session.callId) {
      return;
    }
    _speakerDefaultedCallId = session.callId;
    _track(() async {
      await activation;
      await _requestSpeaker(session.callId, true);
    }());
  }

  Future<void> toggleCamera() async {
    final session = _current;
    if (session == null ||
        session.isTerminal ||
        session.callType != CallType.video)
      return;
    final enabled = !session.isCameraEnabled;
    if (!session.isGroupCall) {
      final tools = videoTools;
      if (tools != null && !tools.canChange) return;
      if (!enabled && tools?.sharing == true) {
        await tools?.stopShare(resumeCamera: false);
        if (!_isLiveSession(session.callId)) return;
      }
    }
    if (session.isGroupCall) {
      await _groupMedia?.setCameraEnabled(enabled);
    } else {
      await _media.setCameraEnabled(enabled);
    }
    if (!_isLiveSession(session.callId)) return;
    _setSession(_current!.copyWith(isCameraEnabled: enabled));
    await _sendControl(
      session.peerId,
      enabled ? 'CAMERA_ON' : 'CAMERA_OFF',
      reliable: false,
      groupId: session.isGroupCall ? _currentGroupRoutingToken : null,
    );
  }

  Future<void> switchCamera() async {
    final session = _current;
    if (session == null ||
        session.isTerminal ||
        session.callType != CallType.video)
      return;
    if (session.isGroupCall) {
      await _groupMedia?.switchCamera();
    } else {
      await _media.switchCamera();
    }
    if (!_isLiveSession(session.callId)) return;
    _setSession(
      _current!.copyWith(isUsingFrontCamera: !session.isUsingFrontCamera),
    );
  }

  Duration? get currentDuration {
    final session = _current;
    if (session == null || session.isTerminal) return session?.duration;
    final start = session.startTime;
    return start == null ? null : DateTime.now().difference(start);
  }

  bool get _hasLiveCall => _current != null && !_current!.isTerminal;

  bool _isLiveSession(String callId) =>
      !_disposed && _current?.callId == callId && _current?.isTerminal == false;

  bool _isCurrentGroupCall(String callId) =>
      !_disposed &&
      !_terminating &&
      _current?.callId == callId &&
      _current?.isGroupCall == true &&
      _current?.isTerminal == false;

  void _resetGroupSetup() {
    _terminalTimer?.cancel();
    _pendingGroupOffers.clear();
    _pendingGroupIce.clear();
    _joinedGroupPeers.clear();
    _offeredGroupPeers.clear();
    _groupMediaReady = false;
    _mediaKeyReady = Completer<void>();
  }

  // Membership/key rotations and SDP must not race duplicate ACCEPT/join frames.
  Future<void> _queueGroupSignal(Future<void> Function() operation) {
    final callId = _current?.callId;
    final task = _groupSignalTail.then((_) async {
      if (_disposed || (callId != null && _current?.callId != callId)) return;
      try {
        await operation();
      } catch (error, stack) {
        _reportCallFailure('group-signal', error, stack);
        if (_current?.isGroupCall == true) {
          await _finish(CallState.failed, notifyPeer: true);
        }
      }
    });
    _groupSignalTail = task;
    _track(task);
    return task;
  }

  void _handleSignal(SignalMessage signal) {
    if (_disposed) return;
    final userId = _session.userId;
    if (userId == null) return;
    // Older servers send the ACK directly on the sender's authenticated
    // socket, without an explicit recipient.
    if (signal is CallControlAckSignal) {
      if (signal.senderId == 'server' &&
          (signal.recipientId.isEmpty || signal.recipientId == userId)) {
        _controlAcks.remove(signal.messageId)?.complete();
      }
      return;
    }
    if (signal.recipientId != userId && signal.recipientId != 'broadcast') {
      return;
    }
    switch (signal) {
      case SdpOfferSignal():
        if (_current?.isGroupCall == true) {
          _queueGroupSignal(() => _handleOffer(signal));
        } else {
          _track(_handleOffer(signal));
        }
      case SdpAnswerSignal():
        if (_current?.isGroupCall == true) {
          _queueGroupSignal(() => _handleAnswer(signal));
        } else {
          _track(_handleAnswer(signal));
        }
      case IceCandidateSignal():
        if (_current?.isGroupCall == true) {
          _queueGroupSignal(() => _handleIce(signal));
        } else {
          _track(_handleIce(signal));
        }
      case CallControlSignal():
        if (signal.groupId != null || _current?.isGroupCall == true) {
          _queueGroupSignal(() => _handleControl(signal));
        } else {
          _track(_handleControl(signal));
        }
      case GroupCallInviteSignal():
        _queueGroupSignal(() => _handleGroupInvite(signal));
      case GroupCallJoinRequestSignal():
        _queueGroupSignal(() => _handleGroupJoinRequest(signal));
      case GroupCallErrorSignal():
        _queueGroupSignal(() => _handleGroupError(signal));
      case GroupCallMemberJoinedSignal():
        _queueGroupSignal(() => _handleGroupMemberJoined(signal));
      case GroupCallMemberLeftSignal():
        _queueGroupSignal(() => _handleGroupMemberLeft(signal));
      case GroupCallCoordinatorChangedSignal():
        _queueGroupSignal(() => _handleCoordinatorChanged(signal));
      case GroupCallStatusResponseSignal():
        _queueGroupSignal(() => _handleGroupStatus(signal));
      default:
        break;
    }
  }

  /// Arama yolunun teshis izi. Kimlik, numara veya SDP ICERMEZ.
  static const _callTraceEnabled = bool.fromEnvironment(
    'SECURECHAT_VOIP_TRACE',
  );

  void _trace(String stage) {
    _onTrace?.call(stage);
    if (_callTraceEnabled) debugPrint('[call] $stage');
  }

  Future<void> _recordExpiredOffer(SdpOfferSignal offer, String ref) async {
    if (_isBlocked?.call(offer.senderId) == true ||
        _hasDirectCallWith(offer.senderId) ||
        !const {'VOICE', 'VIDEO'}.contains(offer.callType.toUpperCase()))
      return;
    final peerName = await _peerNameResolver(offer.senderId);
    if (_disposed || _hasDirectCallWith(offer.senderId)) return;
    await _callLogs.insertIfAbsent(
      CallLogEntity(
        id: ref,
        peerId: offer.senderId,
        peerName: peerName,
        callType: offer.callType.toUpperCase(),
        direction: 'INCOMING',
        status: 'MISSED',
        timestamp: offer.timestamp.millisecondsSinceEpoch,
        duration: 0,
      ),
    );
  }

  Future<void> _handleOffer(SdpOfferSignal signal) async {
    final offerClock = Stopwatch()..start();
    final finishing = _finishingCall;
    if (finishing != null) {
      await finishing;
      _trace('offer prior-call-closed ms=${offerClock.elapsedMilliseconds}');
    }
    if (_disposed) return;
    _trace('offer received ms=${offerClock.elapsedMilliseconds}');
    final ref = signal.offerRef;
    final now = DateTime.now();
    _cancelledOffers.removeWhere(
      (_, endedAt) => now.difference(endedAt) > const Duration(seconds: 60),
    );
    if (ref != null && _cancelledOffers.containsKey((signal.senderId, ref)))
      return;
    if (ref != null) {
      if (incomingDirectCallLogId(signal.senderId, signal.callId) != ref)
        return;
      final age = DeliveryClock.now().difference(signal.timestamp);
      if (age > const Duration(seconds: 60)) {
        if (age <= const Duration(days: 15))
          await _recordExpiredOffer(signal, ref);
        return;
      }
    }
    final current = _current;
    if (_hasDirectCallWith(signal.senderId)) {
      await _handleSamePeerOffer(current!, signal);
      return;
    }
    final isGroupPeer =
        current?.isGroupCall == true &&
        (current!.peerIds.contains(signal.senderId) ||
            (_groupMemberValidator != null &&
                await _groupMemberValidator(
                  current.groupId!,
                  signal.senderId,
                )));
    if (isGroupPeer) {
      if (!_isCurrentGroupCall(current.callId)) return;
      if (!_groupMediaReady || !current.peerIds.contains(signal.senderId)) {
        // SDP may overtake the coordinator's membership announcement.
        if (_pendingGroupOffers.length < maxGroupCallParticipants - 1) {
          _pendingGroupOffers[signal.senderId] = signal.sdp;
        }
      } else {
        await _acceptGroupPeerOffer(signal.senderId, signal.sdp);
      }
      return;
    }
    if (_isBlocked?.call(signal.senderId) == true) {
      await _dismissBlockedRing(ref);
      return;
    }
    final logId = incomingDirectCallLogId(signal.senderId, signal.callId);
    if (logId != null && await _callLogs.getById(logId) != null) return;
    final type = signal.callType.toUpperCase() == 'VIDEO'
        ? CallType.video
        : CallType.voice;
    final busyKey = sha256
        .convert(
          utf8.encode(
            jsonEncode([current?.callId, signal.senderId, signal.sdp]),
          ),
        )
        .toString();
    final deviceName = await _deviceCallName?.call(signal.senderId);
    final displayName = deviceName ?? await _peerNameResolver(signal.senderId);
    if (_disposed) return;
    final incoming = CallSession(
      callId: logId ?? (_hasLiveCall ? 'busy-$busyKey' : _newId()),
      peerId: signal.senderId,
      peerName: displayName,
      hasDeviceContactName: deviceName != null,
      callType: type,
      direction: CallDirection.incoming,
      state: CallState.ringing,
      createdAt: signal.timestamp,
    );
    final closing = _finishingCall;
    if (closing != null) {
      await closing;
      if (_disposed ||
          (logId != null && await _callLogs.getById(logId) != null))
        return;
    }
    if (ref != null && _cancelledOffers.containsKey((signal.senderId, ref)))
      return;
    // A call can start while looking up the caller's name or history.
    if (_hasDirectCallWith(signal.senderId)) {
      await _handleSamePeerOffer(_current!, signal);
      return;
    }
    if (_hasLiveCall) {
      try {
        await _sendControl(
          signal.senderId,
          'BUSY',
          reliable: false,
          offerRef: ref,
        );
      } catch (error, stack) {
        _reportCallFailure('busy-control', error, stack);
      } finally {
        await _recordBusyCall(incoming, 'direct:$busyKey');
      }
      return;
    }
    _pendingOffer = signal.sdp;
    _pendingIce.clear();
    _setSession(incoming);
    _trace('reporting ring to the system ms=${offerClock.elapsedMilliseconds}');
    _incomingNativeReport = _reportIncomingSession(incoming);
    await _incomingNativeReport;
    if (!_isLiveSession(incoming.callId)) return;
    _trace('ring reported ms=${offerClock.elapsedMilliseconds}');
    _missedCalls?.start(incoming);
    final ringingSent = await _sendControl(
      signal.senderId,
      'RINGING',
      reliable: false,
      offerRef: ref,
    );
    if (!_isLiveSession(incoming.callId)) return;
    _trace('RINGING sent ok=$ringingSent ms=${offerClock.elapsedMilliseconds}');
    _applyEarlyNativeDecision(incoming);
    _startRingTimeout();
  }

  bool _hasDirectCallWith(String peerId) =>
      _hasLiveCall && !_current!.isGroupCall && _current!.peerId == peerId;

  Future<void> _handleSamePeerOffer(
    CallSession current,
    SdpOfferSignal signal,
  ) async {
    final ref = signal.offerRef;
    if (ref == null) return;
    if (current.direction == CallDirection.incoming) {
      if (current.callId == ref && current.state == CallState.ringing) {
        await _incomingNativeReport;
        if (_isLiveSession(ref) && _current?.state == CallState.ringing) {
          await _sendControl(
            signal.senderId,
            'RINGING',
            reliable: false,
            offerRef: ref,
          );
        }
      }
      return;
    }
    if (!_awaitingDirectAnswer(current) ||
        _isBlocked?.call(signal.senderId) == true)
      return;
    // A replay from a completed incoming call must not interrupt a new dial.
    if (await _callLogs.getById(ref) != null ||
        !_isLiveSession(current.callId) ||
        !_awaitingDirectAnswer(_current!) ||
        _cancelledOffers.containsKey((signal.senderId, ref)))
      return;

    _rememberCancelledOffer(signal.senderId, ref);
    // Each caller created its own offer. End both references so a late offer,
    // push or terminal control cannot ring again or terminate the next call.
    await Future.wait<void>([
      _finish(CallState.busy, action: 'BUSY'),
      _sendControl(
        signal.senderId,
        'BUSY',
        reliable: true,
        offerRef: ref,
      ).then<void>((_) {}),
      _dismissBlockedRing(ref),
    ]);
  }

  bool _awaitingDirectAnswer(CallSession session) =>
      session.state == CallState.initiating ||
      session.state == CallState.ringing;

  Future<void> _dismissBlockedRing([String? ref]) async {
    try {
      await _nativeCalls?.dismissPendingIncoming(callId: ref);
    } catch (error, stack) {
      _reportCallFailure('blocked-dismiss', error, stack);
    }
  }

  Future<void> _recordBusyCall(CallSession incoming, String key) async {
    final now = DateTime.now();
    _busyCalls.removeWhere(
      (_, time) => now.difference(time) > const Duration(minutes: 2),
    );
    if (_busyCalls.containsKey(key)) return;
    if (_busyCalls.length >= 128) _busyCalls.remove(_busyCalls.keys.first);
    // Claim before awaiting storage so retransmissions cannot double-notify.
    _busyCalls[key] = now;
    try {
      await _saveLog(incoming, CallState.busy);
      await _missedCalls?.triggerNow(incoming.copyWith(state: CallState.busy));
    } catch (error, stack) {
      _busyCalls.remove(key);
      // A failed notification is unrelated to the active media session.
      _reportCallFailure('busy-notification', error, stack);
    }
  }

  Future<void> _handleAnswer(SdpAnswerSignal signal) async {
    final session = _current;
    if (session?.isTerminal == true) return;
    if (session?.isGroupCall == true) {
      if (!_isCurrentGroupCall(session!.callId) ||
          !session.peerIds.contains(signal.senderId))
        return;
      try {
        await _groupMedia?.applyAnswer(
          peerId: signal.senderId,
          answerSdp: signal.sdp,
        );
        await _replayGroupIce(signal.senderId);
      } catch (error, stack) {
        _reportCallFailure('group-answer', error, stack);
        await _finish(CallState.failed, notifyPeer: true);
      }
      return;
    }
    if (session == null ||
        session.peerId != signal.senderId ||
        session.direction != CallDirection.outgoing) {
      return;
    }
    _confirmOffer(session.callId);
    try {
      if (_awaitingDirectAnswer(session)) {
        _setSession(session.copyWith(state: CallState.connecting));
        _startRingTimeout();
      }
      await _media.applyAnswer(signal.sdp);
      await _replayPendingIce();
    } catch (error, stackTrace) {
      if (!_isLiveSession(session.callId)) return;
      _reportCallFailure('handle-answer', error, stackTrace);
      await _finish(CallState.failed, notifyPeer: true);
    }
  }

  Future<void> _handleIce(IceCandidateSignal signal) async {
    final session = _current;
    if (session == null || session.isTerminal) return;
    if (session.isGroupCall) {
      if (!_isCurrentGroupCall(session.callId)) return;
      try {
        await _groupMedia?.addIceCandidate(
          peerId: signal.senderId,
          candidate: signal.candidate,
          sdpMid: signal.sdpMid,
          sdpMLineIndex: signal.sdpMLineIndex,
        );
      } catch (_) {
        if (_pendingGroupIce.length < maxGroupCallParticipants - 1 ||
            _pendingGroupIce.containsKey(signal.senderId)) {
          final pending = _pendingGroupIce.putIfAbsent(
            signal.senderId,
            () => [],
          );
          if (pending.length < 64) pending.add(signal);
        }
      }
      return;
    }
    if (session.peerId != signal.senderId) return;
    if (session.state == CallState.ringing &&
        session.direction == CallDirection.incoming) {
      _pendingIce.add(signal);
      return;
    }
    try {
      await _media.addIceCandidate(
        candidate: signal.candidate,
        sdpMid: signal.sdpMid,
        sdpMLineIndex: signal.sdpMLineIndex,
      );
    } catch (_) {
      _pendingIce.add(signal);
    }
  }

  Future<void> _replayPendingIce() async {
    final buffered = List<IceCandidateSignal>.from(_pendingIce);
    _pendingIce.clear();
    for (final signal in buffered) {
      try {
        await _media.addIceCandidate(
          candidate: signal.candidate,
          sdpMid: signal.sdpMid,
          sdpMLineIndex: signal.sdpMLineIndex,
        );
      } catch (_) {
        _pendingIce.add(signal);
      }
    }
  }

  void _rememberCancelledOffer(String peerId, String ref) {
    final key = (peerId, ref);
    _cancelledOffers.remove(key);
    if (_cancelledOffers.length >= 128) {
      _cancelledOffers.remove(_cancelledOffers.keys.first);
    }
    _cancelledOffers[key] = DateTime.now();
  }

  Future<void> _handleControl(CallControlSignal signal) async {
    final session = _current;
    final ref = signal.offerRef;
    if (signal.groupId == null &&
        ref != null &&
        RegExp(r'^offer-[0-9a-f]{64}$').hasMatch(ref) &&
        const {
          'HANGUP',
          'REJECT',
          'BUSY',
        }.contains(signal.action.toUpperCase())) {
      _rememberCancelledOffer(signal.senderId, ref);
      if (session != null &&
          !session.isTerminal &&
          _directRef(session) != ref) {
        await _dismissBlockedRing(ref);
      }
    }
    if (session == null || session.isTerminal) {
      // VoIP push telefonu caldirmis ama `sdp_offer` henuz kuyruktan
      // cekilmedigi icin oturum yok. Arayan bu arada kapatirsa eski kodda
      // mesaj dusuyordu ve CallKit arama kimse bitirmedigi icin calmaya
      // devam ediyordu. Oturum olmadan calan tek sey push aramasi olabilir.
      switch (signal.action.toUpperCase()) {
        case 'HANGUP' || 'REJECT' || 'BUSY':
          if (signal.offerRef == null ||
              _earlyNativeDecision?.$3 == signal.offerRef)
            _earlyNativeDecision = null;
          await _dismissBlockedRing(signal.offerRef);
        default:
          break;
      }
      return;
    }
    if (session.isGroupCall) {
      if (!_isCurrentGroupCall(session.callId)) return;
      if (signal.groupId == null ||
          signal.groupId != _currentGroupRoutingToken) {
        return;
      }
      switch (signal.action.toUpperCase()) {
        case 'ACCEPT':
          if (_isGroupCoordinator &&
              !_mediaEncryptionRequired &&
              session.peerIds.contains(signal.senderId)) {
            await _connectNewGroupMember(signal.senderId);
          }
        case 'REJECT' || 'BUSY':
          await _removeGroupPeer(signal.senderId);
        case 'HANGUP':
          if (signal.senderId == 'server') {
            await _finish(CallState.ended, notifyPeer: false);
          } else {
            await _removeGroupPeer(signal.senderId);
          }
        case 'CAMERA_OFF' || 'CAMERA_ON' || 'RINGING':
          break;
      }
      return;
    }
    if (signal.groupId != null ||
        session.peerId != signal.senderId ||
        (signal.offerRef != null && signal.offerRef != _directRef(session)))
      return;
    switch (signal.action.toUpperCase()) {
      case 'ACCEPT':
        _confirmOffer(session.callId);
        if (_awaitingDirectAnswer(session)) {
          _setSession(session.copyWith(state: CallState.connecting));
          _startRingTimeout();
        }
      case 'REJECT':
        await _finish(CallState.rejected, notifyPeer: false);
      case 'BUSY':
        await _finish(CallState.busy, notifyPeer: false);
      case 'HANGUP':
        await _finish(CallState.ended, notifyPeer: false);
      case 'CAMERA_OFF':
        _setSession(session.copyWith(isRemoteCameraEnabled: false));
      case 'CAMERA_ON':
        _setSession(session.copyWith(isRemoteCameraEnabled: true));
      case 'RINGING':
        _confirmOffer(session.callId);
    }
  }

  Future<void> _handleGroupInvite(GroupCallInviteSignal signal) async {
    final finishing = _finishingCall;
    if (finishing != null) await finishing;
    if (_disposed) return;
    // Group cleanup is token-scoped on the server. A stale invite for our
    // active room must never remove us from that room.
    if (_currentGroupRoutingToken == signal.groupId && _hasLiveCall) return;
    if (_isBlocked?.call(signal.senderId) == true) {
      await _dismissBlockedRing();
      return;
    }
    final localGroupId = await _groupLocalIdResolver(signal.groupId);
    if (localGroupId == null ||
        localGroupId.isEmpty ||
        (_groupMemberValidator != null &&
            !await _groupMemberValidator(localGroupId, signal.senderId))) {
      await _sendControl(
        'server',
        'HANGUP',
        reliable: false,
        groupId: signal.groupId,
      );
      return;
    }
    if (_hasLiveCall) {
      try {
        await _sendControl(
          signal.senderId,
          'BUSY',
          reliable: false,
          groupId: signal.groupId,
        );
        await _sendControl(
          'server',
          'HANGUP',
          reliable: false,
          groupId: signal.groupId,
        );
      } catch (error, stack) {
        _reportCallFailure('busy-control', error, stack);
      }
      try {
        await _recordBusyCall(
          CallSession(
            callId: signal.callId,
            peerId: signal.senderId,
            peerName: await _peerNameResolver(localGroupId),
            callType: signal.callType.toUpperCase() == 'VIDEO'
                ? CallType.video
                : CallType.voice,
            direction: CallDirection.incoming,
            state: CallState.busy,
            createdAt: DateTime.now(),
            isGroupCall: true,
            groupId: localGroupId,
          ),
          'group:${signal.groupId}:${signal.callId}',
        );
      } catch (error, stack) {
        _reportCallFailure('busy-notification', error, stack);
      }
      return;
    }
    final userId = _requireUserId();
    _isGroupCoordinator = false;
    _resetGroupSetup();
    _mediaKey = null;
    _mediaEncryptionActive = false;
    _mediaEncryptionRequired = signal.mediaE2ee;
    _currentGroupRoutingToken = signal.groupId;
    _pendingGroupOffers.clear();
    _pendingGroupIce.clear();
    final session = CallSession(
      callId: signal.callId,
      peerId: signal.senderId,
      peerName: await _peerNameResolver(localGroupId),
      callType: signal.callType.toUpperCase() == 'VIDEO'
          ? CallType.video
          : CallType.voice,
      direction: CallDirection.incoming,
      state: CallState.ringing,
      createdAt: DateTime.now(),
      isGroupCall: true,
      groupId: localGroupId,
      peerIds:
          {signal.senderId, ...signal.participants.where((id) => id != userId)}
              .where((id) => id.isNotEmpty && id != userId)
              .take(maxGroupCallParticipants - 1)
              .toList(),
    );
    _setSession(session);
    if (_lateJoining) _dropPendingMediaKeysForCall(signal.callId);
    final pending = _takePendingMediaKey(signal.callId, signal.senderId);
    if (_mediaEncryptionRequired && pending != null) {
      await _applyIncomingMediaKey(
        senderId: pending.senderId,
        payload: pending.mediaKey.encode(),
      );
      if (_current?.isTerminal == true) return;
    } else if (!_mediaEncryptionRequired) {
      _dropPendingMediaKeysForCall(signal.callId);
    }
    _incomingNativeReport = _reportIncomingSession(session);
    await _incomingNativeReport;
    if (!_isLiveSession(session.callId)) return;
    _missedCalls?.start(session);
    _startRingTimeout();
    _applyEarlyNativeDecision(session);
  }

  Future<void> _handleGroupError(GroupCallErrorSignal signal) async {
    final session = _current;
    if (session == null ||
        !_isCurrentGroupCall(session.callId) ||
        signal.senderId != 'server' ||
        signal.groupId != _currentGroupRoutingToken ||
        signal.callId != session.callId)
      return;
    _reportCallFailure(
      'group-rejected',
      StateError('Server rejected the group call'),
      StackTrace.current,
    );
    await _finish(CallState.failed, notifyPeer: true);
  }

  Future<void> _handleGroupJoinRequest(
    GroupCallJoinRequestSignal signal,
  ) async {
    final session = _current;
    if (session == null ||
        !_isCurrentGroupCall(session.callId) ||
        !_isGroupCoordinator ||
        signal.groupId != _currentGroupRoutingToken ||
        signal.callId != session.callId ||
        signal.callType.toUpperCase() != session.callType.name.toUpperCase())
      return;
    if (_groupMemberValidator != null &&
        !await _groupMemberValidator(session.groupId!, signal.senderId))
      return;
    if (!session.peerIds.contains(signal.senderId)) {
      if (_groupMemberValidator == null ||
          session.peerIds.length >= maxGroupCallParticipants - 1)
        return;
      _setSession(
        session.copyWith(peerIds: [...session.peerIds, signal.senderId]),
      );
    }
    if (_mediaEncryptionRequired && !signal.mediaE2ee) {
      throw StateError('Joining peer cannot decrypt required group media');
    }
    await _connectNewGroupMember(signal.senderId);
  }

  Future<void> _connectNewGroupMember(String memberId) async {
    final session = _current;
    final userId = _requireUserId();
    if (session == null ||
        !_isCurrentGroupCall(session.callId) ||
        _groupMedia == null ||
        !_joinedGroupPeers.add(memberId))
      return;
    if (!await _rotateMediaKey(session.peerIds)) {
      throw StateError('Group membership media key rotation failed');
    }
    // Announce both directions even when the older peer is still negotiating.
    // Each pair uses a stable offerer to avoid simultaneous SDP offers.
    for (final peerId in _joinedGroupPeers.toList()) {
      if (peerId == memberId) continue;
      for (final pair in [(memberId, peerId), (peerId, memberId)]) {
        if (!await _signaling.send(
          GroupCallMemberJoinedSignal(
            senderId: userId,
            recipientId: pair.$1,
            timestamp: DateTime.now(),
            groupCallId: session.callId,
            joinedMemberId: pair.$2,
          ),
        ))
          throw StateError('Group membership announcement failed');
      }
    }
    await _offerToGroupPeer(memberId);
  }

  Future<void> _handleGroupMemberJoined(
    GroupCallMemberJoinedSignal signal,
  ) async {
    final session = _current;
    if (session == null ||
        !session.isGroupCall ||
        !_isCurrentGroupCall(session.callId) ||
        _isGroupCoordinator ||
        signal.senderId != session.peerId ||
        session.callId != signal.groupCallId ||
        signal.joinedMemberId == _session.userId) {
      return;
    }
    if (!session.peerIds.contains(signal.joinedMemberId)) {
      if (session.peerIds.length >= maxGroupCallParticipants - 1) return;
      _setSession(
        session.copyWith(peerIds: [...session.peerIds, signal.joinedMemberId]),
      );
    }
    if (!_joinedGroupPeers.add(signal.joinedMemberId)) return;
    if (!_groupMediaReady) return;
    final pending = _pendingGroupOffers.remove(signal.joinedMemberId);
    if (pending != null) {
      await _acceptGroupPeerOffer(signal.joinedMemberId, pending);
    } else if (_requireUserId().compareTo(signal.joinedMemberId) < 0) {
      await _offerToGroupPeer(signal.joinedMemberId);
    }
  }

  Future<void> _offerToGroupPeer(String peerId) async {
    final groupMedia = _groupMedia;
    final session = _current;
    final userId = _requireUserId();
    if (groupMedia == null ||
        session == null ||
        !_isCurrentGroupCall(session.callId) ||
        !_groupMediaReady ||
        !_offeredGroupPeers.add(peerId))
      return;
    final offer = await groupMedia.createOffer(
      peerId: peerId,
      onIceCandidate: (candidate, mid, line) => _sendIce(
        userId: userId,
        peerId: peerId,
        candidate: candidate,
        sdpMid: mid,
        sdpMLineIndex: line,
      ),
    );
    final sent = await _signaling.send(
      SdpOfferSignal(
        senderId: userId,
        recipientId: peerId,
        timestamp: DateTime.now(),
        sdp: offer,
        callType: session.callType.name.toUpperCase(),
      ),
    );
    if (!sent) throw StateError('Group SDP offer could not be delivered');
    await _replayGroupIce(peerId);
  }

  Future<void> _acceptGroupPeerOffer(String peerId, String offerSdp) async {
    final groupMedia = _groupMedia;
    final session = _current;
    final userId = _requireUserId();
    if (groupMedia == null || session == null || !session.isGroupCall) return;
    _offeredGroupPeers.add(peerId);
    final answer = await groupMedia.acceptOffer(
      peerId: peerId,
      offerSdp: offerSdp,
      onIceCandidate: (candidate, mid, line) => _sendIce(
        userId: userId,
        peerId: peerId,
        candidate: candidate,
        sdpMid: mid,
        sdpMLineIndex: line,
      ),
    );
    final sent = await _signaling.send(
      SdpAnswerSignal(
        senderId: userId,
        recipientId: peerId,
        timestamp: DateTime.now(),
        sdp: answer,
      ),
    );
    if (!sent) throw StateError('Group SDP answer could not be delivered');
    await _replayGroupIce(peerId);
  }

  Future<void> _replayGroupIce(String peerId) async {
    final buffered = _pendingGroupIce.remove(peerId) ?? const [];
    for (final signal in buffered) {
      try {
        await _groupMedia?.addIceCandidate(
          peerId: peerId,
          candidate: signal.candidate,
          sdpMid: signal.sdpMid,
          sdpMLineIndex: signal.sdpMLineIndex,
        );
      } catch (_) {
        _pendingGroupIce.putIfAbsent(peerId, () => []).add(signal);
      }
    }
  }

  Future<void> _handleGroupMemberLeft(GroupCallMemberLeftSignal signal) async {
    final session = _current;
    if (session == null ||
        !session.isGroupCall ||
        session.callId != signal.groupCallId ||
        signal.groupId != _currentGroupRoutingToken) {
      return;
    }
    await _removeGroupPeer(signal.leftMemberId);
  }

  Future<void> _removeGroupPeer(String peerId) async {
    final session = _current;
    if (session == null ||
        !session.isGroupCall ||
        !session.peerIds.contains(peerId))
      return;
    _joinedGroupPeers.remove(peerId);
    _offeredGroupPeers.remove(peerId);
    await _groupMedia?.removePeer(peerId);
    _pendingGroupOffers.remove(peerId);
    _pendingGroupIce.remove(peerId);
    final peers = session.peerIds.where((id) => id != peerId).toList();
    final connected = session.connectedPeerIds
        .where((id) => id != peerId)
        .toList();
    _setSession(session.copyWith(peerIds: peers, connectedPeerIds: connected));
    if (peers.isEmpty) {
      await _finish(CallState.ended, notifyPeer: false);
      return;
    }
    // Yalniz koordinator kusak uretebilir. Dagitim eksik kalirsa ayrilan uye
    // eski anahtari bildigi icin cagri o anahtarla devam edemez.
    if (_isGroupCoordinator && !await _rotateMediaKey(peers)) {
      _reportCallFailure(
        'rotate-after-leave',
        StateError('Media key rotation failed after a member left'),
        StackTrace.current,
      );
      await _finish(CallState.failed, notifyPeer: true);
    }
  }

  Future<void> _handleCoordinatorChanged(
    GroupCallCoordinatorChangedSignal signal,
  ) async {
    final session = _current;
    if (session == null ||
        !session.isGroupCall ||
        session.callId != signal.groupCallId ||
        signal.groupId != _currentGroupRoutingToken) {
      return;
    }
    _isGroupCoordinator = signal.newCoordinatorId == _session.userId;
    final peers = session.peerIds
        .where((id) => id != signal.previousCoordinatorId)
        .toList();
    _setSession(
      session.copyWith(
        peerId: signal.newCoordinatorId,
        peerName: await _peerNameResolver(session.groupId!),
        peerIds: peers,
      ),
    );
    if (_isGroupCoordinator) {
      if (!await _rotateMediaKey(peers)) {
        _reportCallFailure(
          'rotate-after-coordinator-change',
          StateError('Media key rotation failed after coordinator change'),
          StackTrace.current,
        );
        await _finish(CallState.failed, notifyPeer: true);
      }
      return;
    }
    final pending = _takePendingMediaKey(
      session.callId,
      signal.newCoordinatorId,
    );
    if (pending != null) {
      await _applyIncomingMediaKey(
        senderId: pending.senderId,
        payload: pending.mediaKey.encode(),
      );
    }
  }

  void _handleGroupPeerState(GroupPeerState update) {
    final session = _current;
    if (session == null ||
        !session.isGroupCall ||
        session.isTerminal ||
        _terminating)
      return;
    final connected = session.connectedPeerIds.toSet();
    switch (update.state) {
      case MediaConnectionState.connected:
        connected.add(update.peerId);
      case MediaConnectionState.failed || MediaConnectionState.closed:
        connected.remove(update.peerId);
      case MediaConnectionState.newConnection ||
          MediaConnectionState.connecting ||
          MediaConnectionState.disconnected:
        break;
    }
    final mediaConnected = update.state == MediaConnectionState.connected;
    if (mediaConnected) {
      _ringTimer?.cancel();
      if (session.state != CallState.active) {
        final operation = _nativeCalls?.setActive(session.callId);
        if (operation != null) _track(operation);
        _routeVideoToSpeakerOnce(session, operation);
      }
    }
    _setSession(
      session.copyWith(
        connectedPeerIds: connected.toList(),
        state: mediaConnected ? CallState.active : session.state,
        startTime: mediaConnected
            ? session.startTime ?? DateTime.now()
            : session.startTime,
      ),
    );
  }

  Future<void> _handleGroupStatus(GroupCallStatusResponseSignal signal) async {
    if (signal.senderId != 'server' || signal.recipientId != _session.userId)
      return;
    final pending = _statusRequests[signal.groupId];
    if (pending != null && !pending.isCompleted) pending.complete(signal);
    final session = _current;
    if (session == null ||
        !session.isGroupCall ||
        signal.groupId != _currentGroupRoutingToken) {
      return;
    }
    if (!signal.isActive) {
      await _finish(CallState.ended, notifyPeer: false);
    }
  }

  void _handleMediaState(MediaConnectionState state) {
    if (_disposed) return;
    final session = _current;
    if (session == null || session.isTerminal) return;
    switch (state) {
      case MediaConnectionState.connected:
        _ringTimer?.cancel();
        _reconnectTimer?.cancel();
        _setSession(
          session.copyWith(
            state: CallState.active,
            startTime: session.startTime ?? DateTime.now(),
          ),
        );
        final operation = _nativeCalls?.setActive(session.callId);
        if (operation != null) _track(operation);
        _routeVideoToSpeakerOnce(session, operation);
      case MediaConnectionState.disconnected:
        if (session.state == CallState.active) {
          _setSession(session.copyWith(state: CallState.reconnecting));
          _reconnectTimer?.cancel();
          _reconnectTimer = Timer(reconnectTimeout, () {
            _reportCallFailure(
              'reconnect-timeout',
              TimeoutException('Media did not reconnect', reconnectTimeout),
              StackTrace.current,
            );
            _track(_finish(CallState.failed, notifyPeer: true));
          });
        }
      case MediaConnectionState.failed:
        _reportCallFailure(
          'media-failed',
          StateError('Media connection failed'),
          StackTrace.current,
        );
        _track(_finish(CallState.failed, notifyPeer: true));
      case MediaConnectionState.closed:
        if (!_terminating) {
          _track(_finish(CallState.ended, notifyPeer: false));
        }
      case MediaConnectionState.newConnection:
      case MediaConnectionState.connecting:
        break;
    }
  }

  Future<void> _finish(
    CallState finalState, {
    String? action,
    bool notifyPeer = true,
  }) async {
    final finishing = _finishingCall;
    if (finishing != null) return finishing;
    final session = _current;
    if (session == null || session.isTerminal) return;

    final done = Completer<void>();
    _finishingCall = done.future;
    _groupMediaReady = false;
    if (!_mediaKeyReady.isCompleted) _mediaKeyReady.complete();
    _dropPendingMediaKeysForCall(session.callId);
    _mediaKey = null;
    _mediaEncryptionActive = false;
    _mediaEncryptionRequired = false;
    _offerResponseTimer?.cancel();
    _ringTimer?.cancel();
    _reconnectTimer?.cancel();
    _pendingOffer = null;
    _pendingIce.clear();

    final now = DateTime.now();
    final duration = session.startTime == null
        ? Duration.zero
        : now.difference(session.startTime!);
    _setSession(session.copyWith(state: finalState, duration: duration));
    if (session.isGroupCall) {
      _recentlyLeftGroupCalls
        ..removeWhere(
          (_, leftAt) => now.difference(leftAt) >= recentlyLeftWindow,
        )
        ..[session.callId] = now;
    }
    final missed =
        session.direction == CallDirection.incoming &&
        session.state == CallState.ringing &&
        finalState != CallState.rejected &&
        finalState != CallState.busy;
    if (!missed) _missedCalls?.cancel(session.callId);
    final rejectedHere =
        action == 'REJECT' && isUnansweredIncomingCall(session);
    final nativeEndReason = missed
        ? NativeCallEndReason.missed
        : rejectedHere
        ? NativeCallEndReason.rejected
        : NativeCallEndReason.local;

    // Start local teardown and reliable delivery in the same turn. Redial
    // waits for both so an old retry or media cleanup cannot hit the next call.
    try {
      await Future.wait<void>([
        if (session.isGroupCall)
          Future.sync(() => _groupMedia?.close())
        else
          _closeDirectMedia(),
        Future.sync(
          () => _nativeCalls?.end(session.callId, reason: nativeEndReason),
        ),
        if (notifyPeer)
          _notifyCallEnded(
            session,
            finalState,
            action,
            _currentGroupRoutingToken,
          ),
        if (missed) Future.sync(() => _missedCalls?.triggerNow(session)),
        Future.sync(() => _saveLog(session, finalState, duration: duration)),
      ]);
    } catch (error, stack) {
      _reportCallFailure('end-call', error, stack);
    } finally {
      _finishingCall = null;
      done.complete();
      if (!_disposed && _current?.callId == session.callId) {
        _terminalTimer?.cancel();
        _terminalTimer = Timer(terminalVisibility, () {
          _current = null;
          _currentGroupRoutingToken = null;
          _sessions.add(null);
        });
      }
    }
  }

  Future<void> _closeDirectMedia() async {
    final setup = _directMediaSetup;
    _directMediaSetup = null;
    if (setup != null) {
      // A setup in flight can still acquire the microphone after a tap.
      try {
        await setup;
      } catch (_) {
        // Release any resources acquired before setup failed.
      }
    }
    await _media.close();
  }

  Future<void> _notifyCallEnded(
    CallSession session,
    CallState finalState,
    String? action,
    String? routingToken,
  ) async {
    if (session.isGroupCall) {
      // Sunucu bildirimi ONCE ve beklemeden: kalan uyelere "arama bitti"
      // yayinini sunucu yapar. Onceden uye basina guvenilir gonderimlerin
      // ACK'leri bekleniyordu; sunucu bu sure boyunca aramayi aktif
      // bildiriyor ve "Katil" bandi gorunuyordu (QA 2026-10-12 Bulgu 8/9).
      await _sendControl(
        'server',
        'HANGUP',
        reliable: false,
        groupId: routingToken,
      );
      await Future.wait([
        for (final peerId in session.peerIds)
          _sendControl(
            peerId,
            action ?? 'HANGUP',
            reliable: true,
            groupId: routingToken,
          ),
      ]);
    } else {
      await _sendControl(
        session.peerId,
        action ?? 'HANGUP',
        reliable: true,
        offerRef: _directRef(session),
      );
      if (session.direction == CallDirection.outgoing &&
          session.state == CallState.ringing &&
          (finalState == CallState.noAnswer || finalState == CallState.ended)) {
        await _sendMissedCall(session);
      }
    }
  }

  Future<void> _saveLog(
    CallSession session,
    CallState finalState, {
    Duration duration = Duration.zero,
  }) {
    final status = switch (finalState) {
      CallState.rejected => 'REJECTED',
      CallState.failed => 'FAILED',
      CallState.busy => 'BUSY',
      CallState.noAnswer => 'MISSED',
      CallState.ended when duration > Duration.zero => 'ANSWERED',
      // Cevaplanip hic baglanamayan arama cevapsiz degildir.
      CallState.ended when _wasAnswered(session) => 'FAILED',
      CallState.ended => 'MISSED',
      _ => duration > Duration.zero ? 'ANSWERED' : 'MISSED',
    };
    return _callLogs.insert(
      CallLogEntity(
        id: session.callId,
        peerId: session.peerId,
        peerName: session.peerName,
        callType: session.callType.name.toUpperCase(),
        direction: session.direction.name.toUpperCase(),
        status: status,
        timestamp: (session.createdAt ?? session.startTime ?? DateTime.now())
            .millisecondsSinceEpoch,
        duration: duration.inMilliseconds,
        groupId: session.isGroupCall ? session.groupId : null,
      ),
    );
  }

  Future<void> _sendMissedCall(CallSession session) async {
    try {
      final sent = await _signaling
          .send(
            MissedCallSignal(
              senderId: _requireUserId(),
              recipientId: session.peerId,
              timestamp: session.createdAt ?? DateTime.now(),
              callId: session.callId,
              callType: session.callType.name.toUpperCase(),
            ),
          )
          .timeout(const Duration(seconds: 5));
      if (!sent) throw StateError('Missed call could not be sent');
    } catch (error, stack) {
      _reportCallFailure('send-missed-call', error, stack);
    }
  }

  /// Cagri calma asamasini gecmis mi (cevaplanmis ya da baglaniyor).
  static bool _wasAnswered(CallSession session) => switch (session.state) {
    CallState.connecting || CallState.active || CallState.reconnecting => true,
    _ => false,
  };

  Future<void> _sendIce({
    required String userId,
    required String peerId,
    required String candidate,
    required String? sdpMid,
    required int sdpMLineIndex,
  }) async {
    await _signaling.send(
      IceCandidateSignal(
        senderId: userId,
        recipientId: peerId,
        timestamp: DateTime.now(),
        candidate: candidate,
        sdpMid: sdpMid,
        sdpMLineIndex: sdpMLineIndex,
      ),
    );
  }

  String? _directRef(CallSession? session) {
    if (session == null || session.isGroupCall) return null;
    if (session.direction == CallDirection.outgoing) {
      return incomingDirectCallLogId(_session.userId ?? '', session.callId);
    }
    return session.callId.startsWith('offer-') ? session.callId : null;
  }

  Future<bool> _sendControl(
    String peerId,
    String action, {
    required bool reliable,
    String? groupId,
    String? offerRef,
  }) async {
    final userId = _session.userId;
    if (userId == null) return false;
    final messageId = reliable ? _newId() : null;
    final signal = CallControlSignal(
      senderId: userId,
      recipientId: peerId,
      timestamp: DateTime.now(),
      action: action,
      messageId: messageId,
      groupId: groupId,
      offerRef: groupId == null
          ? offerRef ??
                (_current?.peerId == peerId ? _directRef(_current) : null)
          : null,
    );
    if (!reliable) return _signaling.send(signal);
    final ack = Completer<void>();
    _controlAcks[messageId!] = ack;
    try {
      for (var attempt = 0; attempt < 3; attempt++) {
        if (await _signaling.send(signal)) {
          try {
            await ack.future.timeout(const Duration(milliseconds: 650));
            return true;
          } on TimeoutException {
            // Retry using the same message id so the server can de-duplicate it.
          }
        }
        if (attempt < 2) {
          await _signaling.ensureConnected(timeout: const Duration(seconds: 2));
          if (ack.isCompleted) {
            await ack.future;
            return true;
          }
        }
      }
      return false;
    } finally {
      _controlAcks.remove(messageId);
    }
  }

  // A stale peer capability can leave a sealed offer completely unanswered.
  // Never downgrade to plaintext. A confirmed ring keeps its full deadline.
  void _awaitOfferResponse(String callId) {
    final transport = _signaling;
    if (transport is! EncryptedOfferStatus ||
        (transport as EncryptedOfferStatus).lastEncryptedOfferId != callId ||
        _confirmedOfferId == callId ||
        ringTimeout <= _responseWindow)
      return;
    _offerResponseTimer?.cancel();
    _offerResponseTimer = Timer(_responseWindow, () {
      if (_disposed ||
          _current?.callId != callId ||
          _current?.state != CallState.ringing ||
          _confirmedOfferId == callId)
        return;
      _track(_finish(CallState.failed, action: 'HANGUP'));
    });
  }

  void _confirmOffer(String callId) {
    _confirmedOfferId = callId;
    _offerResponseTimer?.cancel();
  }

  void _startRingTimeout() {
    _ringTimer?.cancel();
    final session = _current;
    final incomingRing =
        session != null &&
        session.direction == CallDirection.incoming &&
        session.state == CallState.ringing;
    _ringTimer = Timer(
      incomingRing ? ringTimeout + incomingRingGrace : ringTimeout,
      () => _track(_onRingTimeout()),
    );
  }

  /// Calma ya da baglanma suresi doldu.
  ///
  /// Hala caliyorsa kimse cevaplamamistir: hata degil, `noAnswer` (kayitta
  /// "Cevapsiz"). Cevaplanmis ama baglanamamissa gercek bir hatadir ve
  /// nedeni raporlanir.
  Future<void> _onRingTimeout() async {
    final session = _current;
    if (session == null || session.isTerminal) return;
    if (session.state == CallState.ringing ||
        session.state == CallState.initiating) {
      await _finish(CallState.noAnswer, action: 'HANGUP');
      return;
    }
    _reportCallFailure(
      'connect-timeout',
      TimeoutException('Call did not connect', ringTimeout),
      StackTrace.current,
    );
    await _finish(CallState.failed, notifyPeer: true);
  }

  void _setSession(CallSession session) {
    if (_current?.callId != session.callId) {
      _terminalTimer?.cancel();
    }
    final early = _earlyNativeSpeaker;
    if (early != null && early.$1 == session.callId) {
      _earlyNativeSpeaker = null;
      if (!session.isTerminal)
        session = session.copyWith(isSpeakerOn: early.$2);
    }
    _current = session;
    _sessions.add(session);
  }

  /// Oturum olusmadan verilmis CallKit kararini uygular.
  ///
  /// Pencere disinda kalan karar atilir; yoksa eski bir reddetme, dakikalar
  /// sonra gelen baska bir aramayi dusururdu.
  void _applyEarlyNativeDecision(CallSession session) {
    final decision = _earlyNativeDecision;
    if (decision == null ||
        (decision.$3.startsWith('offer-') && decision.$3 != session.callId))
      return;
    _earlyNativeDecision = null;
    if (DateTime.now().difference(decision.$2) > earlyNativeDecisionWindow) {
      return;
    }
    if (session.isTerminal || _current?.callId != session.callId) return;
    switch (decision.$1) {
      case NativeCallActionType.answer:
        _requestCallOpen();
        _settleNativeAnswer(session.callId);
      case NativeCallActionType.end:
        _track(isUnansweredIncomingCall(session) ? rejectCall() : endCall());
      default:
        break;
    }
  }

  /// CallKit kabul eylemi, baglanti kurulana kadar tamamlanmamis durur
  /// (Apple'in PushKit rehberi). Sonucu buradan bildirilir: kuruldu ise
  /// eylem tamamlanir, kurulamadiysa arama "basarisiz" olarak kapatilir.
  /// Bildirilmezse arayan tarafta calma surer, iOS'ta ekran takilir.
  void _settleNativeAnswer(String callId) {
    _trace('system answer action');
    _track(
      _acceptCallOnce(fromNative: true).then((accepted) async {
        _trace('accept finished; accepted=$accepted');
        final native = _nativeCalls;
        if (native == null) return;
        if (accepted) {
          await native.confirmAnswered(callId);
        } else {
          await native.reportFailed(callId);
        }
      }),
    );
  }

  void _handleNativeAction(NativeCallAction action) {
    if (_disposed) return;
    if (action.type == NativeCallActionType.wake) return;
    final session = _current;
    if (session == null || session.callId != action.callId) {
      // Rota olayi oturumdan once gelebilir; kaybolursa UI yanlis kalir.
      if (action.type == NativeCallActionType.speakerOn ||
          action.type == NativeCallActionType.speakerOff) {
        _earlyNativeSpeaker = (
          action.callId,
          action.type == NativeCallActionType.speakerOn,
        );
      }
      // Kullanici push bildirimi henuz terfi etmeden bildirime dokunduysa
      // sohbet listesini gostermeden hemen arama ekranina gecilir.
      if (action.type == NativeCallActionType.open &&
          (session == null ||
              session.isTerminal ||
              action.callId.startsWith('push:') ||
              action.callId.startsWith('offer-'))) {
        _requestCallOpen();
      }
      // Kabul/reddet kimlige gore eslenemez: push tarafindaki arama kimligi
      // yerel uretiliyor ve Dart'in kimligiyle ayni degil. Karar bu yuzden
      // kisa bir pencerede saklanir ve ilk gelen arama oturumuna uygulanir.
      if ((session == null ||
              session.isTerminal ||
              action.callId.startsWith('offer-')) &&
          (action.type == NativeCallActionType.answer ||
              action.type == NativeCallActionType.end)) {
        _earlyNativeDecision = (action.type, DateTime.now(), action.callId);
        if (action.type == NativeCallActionType.answer) _requestCallOpen();
      }
      return;
    }
    if (session.isTerminal) return;
    switch (action.type) {
      case NativeCallActionType.answer:
        _requestCallOpen();
        _settleNativeAnswer(action.callId);
      case NativeCallActionType.end:
        // Sistem bildirimindeki "Reddet" ve aktif cagridaki "Kapat" ayni
        // native aksiyona dusuyor. Henuz kabul edilmemis GELEN bir cagriyi
        // kapatmak "reddetme"dir: arayan taraf "mesgul/reddedildi" ile
        // "gorusme bitti" ayrimini yapabilmeli.
        _track(isUnansweredIncomingCall(session) ? rejectCall() : endCall());
      case NativeCallActionType.mute:
        if (!session.isMuted) _track(toggleMute());
      case NativeCallActionType.unmute:
        if (session.isMuted) _track(toggleMute());
      case NativeCallActionType.speakerOn:
        if (!session.isSpeakerOn) {
          _setSession(session.copyWith(isSpeakerOn: true));
        }
      case NativeCallActionType.speakerOff:
        if (session.isSpeakerOn) {
          _setSession(session.copyWith(isSpeakerOn: false));
        }
      case NativeCallActionType.open:
        _requestCallOpen();
      case NativeCallActionType.wake:
        break;
    }
  }

  String _requireUserId() {
    final value = _session.userId;
    if (value == null || value.isEmpty) {
      throw StateError('A logged-in user is required for calls');
    }
    return value;
  }

  String _newId() {
    final now = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    final random = List.generate(
      4,
      (_) => _random.nextInt(0x100000000).toRadixString(16).padLeft(8, '0'),
    ).join();
    return '$now-$random';
  }

  Future<void> dispose() {
    final active = _disposeTask;
    if (active != null) return active;
    _disposed = true;
    final operation = _dispose();
    _disposeTask = operation;
    return operation;
  }

  Future<void> _dispose() async {
    for (final request in _statusRequests.values) {
      if (!request.isCompleted) request.complete(null);
    }
    _statusRequests.clear();
    if (!_mediaKeyReady.isCompleted) _mediaKeyReady.complete();
    _offerResponseTimer?.cancel();
    _ringTimer?.cancel();
    _reconnectTimer?.cancel();
    _terminalTimer?.cancel();
    await _signalSubscription.cancel();
    await _mediaSubscription.cancel();
    await _nativeSubscription?.cancel();
    await _groupMediaSubscription?.cancel();
    for (final ack in _controlAcks.values) {
      if (!ack.isCompleted) {
        ack.completeError(StateError('Call manager disposed'));
      }
    }
    _controlAcks.clear();
    _pendingMediaKeys.clear();
    _mediaKey = null;
    _mediaEncryptionActive = false;
    _mediaEncryptionRequired = false;
    _currentGroupRoutingToken = null;
    await _finishingCall;
    await _operations.close();
    await _media.dispose();
    await _groupMedia?.dispose();
    await _missedCalls?.close();
    await _sessions.close();
    await _secondarySessions.close();
    await _openRequests.close();
  }

  void _track(Future<dynamic> operation) {
    if (!_operations.isClosed) {
      _operations.run('call-manager.callback', operation);
    }
  }

  void _requestCallOpen() {
    if (_openRequests.hasListener) {
      _openRequests.add(null);
    } else {
      _hasPendingOpenRequest = true;
    }
  }
}

extension DirectVideoControls on CallManager {
  DirectVideoTools? get videoTools {
    final current = media;
    return current is WebRtcMediaEngine ? current.videoTools : null;
  }
}
