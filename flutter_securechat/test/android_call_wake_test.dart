import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/media/native_call_integration.dart';
import 'package:flutter_securechat/src/notifications/ios_sound_policy.dart';
import 'package:flutter_securechat/src/push/android_call_wake.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AndroidCallWakeCoordinator', () {
    test(
      'wake connects disconnected signaling and holds wakePending window',
      () async {
        var now = DateTime(2026, 11, 23, 12, 0);
        final nativeCalls = _FakeNativeCalls();
        final signaling = _RecordingSignaling()..setConnected(false);
        final session = SessionStore(userId: 'me', accessToken: 'access-1');
        var refreshWired = false;
        final coordinator = AndroidCallWakeCoordinator(
          nativeCalls: nativeCalls,
          session: session,
          signaling: signaling,
          refreshToken: () async {
            refreshWired = true;
            return 'access-2';
          },
          now: () => now,
        )..start();
        addTearDown(() async {
          await coordinator.close();
          await nativeCalls.close();
        });

        expect(coordinator.wakePending, isFalse);

        nativeCalls.emit(
          const NativeCallAction(
            type: NativeCallActionType.wake,
            callId: 'push:abc',
          ),
        );
        await pumpEventQueue();

        expect(coordinator.wakePending, isTrue);
        expect(signaling.connectCalls, 1);
        expect(signaling.currentStatus.isConnected, isTrue);
        expect(signaling.currentUserId, 'me');
        expect(signaling.lastRefreshToken, isNotNull);
        await signaling.lastRefreshToken!();
        expect(refreshWired, isTrue);

        now = now.add(AndroidCallWakeCoordinator.wakeWindow);
        expect(coordinator.wakePending, isFalse);
      },
    );

    test(
      'wake on existing disconnected session retries without resetting connect',
      () async {
        final nativeCalls = _FakeNativeCalls();
        final signaling = _RecordingSignaling();
        final session = SessionStore(userId: 'me', accessToken: 'access-1');
        await signaling.connect(
          userId: 'me',
          url: 'ws://example.invalid',
          accessToken: 'access-1',
        );
        signaling.setConnected(false);
        signaling.connectCalls = 0;

        final coordinator = AndroidCallWakeCoordinator(
          nativeCalls: nativeCalls,
          session: session,
          signaling: signaling,
        )..start();
        addTearDown(() async {
          await coordinator.close();
          await nativeCalls.close();
        });

        nativeCalls.emit(
          const NativeCallAction(
            type: NativeCallActionType.wake,
            callId: 'push:retry',
          ),
        );
        await pumpEventQueue();

        expect(signaling.retryCalls, 1);
        expect(signaling.connectCalls, 0);
        expect(signaling.currentStatus.isConnected, isTrue);
      },
    );

    test(
      'wake refreshes a silent connected socket after probe timeout',
      () async {
        final nativeCalls = _FakeNativeCalls();
        final signaling = _RecordingSignaling();
        final session = SessionStore(userId: 'me', accessToken: 'access-1');
        await signaling.connect(
          userId: 'me',
          url: 'ws://example.invalid',
          accessToken: 'access-1',
        );
        signaling.connectCalls = 0;

        final coordinator = AndroidCallWakeCoordinator(
          nativeCalls: nativeCalls,
          session: session,
          signaling: signaling,
          inboundProbeTimeout: const Duration(milliseconds: 20),
        )..start();
        addTearDown(() async {
          await coordinator.close();
          await nativeCalls.close();
        });

        nativeCalls.emit(
          const NativeCallAction(
            type: NativeCallActionType.wake,
            callId: 'push:silent',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));

        expect(signaling.retryCalls, 1);
      },
    );

    test('wake keeps a live socket when an inbound frame arrives', () async {
      final nativeCalls = _FakeNativeCalls();
      final signaling = _RecordingSignaling();
      final session = SessionStore(userId: 'me', accessToken: 'access-1');
      await signaling.connect(
        userId: 'me',
        url: 'ws://example.invalid',
        accessToken: 'access-1',
      );
      signaling.connectCalls = 0;

      final coordinator = AndroidCallWakeCoordinator(
        nativeCalls: nativeCalls,
        session: session,
        signaling: signaling,
        inboundProbeTimeout: const Duration(milliseconds: 80),
      )..start();
      addTearDown(() async {
        await coordinator.close();
        await nativeCalls.close();
      });

      nativeCalls.emit(
        const NativeCallAction(
          type: NativeCallActionType.wake,
          callId: 'push:live',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      signaling.addIncoming(
        PresenceUpdateSignal(
          senderId: 'peer',
          recipientId: 'me',
          timestamp: DateTime.fromMillisecondsSinceEpoch(1),
          isOnline: true,
          lastSeen: null,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(signaling.retryCalls, 0);
    });

    test('wake ignores logged-out sessions and non-wake actions', () async {
      final nativeCalls = _FakeNativeCalls();
      final signaling = _RecordingSignaling()..setConnected(false);
      final session = SessionStore();

      final coordinator = AndroidCallWakeCoordinator(
        nativeCalls: nativeCalls,
        session: session,
        signaling: signaling,
      )..start();
      addTearDown(() async {
        await coordinator.close();
        await nativeCalls.close();
      });

      nativeCalls.emit(
        const NativeCallAction(
          type: NativeCallActionType.open,
          callId: 'push:1',
        ),
      );
      nativeCalls.emit(
        const NativeCallAction(
          type: NativeCallActionType.wake,
          callId: 'push:2',
        ),
      );
      await pumpEventQueue();

      expect(signaling.connectCalls, 0);
      expect(signaling.retryCalls, 0);
    });

    test(
      'wake does not prematurely dismiss a ringing call when offer is delayed',
      () async {
        final nativeCalls = _FakeNativeCalls();
        final signaling = _RecordingSignaling()..setConnected(false);
        final session = SessionStore(userId: 'me', accessToken: 'access-1');

        final coordinator = AndroidCallWakeCoordinator(
          nativeCalls: nativeCalls,
          session: session,
          signaling: signaling,
          hasIncomingCall: () => false,
        )..start();
        addTearDown(() async {
          await coordinator.close();
          await nativeCalls.close();
        });

        nativeCalls.emit(
          NativeCallAction(
            type: NativeCallActionType.wake,
            callId: 'offer-${'b' * 64}',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(nativeCalls.dismissedHints, isEmpty);
      },
    );
  });

  group(
    'IosSoundPolicy blocked peers & per-conversation remote alert cleanup',
    () {
      test(
        'publishes hashed blockedPeers and clears only read conversation remote alerts',
        () async {
          final calls = <MethodCall>[];
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(IosSoundPolicy.channel, (call) async {
                calls.add(call);
                if (call.method == 'getDeliveredMessageTokens') {
                  return ['read-A1', 'unread-A2', 'unread-B'];
                }
                return null;
              });
          addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(IosSoundPolicy.channel, null);
          });

          final session = SessionStore(userId: 'me', accessToken: 'access-1');
          final policy = IosSoundPolicy(session);

          await policy.updateBlockedPeers(const [
            'peer-b',
            'peer-a',
            'peer-b',
            '',
          ]);
          expect(calls, hasLength(1));
          expect(calls.single.method, 'publishSoundPolicy');
          final args = Map<String, dynamic>.from(calls.single.arguments as Map);
          final expected = [
            base64Encode(sha256.convert(utf8.encode('peer-a')).bytes),
            base64Encode(sha256.convert(utf8.encode('peer-b')).bytes),
          ]..sort();
          expect(args['blockedPeers'], expected);

          await policy.clearReadAlerts(
            'peer-a',
            (conversation, token) async =>
                conversation == 'peer-a' && token == 'read-A1',
          );
          expect(calls.last.method, 'removeReadMessageAlerts');
          expect(calls.last.arguments, ['read-A1']);
        },
      );
    },
  );

  group('MethodChannelNativeCallIntegration & CallManager early actions', () {
    test(
      'failed native registration releases the handler before a retry',
      () async {
        const channel = MethodChannel('com.securechat/test-call-registration');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final action = channel.codec.encodeMethodCall(
          const MethodCall('nativeCallAction', {
            'action': 'answer',
            'callId': 'call-2',
          }),
        );
        var attempts = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'registerCallIntegration');
          if (++attempts == 1) throw PlatformException(code: 'unavailable');
          // The OS may deliver an answer before registration returns to Dart.
          await messenger.handlePlatformMessage(channel.name, action, null);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await expectLater(
          MethodChannelNativeCallIntegration.open(channel: channel),
          throwsA(isA<PlatformException>()),
        );
        expect(
          await messenger.handlePlatformMessage(channel.name, action, null),
          isNull,
        );

        final retry = await MethodChannelNativeCallIntegration.open(
          channel: channel,
        );
        addTearDown(retry.dispose);
        final answer = await retry.actions.first;
        expect(answer.type, NativeCallActionType.answer);
        expect(answer.callId, 'call-2');
      },
    );

    test(
      'parses native wake action and keeps nativeCallArguments redacted',
      () async {
        const channel = MethodChannel('com.securechat/test-native-wake');
        final integration = MethodChannelNativeCallIntegration(
          channel: channel,
        );
        addTearDown(integration.dispose);

        final received = <NativeCallAction>[];
        final sub = integration.actions.listen(received.add);
        addTearDown(sub.cancel);

        final codec = const StandardMethodCodec();
        final message = codec.encodeMethodCall(
          const MethodCall('nativeCallAction', {
            'action': 'wake',
            'callId': 'push:hint-1',
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(channel.name, message, (_) {});
        await pumpEventQueue();

        expect(received, hasLength(1));
        expect(received.single.type, NativeCallActionType.wake);
        expect(received.single.callId, 'push:hint-1');

        const session = CallSession(
          callId: 'call-42',
          peerId: 'peer-ayse',
          peerName: 'Ayse Demir',
          callType: CallType.video,
          direction: CallDirection.incoming,
          state: CallState.ringing,
        );
        final redacted = nativeCallArguments(session, redactIdentity: true);
        expect(redacted['peerName'], 'Elçim araması');
        expect(redacted['peerId'], 'private');
        expect(redacted['redactIdentity'], isTrue);
      },
    );

    test(
      'CallManager emits openRequests immediately on early push open/answer and ignores wake',
      () async {
        final nativeCalls = _FakeNativeCalls();
        final signaling = _RecordingSignaling();
        final media = _FakeMediaEngine();
        final calls = CallManager(
          session: SessionStore(userId: 'me', accessToken: 'access-1'),
          signaling: signaling,
          media: media,
          iceServers: _FakeIceServers(),
          callLogs: _FakeCallLogDao(),
          nativeCalls: nativeCalls,
        );
        addTearDown(() async {
          await calls.dispose();
          await nativeCalls.close();
          await media.closeController();
        });

        var opens = 0;
        final sub = calls.openRequests.listen((_) => opens++);
        addTearDown(sub.cancel);

        nativeCalls.emit(
          const NativeCallAction(
            type: NativeCallActionType.wake,
            callId: 'push:hint-1',
          ),
        );
        await pumpEventQueue();
        expect(opens, 0);

        nativeCalls.emit(
          const NativeCallAction(
            type: NativeCallActionType.open,
            callId: 'push:hint-1',
          ),
        );
        await pumpEventQueue();
        expect(opens, 1);

        nativeCalls.emit(
          const NativeCallAction(
            type: NativeCallActionType.answer,
            callId: 'push:hint-1',
          ),
        );
        await pumpEventQueue();
        expect(opens, 2);
      },
    );
  });
}

class _RecordingSignaling extends InMemorySignalingService {
  int connectCalls = 0;
  int retryCalls = 0;
  AccessTokenProvider? lastRefreshToken;

  @override
  Future<void> connect({
    required String userId,
    required String url,
    required String accessToken,
    AccessTokenProvider? tokenProvider,
    AccessTokenProvider? refreshToken,
  }) {
    connectCalls++;
    lastRefreshToken = refreshToken;
    return super.connect(
      userId: userId,
      url: url,
      accessToken: accessToken,
      tokenProvider: tokenProvider,
      refreshToken: refreshToken,
    );
  }

  @override
  Future<void> retryConnection() {
    retryCalls++;
    return super.retryConnection();
  }
}

class _FakeNativeCalls implements NativeCallIntegration {
  final _actions = StreamController<NativeCallAction>.broadcast();
  final List<String?> dismissedHints = [];

  @override
  Stream<NativeCallAction> get actions => _actions.stream;

  void emit(NativeCallAction action) => _actions.add(action);

  Future<void> close() => _actions.close();

  @override
  Future<void> initialize() async {}

  @override
  Future<void> reportIncoming(CallSession session) async {}

  @override
  Future<void> reportOutgoing(CallSession session) async {}

  @override
  Future<void> answer(String callId) async {}

  @override
  Future<void> setActive(String callId) async {}

  @override
  Future<bool> setSpeaker(String callId, bool enabled) async => true;

  @override
  Future<void> end(
    String callId, {
    NativeCallEndReason reason = NativeCallEndReason.local,
  }) async {}

  @override
  Future<void> confirmAnswered(String callId) async {}

  @override
  Future<void> reportFailed(String callId) async {}

  @override
  Future<void> dismissPendingIncoming({String? callId}) async {
    dismissedHints.add(callId);
  }
}

class _FakeMediaEngine implements MediaEngine {
  final _states = StreamController<MediaConnectionState>.broadcast();

  @override
  Stream<MediaConnectionState> get connectionStates => _states.stream;

  @override
  Future<void> close() async {}

  @override
  Future<void> dispose() async {}

  Future<void> closeController() => _states.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeIceServers implements IceServerProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCallLogDao implements CallLogDao {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
