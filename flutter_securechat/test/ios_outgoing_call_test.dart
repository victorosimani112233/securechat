import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/media/native_call_integration.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/ios-outgoing-call');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MethodChannelNativeCallIntegration native;
  late InMemorySignalingService signaling;
  late _Media media;
  late _CallLogs logs;
  late CallManager manager;
  late List<Object> failures;
  late List<String> failureStages;

  setUp(() async {
    native = MethodChannelNativeCallIntegration(channel: channel);
    signaling = InMemorySignalingService();
    await signaling.connect(
      userId: 'me',
      url: 'ws://test.invalid',
      accessToken: 'test',
    );
    media = _Media();
    logs = _CallLogs();
    failures = [];
    failureStages = [];
    manager = CallManager(
      session: SessionStore(userId: 'me', accessToken: 'test'),
      signaling: signaling,
      media: media,
      iceServers: const StaticIceServerProvider([]),
      callLogs: logs,
      nativeCalls: native,
      terminalVisibility: Duration.zero,
      onAsyncFailure: (operation, error, _) {
        failures.add(error);
        failureStages.add(operation);
      },
    );
  });

  tearDown(() async {
    await manager.dispose();
    await native.dispose();
    await signaling.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('a confirmed encrypted offer keeps the full 60 second ring window', () {
    fakeAsync((clock) {
      final transport = _SealedOfferTransport()..setConnected(true);
      final calls = CallManager(
        session: SessionStore(userId: 'me', accessToken: 'test'),
        signaling: transport,
        media: _Media(),
        iceServers: const StaticIceServerProvider([]),
        callLogs: _CallLogs(),
      );
      calls.initiateCall(
        peerId: 'peer',
        peerName: 'Peer',
        callType: CallType.voice,
      );
      clock.flushMicrotasks();
      expect(transport.lastEncryptedOfferId, isNotNull);
      clock.elapse(const Duration(seconds: 43));
      transport.addIncoming(
        CallControlSignal(
          senderId: 'peer',
          recipientId: 'me',
          timestamp: DateTime.now(),
          action: 'RINGING',
        ),
      );
      clock.flushMicrotasks();
      clock.elapse(const Duration(seconds: 16));
      expect(calls.currentSession?.state, CallState.ringing);
      clock.elapse(const Duration(seconds: 2));
      expect(calls.currentSession?.state, isNot(CallState.ringing));
      calls.dispose();
      transport.dispose();
      clock.flushMicrotasks();
    });
  });

  test(
    'native outgoing registration gates media and the signaling offer',
    () async {
      final accepted = Completer<void>();
      final requested = Completer<MethodCall>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'reportOutgoingCall') {
          requested.complete(call);
          await accepted.future;
        }
        return null;
      });
      final started = manager.initiateCall(
        peerId: 'private-account',
        peerName: 'Private Name',
        callType: CallType.video,
      );
      final request = await requested.future;
      expect(manager.currentSession?.state, CallState.initiating);
      expect(media.offers, 0);
      expect(signaling.sentMessages.whereType<SdpOfferSignal>(), isEmpty);
      expect(request.arguments, containsPair('hasVideo', true));
      expect(request.arguments, containsPair('peerId', 'private'));
      expect(request.arguments.toString(), isNot(contains('Private Name')));

      accepted.complete();
      expect(await started, isTrue);
      expect(media.offers, 1);
      expect(manager.currentSession?.state, CallState.ringing);
      expect(signaling.sentMessages.whereType<SdpOfferSignal>(), hasLength(1));
    },
  );

  test(
    'rejected CallKit start fails before offer and clean native end permits retry',
    () async {
      var rejectStart = true;
      final methods = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        if (call.method == 'reportOutgoingCall' && rejectStart) {
          throw PlatformException(
            code: 'CALLKIT_OUTGOING_FAILED',
            details: {
              'domain': 'com.apple.CallKit.error.requesttransaction',
              'code': 1,
            },
          );
        }
        // The Swift regression tests verify rejected UUIDs are forgotten so
        // endNativeCall succeeds here without a second invalid transaction.
        return null;
      });
      Future<bool> dial() => manager.initiateCall(
        peerId: 'peer',
        peerName: 'Peer',
        callType: CallType.voice,
      );

      expect(await dial(), isFalse);
      expect(media.offers, 0);
      expect(signaling.sentMessages.whereType<SdpOfferSignal>(), isEmpty);
      expect(methods, ['reportOutgoingCall', 'endNativeCall']);
      expect(logs.entries.single.status, 'FAILED');
      expect(failures.single, isA<PlatformException>());
      expect(failureStages, ['call-manager.initiate-call.native-registration']);
      expect(
        (failures.single as PlatformException).details,
        containsPair('code', 1),
      );
      await manager.sessions.firstWhere((session) => session == null);

      rejectStart = false;
      expect(await dial(), isTrue);
      expect(media.offers, 1);
      expect(manager.currentSession?.state, CallState.ringing);
    },
  );

  test(
    'ICE fetch starts in parallel with native registration while CallKit still gates media and offer',
    () async {
      final iceStarted = Completer<void>();
      final releaseIce = Completer<void>();
      final releaseCallKit = Completer<void>();
      final callKitRequested = Completer<void>();
      final parallelManager = CallManager(
        session: SessionStore(userId: 'me', accessToken: 'test'),
        signaling: signaling,
        media: media,
        iceServers: _DelayedIceProvider(
          onStart: () {
            if (!iceStarted.isCompleted) iceStarted.complete();
          },
          gate: releaseIce.future,
        ),
        callLogs: logs,
        nativeCalls: native,
        terminalVisibility: Duration.zero,
        onAsyncFailure: (operation, error, _) {
          failures.add(error);
          failureStages.add(operation);
        },
      );
      addTearDown(parallelManager.dispose);

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'reportOutgoingCall') {
          if (!callKitRequested.isCompleted) callKitRequested.complete();
          await releaseCallKit.future;
        }
        return null;
      });

      final started = parallelManager.initiateCall(
        peerId: 'peer',
        peerName: 'Peer',
        callType: CallType.voice,
      );

      // Both ICE fetch and CallKit registration are already in flight concurrently.
      await Future.wait([iceStarted.future, callKitRequested.future]);
      // Even if ICE finishes before CallKit responds, media & offer stay gated.
      releaseIce.complete();
      await Future<void>.delayed(Duration.zero);
      expect(media.offers, 0);
      expect(signaling.sentMessages.whereType<SdpOfferSignal>(), isEmpty);

      releaseCallKit.complete();
      expect(await started, isTrue);
      expect(media.offers, 1);
      expect(signaling.sentMessages.whereType<SdpOfferSignal>(), hasLength(1));
    },
  );

  test(
    'parallel preparation traces record each step at its own completion time and separate receiver ring report from RINGING',
    () async {
      final traces = <String>[];
      final timedManager = CallManager(
        session: SessionStore(userId: 'me', accessToken: 'test'),
        signaling: signaling,
        media: media,
        iceServers: const StaticIceServerProvider([
          IceServerConfig(urls: ['turns:relay.invalid:5349']),
        ]),
        callLogs: logs,
        nativeCalls: native,
        terminalVisibility: Duration.zero,
        onTrace: traces.add,
      );
      addTearDown(timedManager.dispose);

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'reportOutgoingCall') {
          await Future<void>.delayed(const Duration(milliseconds: 160));
        }
        return null;
      });

      expect(
        await timedManager.initiateCall(
          peerId: 'peer',
          peerName: 'Peer',
          callType: CallType.voice,
        ),
        isTrue,
      );

      int msOf(String prefix) {
        final entry = traces.firstWhere((line) => line.startsWith(prefix));
        final match = RegExp(r'ms=(\d+)').firstMatch(entry)!;
        return int.parse(match.group(1)!);
      }

      final signalingMs = msOf('outgoing signaling-ready');
      final iceMs = msOf('outgoing ice-ready');
      final nativeMs = msOf('outgoing native-ready');
      expect(signalingMs, lessThan(100));
      expect(iceMs, lessThan(100));
      expect(nativeMs, greaterThanOrEqualTo(140));
      expect(
        traces.indexWhere((line) => line.startsWith('outgoing ice-ready')),
        lessThan(
          traces.indexWhere((line) => line.startsWith('outgoing native-ready')),
        ),
      );

      // End outgoing call and verify incoming offer separates ring report from RINGING send.
      await timedManager.endCall();
      await timedManager.sessions.firstWhere((session) => session == null);
      traces.clear();

      signaling.addIncoming(
        SdpOfferSignal(
          senderId: 'peer',
          recipientId: 'me',
          timestamp: DateTime.now(),
          sdp: 'v=0',
          callType: 'VOICE',
          callId: 'call-in-1',
        ),
      );
      await timedManager.sessions.firstWhere(
        (session) => session?.direction == CallDirection.incoming,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final ringReportedIdx = traces.indexWhere(
        (line) => line.startsWith('ring reported ms='),
      );
      final ringingSentIdx = traces.indexWhere(
        (line) => line.startsWith('RINGING sent ok=true ms='),
      );
      expect(ringReportedIdx, greaterThanOrEqualTo(0));
      expect(ringingSentIdx, greaterThan(ringReportedIdx));

      // When signaling.send fails (disconnected socket), trace records ok=false.
      await timedManager.endCall();
      await timedManager.sessions.firstWhere((session) => session == null);
      traces.clear();
      signaling.setConnected(false);
      signaling.addIncoming(
        SdpOfferSignal(
          senderId: 'peer',
          recipientId: 'me',
          timestamp: DateTime.now(),
          sdp: 'v=0',
          callType: 'VOICE',
          callId: 'call-in-2',
        ),
      );
      await timedManager.sessions.firstWhere(
        (session) => session?.direction == CallDirection.incoming,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        traces.any((line) => line.startsWith('RINGING sent ok=false ms=')),
        isTrue,
      );
    },
  );
}

class _DelayedIceProvider implements IceServerProvider {
  _DelayedIceProvider({required this.onStart, required this.gate});

  final void Function() onStart;
  final Future<void> gate;

  @override
  Future<List<IceServerConfig>> fetch() async {
    onStart();
    await gate;
    return const [
      IceServerConfig(urls: ['turns:relay.invalid:5349']),
    ];
  }
}

class _CallLogs implements CallLogDao {
  final entries = <CallLogEntity>[];

  @override
  Future<void> insert(CallLogEntity entry) async => entries.add(entry);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Media implements MediaEngine {
  final _states = StreamController<MediaConnectionState>.broadcast();
  int offers = 0;

  @override
  Stream<MediaConnectionState> get connectionStates => _states.stream;

  @override
  Future<String> createOffer({
    required bool video,
    required List<IceServerConfig> iceServers,
    required LocalIceCandidateHandler onIceCandidate,
  }) async {
    offers++;
    return 'v=0\r\n';
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> dispose() => _states.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SealedOfferTransport extends InMemorySignalingService
    implements EncryptedOfferStatus {
  @override
  String? get lastEncryptedOfferId =>
      sentMessages.whereType<SdpOfferSignal>().lastOrNull?.callId;
}
