import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/delivery_clock.dart';
import '../chat/private_chat_control.dart';
import '../core/signal_message.dart';
import '../crypto/incoming_delivery.dart';
import 'call_models.dart';
import '../services/async_operation_tracker.dart';
import '../services/crypto_service.dart';
import '../services/signaling_service.dart';
import '../storage/secure_chat_database.dart';
import 'peer_capabilities.dart';

/// Birebir aramanin SDP ve ICE sinyallerini uctan uca sifreler.
///
/// Onceden teklif, yanit ve adaylar sunucudan duz JSON olarak geciyordu.
/// Sunucu teklifteki DTLS parmak izini kendi parmak iziyle degistirip iki
/// taraf arasina girebilir, ses ve goruntuyu cozebilirdi. Sinyal artik Olm
/// ile sifrelenip `e2ee` alaninda tasinir; parmak izi yalniz karsi tarafin
/// cihazinda acilir. Sunucu bu alanlari okumaz, olduklari gibi iletir.
///
/// Karsi taraf [callSignalEncryptionCapability] bildirmediyse (eski surum)
/// sinyal duz gider. Bildirmis bir kisiden gelen duz sinyal reddedilir:
/// sunucu sifreli sinyali dusurup yerine duz sinyal koyamaz.
///
/// Grup aramasinda esler yonlendirme belirteciyle adreslenir ve bunlarin
/// yetenek kaydi yoktur; grup SDP'leri duz kalir. Grup medyasi zaten
/// cerceve duzeyinde ayrica sifrelidir.
class EncryptedCallSignaling implements SignalingService, EncryptedOfferStatus {
  @override
  String? get lastEncryptedOfferId => _lastEncryptedOfferId;
  String? _lastEncryptedOfferId;

  EncryptedCallSignaling({
    required SignalingService inner,
    required CryptoService crypto,
    required CryptoStateDao cryptoState,
    AsyncOperationFailureHandler? onFailure,
  }) : _inner = inner,
       _crypto = crypto,
       _capabilities = PeerCapabilities(cryptoState),
       _onFailure = onFailure;

  static const _prefix = 'CALLSIG:v1:';

  final SignalingService _inner;
  final CryptoService _crypto;
  final PeerCapabilities _capabilities;
  final AsyncOperationFailureHandler? _onFailure;

  StreamController<SignalMessage>? _incoming;
  StreamSubscription<SignalMessage>? _subscription;
  Future<void> _tail = Future<void>.value();

