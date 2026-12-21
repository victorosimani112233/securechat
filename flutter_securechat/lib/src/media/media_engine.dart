import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../services/async_operation_tracker.dart';
import '../services/session_store.dart';
import 'call_models.dart';
import 'ios_screen_broadcast.dart';

part 'direct_video.part.dart';

Map<String, dynamic> callAudioConstraints(bool noise) => {
  'autoGainControl': true,
  'echoCancellation': true,
  'noiseSuppression': noise,
  'optional': [
    {'googNoiseSuppression': noise.toString()},
    {'googEchoCancellation': 'true'},
    {'googAutoGainControl': 'true'},
  ],
};

Map<String, dynamic> callVideoConstraints(bool saver, {bool group = false}) {
  final width = saver
      ? 480
      : group
      ? 960
      : 1280;
  final height = saver
      ? 270
      : group
      ? 540
      : 720;
  final fps = saver
      ? 15
      : group
      ? 24
      : 30;
  // flutter_webrtc 1.6.0 on Android looks up "ideal" on the outer map.
  // Nested values silently select the default 720p30 capture for both modes.
  final numeric = defaultTargetPlatform == TargetPlatform.android;
  return {
    'facingMode': 'user',
    'width': numeric ? width : {'ideal': width},
    'height': numeric ? height : {'ideal': height},
    'frameRate': numeric ? fps : {'ideal': fps, 'max': saver ? 15 : 30},
  };
}

const _nativeCallAudioChannel = MethodChannel('com.securechat/native');

