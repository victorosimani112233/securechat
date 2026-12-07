import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/call_tone_service.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('ringback, connected and ended tones follow call transitions', () async {
    final sessions = StreamController<CallSession?>.broadcast();
    final player = _FakeCallTonePlayer();
    final coordinator = CallToneCoordinator(
      sessions: sessions.stream,
      player: player,
    )..start();

    sessions.add(_session(CallDirection.outgoing, CallState.initiating));
    await _flush();
    expect(player.ringbackCount, 1);

    sessions.add(_session(CallDirection.outgoing, CallState.ringing));
    await _flush();
    expect(player.ringbackCount, 1);

    sessions.add(_session(CallDirection.outgoing, CallState.connecting));
    await _flush();
    expect(player.stopCount, 1);
    expect(player.connectedCount, 1);

    sessions.add(_session(CallDirection.outgoing, CallState.active));
    await _flush();
    expect(player.connectedCount, 1);

    sessions.add(_session(CallDirection.outgoing, CallState.ended));
    await _flush();
    expect(player.stopCount, 2);
    expect(player.endedCount, 1);

    await coordinator.close();
    await sessions.close();
    expect(player.disposed, isTrue);
  });

  test('all call tone assets are packaged for Flutter and native apps', () {
    for (final name in const [
      'elcim_ringback',
      'elcim_call_connected',
      'elcim_call_ended',
    ]) {
      // Flutter AAC, Android OGG Vorbis; iOS bildirim icin WAV kalir.
      for (final path in [
        'assets/sounds/$name.m4a',
        'android/app/src/main/res/raw/$name.ogg',
        'ios/Runner/Sounds/$name.wav',
      ]) {
        final asset = File(path);
        expect(asset.existsSync(), isTrue, reason: '$path is missing');
        expect(asset.lengthSync(), greaterThan(1000));
      }
    }
    expect(File('pubspec.yaml').readAsStringSync(), contains('assets/sounds/'));
  });

  test('PlatformCallTonePlayer never instantiates fallback when native handles tones', () async {
    const channel = MethodChannel('test.call_tone.native_only');
    final invoked = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          invoked.add(call.method);
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    var fallbackCreated = 0;
    final player = PlatformCallTonePlayer(
      channel: channel,
      fallbackBuilder: () {
        fallbackCreated++;
        return _FakeCallTonePlayer();
      },
    );

    await player.startRingback();
    await player.stopRingback();
    await player.playConnectedCue();
    await player.playEndedCue();
    await player.dispose();

    expect(fallbackCreated, 0);
    expect(invoked, [
      'startNativeCallRingback',
      'stopNativeCallTones',
      'playNativeCallCue',
      'playNativeCallCue',
      'stopNativeCallTones',
    ]);
  });

  test('PlatformCallTonePlayer creates fallback lazily only when native returns false', () async {
    const channel = MethodChannel('test.call_tone.fallback');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => false);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final fallback = _FakeCallTonePlayer();
    var fallbackCreated = 0;
    final player = PlatformCallTonePlayer(
      channel: channel,
      fallbackBuilder: () {
        fallbackCreated++;
        return fallback;
      },
    );

    await player.playConnectedCue();
    await player.stopRingback();
    await player.dispose();

    expect(fallbackCreated, 1);
    expect(fallback.connectedCount, 1);
    expect(fallback.stopCount, 1);
    expect(fallback.disposed, isTrue);
  });

  test('prepareIosCallAudioEngine initializes WebRTC then syncs native ADM on iOS only', () async {
    const channel = MethodChannel('test.call_audio.sync');
    final steps = <String>[];
    var nativeResult = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          steps.add('native:${call.method}');
          return nativeResult;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    expect(
      await prepareIosCallAudioEngine(
        channel: channel,
        initializeWebRtc: () async => steps.add('webrtc:init'),
        platformOverride: TargetPlatform.android,
      ),
      isTrue,
    );
    expect(steps, isEmpty);

    expect(
      await prepareIosCallAudioEngine(
        channel: channel,
        initializeWebRtc: () async => steps.add('webrtc:init'),
        platformOverride: TargetPlatform.iOS,
      ),
      isTrue,
    );
    expect(steps, ['webrtc:init', 'native:syncCallAudioEngine']);

    nativeResult = false;
    expect(
      await prepareIosCallAudioEngine(
        channel: channel,
        initializeWebRtc: () async => steps.add('webrtc:init'),
        platformOverride: TargetPlatform.iOS,
      ),
      isFalse,
    );
  });

  test('completeIosCallAudioEngineSync retries once while valid and reports failure', () async {
    final reported = <String>[];
    var retries = 0;

    // Retries once and succeeds without reporting diagnostics.
    expect(
      await completeIosCallAudioEngineSync(
        initialSynced: false,
        isCallStillValid: () => true,
        retrySync: () async {
          retries++;
          return true;
        },
        onAsyncFailure: (op, _, _) async => reported.add(op),
      ),
      isTrue,
    );
    expect(retries, 1);
    expect(reported, isEmpty);

    // Retries once, still fails while call is active -> records diagnostic.
    expect(
      await completeIosCallAudioEngineSync(
        initialSynced: false,
        isCallStillValid: () => true,
        operation: 'call.ios-audio-engine-sync',
        retrySync: () async {
          retries++;
          return false;
        },
        onAsyncFailure: (op, _, _) async => reported.add(op),
      ),
      isFalse,
    );
    expect(retries, 2);
    expect(reported, ['call.ios-audio-engine-sync']);

    // Skips retry and diagnostics if the call already ended.
    expect(
      await completeIosCallAudioEngineSync(
        initialSynced: false,
        isCallStillValid: () => false,
        retrySync: () async {
          retries++;
          return false;
        },
        onAsyncFailure: (op, _, _) async => reported.add(op),
      ),
      isFalse,
    );
    expect(retries, 2);
    expect(reported, ['call.ios-audio-engine-sync']);
  });
}

CallSession _session(CallDirection direction, CallState state) => CallSession(
  callId: 'call-1',
  peerId: 'alice',
  peerName: 'Alice',
  callType: CallType.voice,
  direction: direction,
  state: state,
);

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

class _FakeCallTonePlayer implements CallTonePlayer {
  int ringbackCount = 0;
  int stopCount = 0;
  int connectedCount = 0;
  int endedCount = 0;
  bool disposed = false;

  @override
  Future<void> startRingback() async => ringbackCount++;

  @override
  Future<void> stopRingback() async => stopCount++;

  @override
  Future<void> playConnectedCue() async => connectedCount++;

  @override
  Future<void> playEndedCue() async => endedCount++;

  @override
  Future<void> dispose() async => disposed = true;
}
