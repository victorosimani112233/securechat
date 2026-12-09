import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/encrypted_call_signaling.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

/// SUR-04: Tanınmayan `type` değeri taşıyan çerçeve.
/// Beklenen: Çökme yok, sonraki sinyaller işlenir.
void main() {
  test(
    'SUR-04: unknown signal frame type causes no crash and subsequent message and call signals are processed',
    () async {
      final root = await Directory.systemTemp.createTemp('sur_04_unknown_');
      addTearDown(() => root.delete(recursive: true));

      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 31)),
      );
      final database = await SecureChatDatabase.open(
        file: File('${root.path}/bob.db'),
        crypto: crypto,
      );
      addTearDown(database.close);

      final signaling = InMemorySignalingService();
      await signaling.connect(
        userId: 'bob',
        url: 'ws://127.0.0.1/ws',
        accessToken: 'synthetic-token',
      );
      addTearDown(signaling.dispose);

      final failures = <String>[];
      final session = SessionStore(
        userId: 'bob',
        accessToken: 'synthetic-token',
      );
      final handler = IncomingMessageHandler(
        signaling: signaling,
        crypto: crypto,
        database: database,
        session: session,
        onAsyncFailure: (op, err, _) async => failures.add('$op:$err'),
      )..start();
      addTearDown(handler.close);

      final callSignaling = EncryptedCallSignaling(
        inner: signaling,
        crypto: crypto,
        cryptoState: database.cryptoState,
        onFailure: (op, err, _) async => failures.add('$op:$err'),
      );
      addTearDown(callSignaling.dispose);

      final media = _FakeMediaEngine();
      addTearDown(media.dispose);
      final calls = CallManager(
        session: session,
        signaling: callSignaling,
        media: media,
        iceServers: _FakeIceServers(),
        callLogs: database.callLogs,
        onAsyncFailure: (op, err, _) async => failures.add('$op:$err'),
      );
      addTearDown(calls.dispose);

      // 1) Taninmayan `type` tasiyan ham cerceve cozulur ve hatta enjekte edilir.
      final unknown = SignalMessage.decode(
        '{"type":"future_protocol_v99_event","senderId":"alice","recipientId":"bob",'
        '"timestamp":1765000000000,"payload":{"nested":[1,2,3]}}',
      );
      expect(unknown, isA<UnknownSignalMessage>());
      expect(unknown.type, 'future_protocol_v99_event');

      signaling.addIncoming(unknown);

      // 2) Ardindan normal sifreli sohbet mesaji gelir.
      final envelope = await crypto.encryptDirect(
        recipientId: 'bob',
        plaintext: 'taninmayan cerceveden sonraki mesaj',
      );
      signaling.addIncoming(
        EncryptedSignalMessage(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          envelope: envelope,
        ),
      );

      // 3) Ardindan birebir arama teklifi gelir.
      signaling.addIncoming(
        SdpOfferSignal(
          senderId: 'alice',
          recipientId: 'bob',
          timestamp: DateTime.now(),
          sdp: 'v=0\r\na=fingerprint:sha-256 CC:DD\r\n',
          callType: 'VOICE',
          callId: 'call-after-unknown',
        ),
      );

      await _eventually(() async {
        final messages = await database.messages.getMessagesImmediate('alice');
        return messages.isNotEmpty &&
            calls.currentSession?.state == CallState.ringing;
      });

      final saved = await database.messages.getMessagesImmediate('alice');
      expect(saved.map((m) => m.content), [
        'taninmayan cerceveden sonraki mesaj',
      ]);
      expect(calls.currentSession?.peerId, 'alice');
      expect(calls.currentSession?.state, CallState.ringing);
      expect(failures, isEmpty);
    },
  );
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

Future<void> _eventually(Future<bool> Function() predicate) async {
  for (var i = 0; i < 80; i++) {
    if (await predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Condition was not satisfied before timeout');
}
