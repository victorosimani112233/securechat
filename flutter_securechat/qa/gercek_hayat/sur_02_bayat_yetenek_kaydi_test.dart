import 'dart:async';

import 'package:cryptography/cryptography.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/encrypted_call_signaling.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/media/peer_capabilities.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

/// SUR-02: Yetenek kaydı var ama alıcı şifreli teklifi açamıyor (eski APK'ya dönmüş).
/// Beklenen (öneri): Arayan 60 saniye "çalıyor" görmez; arama başarısız biter ya da düz yola düşer.
void main() {
  test(
    'SUR-02: stale call-e2ee-v1 capability against old APK does not ring for 60s',
    () {
      fakeAsync((async) {
        final cryptoState = _MemoryCryptoStateDao();
        final capabilities = PeerCapabilities(cryptoState);
        capabilities.recordOne('bob', callSignalEncryptionCapability);
        async.flushMicrotasks();

        final innerSignaling = InMemorySignalingService();
        innerSignaling.connect(
          userId: 'alice',
          url: 'ws://127.0.0.1/ws',
          accessToken: 'synthetic-token',
        );
        async.flushMicrotasks();

        final crypto = LocalAeadCryptoService(
          SecretKey(List<int>.generate(32, (i) => i + 17)),
        );
        final encryptedSignaling = EncryptedCallSignaling(
          inner: innerSignaling,
          crypto: crypto,
          cryptoState: cryptoState,
        );
        final media = _FakeMediaEngine();
        final logs = _MemoryCallLogDao();
        final calls = CallManager(
          session: SessionStore(
            userId: 'alice',
            accessToken: 'synthetic-token',
          ),
          signaling: encryptedSignaling,
          media: media,
          iceServers: _FakeIceServers(),
          callLogs: logs,
          // Retain the terminal UI state long enough for the 59 s observation.
          terminalVisibility: const Duration(minutes: 1),
        );

        final observedStates = <CallState>[];
        final sub = calls.sessions.listen((session) {
          if (session != null) observedStates.add(session.state);
        });

        // Arayan (yeni APK) bayat `call-e2ee-v1` kaydiyla Bob'u arar.
        // Eski APK'ya donmus Bob, bos `sdp` tasiyan sifreli teklifi acamaz ve
        // hicbir RINGING / ACCEPT / REJECT yaniti donmez.
        var started = false;
        calls
            .initiateCall(
              peerId: 'bob',
              peerName: 'Bob',
              callType: CallType.voice,
            )
            .then((ok) => started = ok);
        async.flushMicrotasks();
        expect(started, isTrue);

        final initialOffer =
            innerSignaling.sentMessages.whereType<SdpOfferSignal>().single;
        expect(initialOffer.e2ee, isNotNull);
        expect(initialOffer.sdp, isEmpty);
        expect(calls.currentSession?.state, CallState.ringing);

        // 59 saniye boyunca alicidan yanit gelmez (eski APK sifreli teklifi yuttu).
        async.elapse(const Duration(seconds: 59));

        final plaintextFallbackSent = innerSignaling.sentMessages
            .whereType<SdpOfferSignal>()
            .any((offer) => offer.e2ee == null && offer.sdp.isNotEmpty);
        final stateAt59s = calls.currentSession?.state;

        // 60. saniyeyi gecince ne oldugunu da gozlemleyelim.
        async.elapse(const Duration(seconds: 2));
        final terminalStates = List<CallState>.from(observedStates);

        sub.cancel();
        calls.dispose();
        encryptedSignaling.dispose();
        innerSignaling.dispose();
        media.dispose();
        async.flushMicrotasks();

        // Matris beklentisi (oneri): Arayan 60 saniye "caliyor" gormemeli;
        // erken bitmeli ve duz teklife dusmemeli.
        expect(
          !plaintextFallbackSent && stateAt59s == CallState.failed,
          isTrue,
          reason:
              '59. saniyede durum=$stateAt59s, duz fallback=$plaintextFallbackSent, '
              'tum durumlar=$terminalStates (arayan 60 sn boyunca caliyor gordu)',
        );
      });
    },
  );
}

class _MemoryCryptoStateDao implements CryptoStateDao {
  final _values = <String, String>{};

  @override
  Future<String?> get(String key) async => _values[key];

  @override
  String? getNow(String key) => _values[key];

  @override
  Future<void> put(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }

  @override
  Future<Map<String, String>> getByPrefix(String prefix) async => {
    for (final e in _values.entries)
      if (e.key.startsWith(prefix)) e.key: e.value,
  };

  @override
  Stream<Map<String, String>> watchByPrefix(String prefix) =>
      Stream.value({
        for (final e in _values.entries)
          if (e.key.startsWith(prefix)) e.key: e.value,
      });
}

class _FakeMediaEngine extends Fake implements MediaEngine {
  final _states = StreamController<MediaConnectionState>.broadcast();

  @override
  Stream<MediaConnectionState> get connectionStates => _states.stream;

  @override
  Future<String> createOffer({
    required bool video,
    required List<IceServerConfig> iceServers,
    required LocalIceCandidateHandler onIceCandidate,
  }) async => 'v=0\r\na=fingerprint:sha-256 11:22:33\r\n';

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
  final rows = <CallLogEntity>[];

  @override
  Future<void> insert(CallLogEntity log) async => rows.add(log);
}