/// Ensures flutter_webrtc's iOS AVAudioEngine ADM exists and matches CallKit's
/// current activation state before media capture starts, without waiting for
/// CallKit activation (avoiding lock-screen answer deadlocks). Returns whether
/// the native ADM acknowledged the availability update.
Future<bool> prepareIosCallAudioEngine({
  MethodChannel? channel,
  Future<void> Function()? initializeWebRtc,
  TargetPlatform? platformOverride,
}) async {
  final platform = platformOverride ?? defaultTargetPlatform;
  if (kIsWeb || platform != TargetPlatform.iOS) return true;
  try {
    await (initializeWebRtc ?? WebRTC.initialize)();
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
  try {
    return await (channel ?? _nativeCallAudioChannel).invokeMethod<bool>(
          'syncCallAudioEngine',
        ) ??
        false;
  } on MissingPluginException {
    // Tests and platforms without the native bridge skip cleanly.
    return false;
  } on PlatformException {
    // Do not block SDP offer/answer negotiation on a native audio sync error.
    return false;
  }
}

/// If the initial pre-capture sync returned false on iOS, retries once after
/// WebRTC has created its peer connection/media stack while the call is still
/// live, and records a diagnostic error if sync still fails. Never blocks SDP.
Future<bool> completeIosCallAudioEngineSync({
  required bool initialSynced,
  required bool Function() isCallStillValid,
  AsyncOperationFailureHandler? onAsyncFailure,
  String operation = 'call.ios-audio-engine-sync',
  Future<bool> Function()? retrySync,
}) async {
  if (initialSynced) return true;
  if (!isCallStillValid()) return false;
  final retried = await (retrySync ?? prepareIosCallAudioEngine)();
  if (retried || !isCallStillValid()) return retried;
  try {
    await onAsyncFailure?.call(
      operation,
      StateError('iOS WebRTC audio engine availability sync failed'),
      StackTrace.current,
    );
  } catch (_) {
    // Diagnostic reporting must never disrupt call setup.
  }
  return false;
}

typedef LocalIceCandidateHandler =
    FutureOr<void> Function(
      String candidate,
      String? sdpMid,
      int sdpMLineIndex,
    );

enum MediaConnectionState {
  newConnection,
  connecting,
  connected,
  disconnected,
  failed,
  closed,
}

abstract interface class MediaEngine {
  Stream<MediaConnectionState> get connectionStates;
  RTCVideoRenderer get localRenderer;
  RTCVideoRenderer get remoteRenderer;

  Future<String> createOffer({
    required bool video,
    required List<IceServerConfig> iceServers,
    required LocalIceCandidateHandler onIceCandidate,
  });
  Future<String> acceptOffer({
    required String offerSdp,
    required bool video,
    required List<IceServerConfig> iceServers,
    required LocalIceCandidateHandler onIceCandidate,
  });
  Future<void> applyAnswer(String answerSdp);
  Future<void> addIceCandidate({
    required String candidate,
    required String? sdpMid,
    required int sdpMLineIndex,
  });
  Future<void> setMuted(bool muted);
  Future<void> setSpeakerOn(bool enabled);
  Future<void> setCameraEnabled(bool enabled);
  Future<void> switchCamera();
  Future<void> close();
  Future<void> dispose();
}

class WebRtcMediaEngine implements MediaEngine {
  WebRtcMediaEngine({
    this.settings,
    AsyncOperationFailureHandler? onAsyncFailure,
  }) : _onAsyncFailure = onAsyncFailure;

  final SessionStore? settings;
  final AsyncOperationFailureHandler? _onAsyncFailure;
  final _states = StreamController<MediaConnectionState>.broadcast();
  late final videoTools = DirectVideoTools(this);
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  bool _renderersInitialized = false;
  int _generation = 0;
  Future<void>? _disposeTask;

  @override
  Stream<MediaConnectionState> get connectionStates => _states.stream;

  @override
  RTCVideoRenderer get localRenderer => _localRenderer;

  @override
  RTCVideoRenderer get remoteRenderer => _remoteRenderer;

  Future<void> _initializeRenderers() async {
    if (_renderersInitialized) return;
    await Future.wait([
      _localRenderer.initialize(),
      _remoteRenderer.initialize(),
    ]);
    _renderersInitialized = true;
  }

  Future<RTCPeerConnection> _prepare({
    required bool video,
    required List<IceServerConfig> iceServers,
    required LocalIceCandidateHandler onIceCandidate,
  }) async {
    await close();
    final generation = ++_generation;
    if (video) {
      await _initializeRenderers();
    }
    final audioSynced = await prepareIosCallAudioEngine();
    final stream = await navigator.mediaDevices.getUserMedia({
      'audio': callAudioConstraints(settings?.callNoiseFilter ?? true),
      'video': video
          ? callVideoConstraints(settings?.callDataSaver ?? false, group: false)
          : false,
    });
    _localStream = stream;
    if (_renderersInitialized) {
      _localRenderer.srcObject = stream;
    }

    final pc = await createPeerConnection({
      'iceServers': iceServers.map((e) => e.toWebRtcJson()).toList(),
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    });
    _peerConnection = pc;
    for (final track in stream.getTracks()) {
      await pc.addTrack(track, stream);
    }
    pc.onIceCandidate = (candidate) {
      final value = candidate.candidate;
      if (value == null || value.isEmpty) return;
      onIceCandidate(value, candidate.sdpMid, candidate.sdpMLineIndex ?? 0);
    };
    pc.onTrack = (event) {
      if (event.streams.isEmpty) return;
      _remoteStream = event.streams.first;
      if (_renderersInitialized) {
        _remoteRenderer.srcObject = _remoteStream;
      }
    };
    pc.onConnectionState = (state) => _states.add(mapState(state));
    if (!audioSynced) {
      unawaited(
        completeIosCallAudioEngineSync(
          initialSynced: audioSynced,
          isCallStillValid: () =>
              _disposeTask == null &&
              _generation == generation &&
              _peerConnection == pc,
          onAsyncFailure: _onAsyncFailure,
          operation: 'call.ios-audio-engine-sync',
        ),
      );
    }
    return pc;
  }

  @override
  Future<String> createOffer({
    required bool video,
    required List<IceServerConfig> iceServers,
    required LocalIceCandidateHandler onIceCandidate,
  }) async {
    final pc = await _prepare(
      video: video,
      iceServers: iceServers,
      onIceCandidate: onIceCandidate,
    );
    if (!video) await videoTools.offerUpgradeChannel(pc);
    final offer = await pc.createOffer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': video,
    });
    await pc.setLocalDescription(offer);
    final sdp = offer.sdp;
    if (sdp == null || sdp.isEmpty)
      throw StateError('WebRTC SDP offer is empty');
    return sdp;
  }

  @override
  Future<String> acceptOffer({
    required String offerSdp,
    required bool video,
    required List<IceServerConfig> iceServers,
    required LocalIceCandidateHandler onIceCandidate,
  }) async {
    final pc = await _prepare(
      video: video,
      iceServers: iceServers,
      onIceCandidate: onIceCandidate,
    );
    if (!video)
      pc.onDataChannel = (channel) => videoTools.receiveChannel(pc, channel);
    await pc.setRemoteDescription(RTCSessionDescription(offerSdp, 'offer'));
    final answer = await pc.createAnswer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': video,
    });
    await pc.setLocalDescription(answer);
    final sdp = answer.sdp;
    if (sdp == null || sdp.isEmpty) {
      throw StateError('WebRTC SDP answer is empty');
    }
    return sdp;
  }

  @override
  Future<void> applyAnswer(String answerSdp) async {
    final pc = _peerConnection;
    if (pc == null) throw StateError('Peer connection is not initialized');
    await pc.setRemoteDescription(RTCSessionDescription(answerSdp, 'answer'));
  }

  @override
  Future<void> addIceCandidate({
    required String candidate,
    required String? sdpMid,
    required int sdpMLineIndex,
  }) async {
    final pc = _peerConnection;
    if (pc == null) throw StateError('Peer connection is not initialized');
    await pc.addCandidate(RTCIceCandidate(candidate, sdpMid, sdpMLineIndex));
  }

  @override
  Future<void> setMuted(bool muted) async {
    for (final track in _localStream?.getAudioTracks() ?? const []) {
      track.enabled = !muted;
      await Helper.setMicrophoneMute(muted, track);
    }
  }

  @override
  Future<void> setSpeakerOn(bool enabled) => Helper.setSpeakerphoneOn(enabled);

  @override
  Future<void> setCameraEnabled(bool enabled) async {
    for (final track in _localStream?.getVideoTracks() ?? const []) {
      track.enabled = enabled;
    }
  }

  @override
  Future<void> switchCamera() async {
    final tracks = _localStream?.getVideoTracks() ?? const [];
    if (tracks.isEmpty) return;
    await Helper.switchCamera(tracks.first);
  }

  @override
  Future<void> close() async {
    _generation++;
    final pc = _peerConnection;
    _peerConnection = null;
    if (pc != null) await videoTools.close();
    if (pc != null) {
      await pc.close();
      await pc.dispose();
    }
    for (final track in _localStream?.getTracks() ?? const []) {
      await track.stop();
    }
    await _localStream?.dispose();
    await _remoteStream?.dispose();
    _localStream = null;
    _remoteStream = null;
    // flutter_webrtc rejects renderer access before initialize(). `_prepare`
    // deliberately calls close() first so a new call can replace an old one;
    // the very first call must therefore leave never-initialized renderers
    // untouched.
    if (_renderersInitialized) {
      _localRenderer.srcObject = null;
      _remoteRenderer.srcObject = null;
    }
  }

  @override
  Future<void> dispose() {
    final active = _disposeTask;
    if (active != null) return active;
    final operation = _dispose();
    _disposeTask = operation;
    return operation;
  }

  Future<void> _dispose() async {
    await close();
    if (_renderersInitialized) {
      await _localRenderer.dispose();
      await _remoteRenderer.dispose();
    }
    videoTools.dispose();
    await _states.close();
  }

  static MediaConnectionState mapState(RTCPeerConnectionState state) =>
      switch (state) {
        RTCPeerConnectionState.RTCPeerConnectionStateNew =>
          MediaConnectionState.newConnection,
        RTCPeerConnectionState.RTCPeerConnectionStateConnecting =>
          MediaConnectionState.connecting,
        RTCPeerConnectionState.RTCPeerConnectionStateConnected =>
          MediaConnectionState.connected,
        RTCPeerConnectionState.RTCPeerConnectionStateDisconnected =>
          MediaConnectionState.disconnected,
        RTCPeerConnectionState.RTCPeerConnectionStateFailed =>
          MediaConnectionState.failed,
        RTCPeerConnectionState.RTCPeerConnectionStateClosed =>
          MediaConnectionState.closed,
      };
}