  /// Gelen sinyaller sirasi korunarak tek tek islenir: ICE adayi tekliften
  /// once arama yoneticisine ulasmamali.
  @override
  Stream<SignalMessage> get incoming {
    final existing = _incoming;
    if (existing != null) return existing.stream;
    late final StreamController<SignalMessage> controller;
    controller = StreamController<SignalMessage>.broadcast(
      onListen: () {
        _subscription ??= _inner.incoming.listen(
          (signal) {
            _tail = _tail.then((_) => _pump(signal, controller));
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!controller.isClosed) controller.addError(error, stackTrace);
          },
        );
      },
    );
    _incoming = controller;
    return controller.stream;
  }

  /// Arama sinyali yolunun teshis izi. Kimlik, SDP ya da zarf ICERMEZ:
  /// yalniz asama adi ve dusurme gerekcesi.
  static const _traceEnabled = bool.fromEnvironment('SECURECHAT_VOIP_TRACE');

  static void _trace(String stage) {
    if (_traceEnabled) debugPrint('[call-e2ee] $stage');
  }

  /// Sirayi koruyan kuyrugun TEK adimi ve hic FIRLAMAZ.
  ///
  /// `_tail = _tail.then(...)` zinciri bir kez hatali bir gelecege
  /// donusurse sonraki butun sinyaller sessizce islenmez: bir tek bozuk
  /// zarf ya da depo hatasi arama yolunu kalici olarak oldurur. Ayrica tek
  /// bir cozme islemi suresiz beklerse arkasindaki HANGUP de bekler, bu
  /// yuzden adim sinirli surelidir. Sira BOZULMAZ: ICE adayi tekliften once
  /// gecmemeli, HANGUP de kendi tekliginin onune gecip telefonu yeniden
  /// caldirmamali.
  static const pumpTimeout = Duration(seconds: 10);

  Future<void> _pump(
    SignalMessage signal,
    StreamController<SignalMessage> controller,
  ) async {
    try {
      final opened = await _open(signal).timeout(pumpTimeout);
      if (opened == null) {
        _trace('dropped ${signal.runtimeType}');
        return;
      }
      if (!controller.isClosed) controller.add(opened);
    } catch (error, stackTrace) {
      _trace('pipeline failed on ${signal.runtimeType}: ${error.runtimeType}');
      // Raporlama da sinirli: sinirsiz beklerse arkasindaki HANGUP de
      // bekler ve kapatma gecikmesi raporlayicinin hizina baglanirdi.
      await _report(
        'call-signal.pipeline',
        error,
        stackTrace,
      ).timeout(pumpTimeout, onTimeout: () {});
    }
  }

  @override
  Future<bool> send(SignalMessage message) async {
    if (message is MissedCallSignal) {
      return sendPrivateChatControl(
        crypto: _crypto,
        signaling: _inner,
        control: message,
        silentPush: true,
      );
    }
    if (!_isCallSignal(message) ||
        !await _capabilities.allSupport({
          message.recipientId,
        }, callSignalEncryptionCapability)) {
      return _inner.send(message);
    }
    final String envelope;
    try {
      envelope = await _crypto.encryptDirect(
        recipientId: message.recipientId,
        plaintext: _prefix + jsonEncode(_payload(message)),
      );
    } catch (error, stackTrace) {
      // Sifrelenemeyen sinyal duz gonderilmez; arama yoneticisi gonderimi
      // basarisiz sayar.
      await _report('call-signal.encrypt', error, stackTrace);
      return false;
    }
    final sent = await _inner.send(_sealed(message, envelope));
    if (sent && message is SdpOfferSignal)
      _lastEncryptedOfferId = message.callId;
    return sent;
  }

  static bool _isCallSignal(SignalMessage signal) =>
      signal is SdpOfferSignal ||
      signal is SdpAnswerSignal ||
      signal is IceCandidateSignal;

  /// Frame encryption can start only after the recipient's key was sent.
  Future<bool> sendMediaKey({
    required String? senderId,
    required String recipientId,
    required String payload,
  }) async {
    if (senderId == null) return false;
    try {
      final envelope = await _crypto.encryptDirect(
        recipientId: recipientId,
        plaintext: payload,
      );
      return await _inner.send(
        EncryptedSignalMessage(
          senderId: senderId,
          recipientId: recipientId,
          timestamp: DateTime.now(),
          envelope: envelope,
          suppressPush: true,
        ),
      );
    } catch (_) {
      return false;
    }
  }

  static String? _envelopeOf(SignalMessage signal) => switch (signal) {
    SdpOfferSignal(:final e2ee) => e2ee,
    SdpAnswerSignal(:final e2ee) => e2ee,
    IceCandidateSignal(:final e2ee) => e2ee,
    _ => null,
  };

  /// Sinyal turu de sifreli icerige baglanir: sunucu bir yaniti teklif
  /// olarak ya da baska bir kisiye yonlendiremez.
  static Map<String, Object?> _payload(SignalMessage signal) =>
      switch (signal) {
        SdpOfferSignal(:final sdp, :final callId) => {
          'type': signal.type,
          'to': signal.recipientId,
          'sdp': sdp,
          if (callId != null) 'callId': callId,
        },
        SdpAnswerSignal(:final sdp) => {
          'type': signal.type,
          'to': signal.recipientId,
          'sdp': sdp,
        },
        IceCandidateSignal(
          :final candidate,
          :final sdpMid,
          :final sdpMLineIndex,
        ) =>
          {
            'type': signal.type,
            'to': signal.recipientId,
            'candidate': candidate,
            'sdpMid': sdpMid,
            'sdpMLineIndex': sdpMLineIndex,
          },
        _ => throw ArgumentError.value(signal.type, 'signal'),
      };

  static SignalMessage _sealed(SignalMessage signal, String envelope) =>
      switch (signal) {
        SdpOfferSignal() => SdpOfferSignal(
          senderId: signal.senderId,
          recipientId: signal.recipientId,
          timestamp: signal.timestamp,
          sdp: '',
          // Gelen aramayi gostermek icin gereken tek bilgi; icerik degil.
          callType: signal.callType,
          offerRef: signal.offerRef,
          e2ee: envelope,
        ),
        SdpAnswerSignal() => SdpAnswerSignal(
          senderId: signal.senderId,
          recipientId: signal.recipientId,
          timestamp: signal.timestamp,
          sdp: '',
          e2ee: envelope,
        ),
        IceCandidateSignal() => IceCandidateSignal(
          senderId: signal.senderId,
          recipientId: signal.recipientId,
          timestamp: signal.timestamp,
          candidate: '',
          sdpMLineIndex: 0,
          e2ee: envelope,
        ),
        _ => signal,
      };

  Future<SignalMessage?> _open(SignalMessage signal) async {
    if (!_isCallSignal(signal)) return signal;
    final envelope = _envelopeOf(signal);
    if (envelope == null || envelope.isEmpty) {
      // Sifreli sinyal gonderebilen kisiden duz sinyal gelmesi sunucunun
      // araya girmeye calistigini gosterir. Depo hatasi burada sinyali
      // DUSURMEZ: taklit sayilip atmak, gecici bir okuma hatasinda butun
      // aramalari oldururdu.
      final bool encrypts;
      try {
        encrypts = await _capabilities.allSupport({
          signal.senderId,
        }, callSignalEncryptionCapability);
      } catch (error, stackTrace) {
        // "Sifrelemeyi desteklemiyor" ile "destekleyip desteklemedigini
        // OKUYAMADIM" ayri seyler. Ikincisinde duz SDP'yi gecirmek,
        // sifreleme zorunlulugunu bir okuma hatasina baglayip kaldirirdi.
        // Bu TEK sinyal dusurulur; kuyruk calismaya devam eder.
        _trace('reject: capability lookup failed');
        await _report('call-signal.capability-lookup', error, stackTrace);
        return null;
      }
      if (encrypts) {
        _trace('reject: plaintext from an encrypting peer');
        await _report(
          'call-signal.plaintext-rejected',
          StateError('Plaintext call signal from an encrypting peer'),
          StackTrace.current,
        );
        return null;
      }
      return signal;
    }
    try {
      final peer = directDecryptionPeer(
        envelope: envelope,
        authenticatedSenderId: signal.senderId,
        localRecipientId: signal.recipientId,
      );
      final crypto = _crypto;
      final ref = signal is SdpOfferSignal ? signal.offerRef : null;
      final replayable =
          ref != null && RegExp(r'^offer-[0-9a-f]{64}$').hasMatch(ref);
      // Deliver authenticated stale offers to CallManager for an idempotent
      // missed-call entry. Never reopen arbitrarily old replay payloads.
      if (replayable &&
          DeliveryClock.now().difference(signal.timestamp) >
              const Duration(days: 15))
        return null;
      final plaintext = replayable && crypto is ResumableMessageCrypto
          ? await crypto.decryptDirect(
              senderId: peer,
              envelope: envelope,
              delivery: IncomingDelivery(
                token: ref,
                sender: signal.senderId,
                recipient: signal.recipientId,
                envelope: envelope,
                lifetime: const Duration(seconds: 60),
                retain: (body) => body.startsWith(_prefix),
              ),
            )
          : await crypto.decryptDirect(senderId: peer, envelope: envelope);
      if (!plaintext.startsWith(_prefix)) {
        throw const FormatException('Not a call signal');
      }
      final json = (jsonDecode(plaintext.substring(_prefix.length)) as Map)
          .cast<String, Object?>();
      if (json['type'] != signal.type || json['to'] != signal.recipientId) {
        throw const FormatException('Call signal binding mismatch');
      }
      if (ref != null &&
          incomingDirectCallLogId(signal.senderId, json['callId'] as String?) !=
              ref) {
        throw const FormatException('Invalid offer reference');
      }
      // Dogrulanmis sifreli sinyal yetenegi kanitlar; yanit ve adaylar da
      // sifreli gider.
      await _capabilities.recordOne(
        signal.senderId,
        callSignalEncryptionCapability,
      );
      return switch (signal) {
        SdpOfferSignal() => SdpOfferSignal(
          senderId: signal.senderId,
          recipientId: signal.recipientId,
          timestamp: signal.timestamp,
          sdp: json['sdp'] as String,
          callType: signal.callType,
          callId: json['callId'] as String?,
          offerRef: ref,
        ),
        SdpAnswerSignal() => SdpAnswerSignal(
          senderId: signal.senderId,
          recipientId: signal.recipientId,
          timestamp: signal.timestamp,
          sdp: json['sdp'] as String,
        ),
        IceCandidateSignal() => IceCandidateSignal(
          senderId: signal.senderId,
          recipientId: signal.recipientId,
          timestamp: signal.timestamp,
          candidate: json['candidate'] as String,
          sdpMid: json['sdpMid'] as String?,
          sdpMLineIndex: (json['sdpMLineIndex'] as num).toInt(),
        ),
        _ => _rejectUnexpected(signal),
      };
    } catch (error, stackTrace) {
      // Cozulemeyen ya da baglami tutmayan sinyal aramaya ulasmaz.
      _trace('reject: ${error.runtimeType}');
      await _report('call-signal.decrypt', error, stackTrace);
      if (error is SignalSessionUnusableException) {
        await _recoverSession(error.peerId, signal.recipientId);
      }
      return null;
    }
  }

  /// Oturum kullanilamaz durumdaysa karsi taraftan yeni bir oturum ister.
  ///
  /// Mesaj yolunda bu onarim var (`IncomingMessageHandler`): cozulemeyen bir
  /// zarf yeni oturum istegi tetikliyor ve konusma kendini toparliyor. Arama
  /// yolunda yoktu, bu yuzden oturum bir kez bozulunca mesajlar duzeliyor
  /// ama aramalar KALICI olarak oluyordu: teklif ve butun ICE adaylari
  /// sessizce dusuyor, Dart'ta arama oturumu hic olusmuyor ve arayana ne
  /// ACCEPT ne REJECT gidiyordu (2026-11-04 cihaz olcumu).
  ///
  /// Yerel oturumlar SILINMEZ: cerceve gec teslim edilmis, bozuk ya da
  /// silinmis eski bir oturuma ait olabilir ve silmek saglam konusmayi
  /// koparirdi. Yeni oturum var olanlarin yanina eklenir.
  Future<void> _recoverSession(String peerId, String localUserId) async {
    if (peerId.isEmpty || localUserId.isEmpty || peerId == localUserId) return;
    // Ayni anda dusen bir yigin ICE adayi karsinin tek kullanimlik
    // anahtarlarini tuketmesin.
    final now = DateTime.now();
    final last = _recoverySentAt[peerId];
    if (last != null && now.difference(last) < sessionRecoveryInterval) return;
    _recoverySentAt[peerId] = now;
    try {
      if (_crypto case final PeerSessionRecovery recovery) {
        if (!await recovery.openFreshSession(peerId)) {
          // Onceden burada sessiz `return` vardi. Onarimin KENDISININ
          // basarisiz oldugu durum (karsi tarafin bundle'i yok) kayitta hic
          // gorunmuyor, yalniz dusen sinyaller goruluyordu; teshis saatlerce
          // arama yolunda arandi (2026-11-04).
          _trace('session recovery failed: no fresh session');
          return;
        }
      }
      await sendPrivateChatControl(
        crypto: _crypto,
        signaling: _inner,
        control: SessionResetRequestSignal(
          senderId: localUserId,
          recipientId: peerId,
          timestamp: now,
          reason: 'undecryptable-call-signal',
        ),
      );
      _trace('session recovery requested');
    } catch (error, stackTrace) {
      await _report('call-signal.session-recovery', error, stackTrace);
    }
  }

  /// Ayni peer icin iki oturum onarimi arasindaki en kisa sure.
  static const sessionRecoveryInterval = Duration(minutes: 1);
  final _recoverySentAt = <String, DateTime>{};

  SignalMessage? _rejectUnexpected(SignalMessage signal) {
    _trace('reject: unexpected sealed type ${signal.runtimeType}');
    return null;
  }

  Future<void> _report(
    String operation,
    Object error,
    StackTrace stackTrace,
  ) async {
    try {
      // Raporlayici tur ve baglami kaydeder; SDP ya da anahtar yazilmaz.
      await _onFailure?.call(operation, error, stackTrace);
    } catch (_) {
      // Teshis hatasi sinyal akisini durdurmamali.
    }
  }

  @override
  Stream<SignalingStatus> get statuses => _inner.statuses;

  @override
  SignalingStatus get currentStatus => _inner.currentStatus;

  @override
  String? get currentUserId => _inner.currentUserId;

  @override
  Future<void> connect({
    required String userId,
    required String url,
    required String accessToken,
    AccessTokenProvider? tokenProvider,
    AccessTokenProvider? refreshToken,
  }) => _inner.connect(
    userId: userId,
    url: url,
    accessToken: accessToken,
    tokenProvider: tokenProvider,
    refreshToken: refreshToken,
  );

  @override
  Future<bool> ensureConnected({
    Duration timeout = const Duration(seconds: 8),
  }) => _inner.ensureConnected(timeout: timeout);

  @override
  Future<void> retryConnection() => _inner.retryConnection();

  @override
  Future<void> onNetworkChanged({required bool isAvailable}) =>
      _inner.onNetworkChanged(isAvailable: isAvailable);

  @override
  Future<void> disconnect() => _inner.disconnect();

  /// Ic baglantiyi kapatmaz; sahibi asil servistir.
  @override
  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
    await _tail;
    await _incoming?.close();
  }
}
