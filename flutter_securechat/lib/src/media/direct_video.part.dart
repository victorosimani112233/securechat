part of 'media_engine.dart';

enum VideoRequest { idle, outgoing, incoming, preparing, video }

/// One ordered DTLS channel on the existing call. Camera access requires a
/// local request or explicit acceptance, even for an authenticated peer.
class DirectVideoTools extends ChangeNotifier {
  DirectVideoTools(this.engine);
  final WebRtcMediaEngine engine;
  static const _label = 'elcim.video.v1';
  RTCDataChannel? _channel;
  MediaStream? _capture;
  IosScreenBroadcast? _broadcast;
  MediaStream? _upgradeCamera;
  RTCRtpSender? _upgradeSender;
  VoidCallback? onVideoReady;
  Timer? _timeout;
  String? _request;
  VideoRequest _state = VideoRequest.idle;
  VideoRequest get state => _state;
  bool get available =>
      _channel?.state == RTCDataChannelState.RTCDataChannelOpen;
  bool get sharing => _capture != null;
  bool blurred = false;
  bool _busy = false;
  bool _nativePip = false;
  int _serial = 0;
  MediaStreamTrack? get _camera =>
      engine._localStream?.getVideoTracks().firstOrNull;
  bool get canChange => !_busy;

  Future<void> offerUpgradeChannel(RTCPeerConnection pc) async {
    try {
      receiveChannel(
        pc,
        await pc.createDataChannel(_label, RTCDataChannelInit()),
      );
    } catch (_) {
      // A peer without data channels can still carry the original voice call.
    }
  }

  void receiveChannel(RTCPeerConnection pc, RTCDataChannel channel) {
    if (pc != engine._peerConnection ||
        channel.label != _label ||
        _channel != null)
      return;
    _channel = channel;
    channel.onDataChannelState = (_) {
      if (_channel == channel) notifyListeners();
    };
    channel.onMessage = (m) {
      if (_channel == channel && !m.isBinary && m.text.length < 65536)
        unawaited(_receive(pc, m.text));
    };
  }

  void _transition(VideoRequest next) {
    _timeout?.cancel();
    _state = next;
    if (next == VideoRequest.incoming || next == VideoRequest.outgoing) {
      _timeout = Timer(
        const Duration(seconds: 30),
        () => _transition(VideoRequest.idle),
      );
    }
    if (next == VideoRequest.idle) _request = null;
    notifyListeners();
  }

  Future<void> _send(String cmd, [String data = '']) async {
    if (!available || _request == null)
      throw StateError('Video control unavailable');
    await _channel!.send(RTCDataChannelMessage('$cmd|$_request|$data'));
  }

  Future<void> request() async {
    if (!available || state != VideoRequest.idle || _camera != null) return;
    _request = DateTime.now().microsecondsSinceEpoch.toString();
    _transition(VideoRequest.outgoing);
    try {
      await _send('request');
    } catch (_) {
      _transition(VideoRequest.idle);
      rethrow;
    }
  }

  Future<void> respond(bool accept) async {
    if (state != VideoRequest.incoming) return;
    final pc = engine._peerConnection!;
    final id = _request;
    _transition(VideoRequest.preparing);
    try {
      if (!accept) {
        await _send('no');
        _transition(VideoRequest.idle);
        return;
      }
      await _openCamera(pc, id);
      await _send('yes');
      _startTimeout(pc);
    } catch (_) {
      if (pc == engine._peerConnection) await _abort(pc);
      rethrow;
    }
  }

  void _startTimeout(RTCPeerConnection pc) {
    if (engine._peerConnection != pc || state != VideoRequest.preparing) return;
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 25), () => unawaited(_abort(pc)));
  }

  Future<void> _openCamera(RTCPeerConnection pc, String? id) async {
    final stream = await navigator.mediaDevices.getUserMedia({
      'audio': false,
      'video': callVideoConstraints(engine.settings?.callDataSaver ?? false),
    });
    if (pc != engine._peerConnection ||
        _request != id ||
        _state != VideoRequest.preparing) {
      await _release(stream);
      throw StateError('Call has ended');
    }
    _upgradeCamera = stream;
    await engine._initializeRenderers();
    if (pc != engine._peerConnection || _request != id)
      throw StateError('Call has ended');
    final track = stream.getVideoTracks().single;
    final local = engine._localStream!;
    await local.addTrack(track);
    if (engine._peerConnection != pc || _request != id)
      throw StateError('Call has ended');
    final sender = await pc.addTrack(track, local);
    if (engine._peerConnection != pc || _request != id) {
      try {
        await pc.removeTrack(sender);
      } catch (_) {}
      throw StateError('Call has ended');
    }
    _upgradeSender = sender;
  }

  bool _initiated = false;
  Future<void> _receive(RTCPeerConnection pc, String text) async {
    final parts = text.split('|');
    if (parts.length != 3 || !RegExp(r'^\d{1,20}$').hasMatch(parts[1])) return;
    final [command, id, sdp] = parts;
    if (command == 'request' &&
        _state == VideoRequest.idle &&
        _camera == null) {
      _initiated = false;
      _request = id;
      _transition(VideoRequest.incoming);
      return;
    }
    if (id != _request || _state == VideoRequest.video) return;
    try {
      if (command == 'no') {
        await _abort(pc, notify: false);
        return;
      }
      if (command == 'yes' && state == VideoRequest.outgoing) {
        _initiated = true;
        _transition(VideoRequest.preparing);
        await _openCamera(pc, id);
        final offer = await pc.createOffer();
        await pc.setLocalDescription(offer);
        if (engine._peerConnection != pc || _request != id) return;
        await _send('offer', offer.sdp!);
        _startTimeout(pc);
        return;
      }
      if (state != VideoRequest.preparing ||
          _upgradeSender == null ||
          !sdp.contains('m=video '))
        return;
      if (command == 'offer' && !_initiated) {
        await pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
        final answer = await pc.createAnswer();
        await pc.setLocalDescription(answer);
        if (engine._peerConnection != pc || _request != id) return;
        await _send('answer', answer.sdp!);
      } else if (command == 'answer' && _initiated) {
        await pc.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
      } else {
        return;
      }
      if (engine._peerConnection != pc || _request != id) return;
      engine._localRenderer.srcObject = engine._localStream;
      engine._remoteRenderer.srcObject = engine._remoteStream;
      _transition(VideoRequest.video);
      onVideoReady?.call();
    } catch (_) {
      await _abort(pc);
    }
  }

  Future<void> _abort(RTCPeerConnection pc, {bool notify = true}) async {
    if (engine._peerConnection != pc || state == VideoRequest.video) return;
    _timeout?.cancel();
    if (notify) {
      try {
        await _send('no');
      } catch (_) {}
    }
    if (engine._peerConnection != pc) return;
    final sender = _upgradeSender;
    final camera = _upgradeCamera;
    _upgradeSender = null;
    _upgradeCamera = null;
    if (camera != null) {
      try {
        if (sender != null) await pc.removeTrack(sender);
        await engine._localStream?.removeTrack(camera.getVideoTracks().first);
      } catch (_) {
      } finally {
        await _release(camera);
      }
    }
    if (engine._peerConnection == pc) _transition(VideoRequest.idle);
  }

  Future<void> pictureInPicture() async {
    final track = engine._remoteStream?.getVideoTracks().firstOrNull;
    if (track == null) throw StateError('Video unavailable');
    _nativePip =
        await _nativeCallAudioChannel.invokeMethod<bool>(
          'enterVideoPip',
          track.id,
        ) ==
        true;
    if (!_nativePip) throw StateError('PiP unavailable');
  }

  Future<void> changeBlur(bool enabled) async {
    final camera = _camera;
    if (camera == null || sharing) throw StateError('Camera unavailable');
    final result = await _nativeCallAudioChannel.invokeMethod<bool>(
      'videoBlur',
      {'id': camera.id, 'enabled': enabled},
    );
    if (result != true) throw StateError('Blur unavailable');
    if (camera == _camera) {
      blurred = enabled;
      notifyListeners();
    }
  }

  Future<RTCRtpSender> _sender(RTCPeerConnection pc) async =>
      (await pc.getSenders()).firstWhere((s) => s.track?.kind == 'video');

  Future<void> shareScreen() async {
    final pc = engine._peerConnection;
    if (_busy || sharing || pc == null || _camera?.enabled != true) return;
    final serial = _serial;
    _busy = true;
    notifyListeners();
    MediaStream? stream;
    final broadcast = Platform.isIOS
        ? IosScreenBroadcast(_nativeCallAudioChannel)
        : null;
    _broadcast = broadcast;
    try {
      if (broadcast != null && !await broadcast.request()) return;
      if (Platform.isAndroid) {
        if (!await Helper.requestCapturePermission() || serial != _serial)
          return;
        final started = await _nativeCallAudioChannel.invokeMethod<bool>(
          'startProjection',
        );
        if (started != true) throw StateError('Projection unavailable');
      }
      if (serial != _serial) return;
      stream = await navigator.mediaDevices.getDisplayMedia({
        'video': broadcast == null ? true : IosScreenBroadcast.videoConstraints,
        'audio': false,
      });
      if (serial != _serial) return;
      if (broadcast != null && !await broadcast.connect()) return;
      if (serial != _serial) return;
      final track = stream.getVideoTracks().single;
      final sender = await _sender(pc);
      if (serial != _serial || _camera?.enabled != true) return;
      await sender.replaceTrack(track);
      if (serial != _serial) return;
      if (_camera?.enabled != true) {
        await sender.replaceTrack(_camera);
        return;
      }
      _capture = stream;
      void restoreCamera() {
        if (_capture == stream) {
          unawaited(stopShare().catchError((Object _) {}));
        }
      }

      track.onEnded = restoreCamera;
      if (broadcast != null) unawaited(broadcast.watchEnd(restoreCamera));
      // Android restarts only enabled capturers on activity resume. The
      // sender already carries the screen, and the camera preview is detached.
      if (!Platform.isAndroid) _camera?.enabled = false;
      // Rendering the shared screen inside itself creates an endless mirror.
      engine._localRenderer.srcObject = null;
    } finally {
      if (stream == null || _capture != stream) {
        if (broadcast != null) await broadcast.close();
        if (_broadcast == broadcast) _broadcast = null;
        if (stream != null) await _release(stream);
      }
      if (_capture == null && Platform.isAndroid) await _stopProjection();
      _busy = false;
      if (serial == _serial) notifyListeners();
    }
  }

  Future<void> _stopProjection() async {
    try {
      await _nativeCallAudioChannel.invokeMethod<void>('stopProjection');
    } catch (_) {}
  }

  Future<void> stopShare({bool resumeCamera = true}) async {
    final stream = _capture;
    if (stream == null) return;
    _capture = null;
    final broadcast = _broadcast;
    _broadcast = null;
    _busy = true;
    final pc = engine._peerConnection;
    try {
      if (broadcast != null) await broadcast.close();
      if (pc != null && pc == engine._peerConnection) {
        final sender = await _sender(pc);
        if (pc != engine._peerConnection) return;
        _camera?.enabled = resumeCamera;
        await sender.replaceTrack(_camera);
        if (pc != engine._peerConnection) return;
        engine._localRenderer.srcObject = engine._localStream;
      }
    } finally {
      await _release(stream);
      if (Platform.isAndroid) await _stopProjection();
      _busy = false;
      if (pc != null && engine._peerConnection == pc) notifyListeners();
    }
  }

  Future<void> _release(MediaStream stream) async {
    for (final track in stream.getTracks()) {
      track.onEnded = null;
      try {
        await track.stop();
      } catch (_) {}
    }
    try {
      await stream.dispose();
    } catch (_) {}
  }

  Future<void> close() async {
    _serial++;
    _timeout?.cancel();
    _state = VideoRequest.idle;
    _request = null;
    final channel = _channel;
    _channel = null;
    channel?.onMessage = null;
    channel?.onDataChannelState = null;
    _upgradeSender = null;
    final camera = _upgradeCamera;
    _upgradeCamera = null;
    if (sharing) await stopShare();
    final pending = _broadcast;
    _broadcast = null;
    if (pending != null) await pending.close();
    if (blurred || _nativePip) {
      try {
        await _nativeCallAudioChannel.invokeMethod<void>('clearVideoEffects');
      } catch (_) {}
    }
    blurred = false;
    _nativePip = false;
    if (camera != null) {
      try {
        await engine._localStream?.removeTrack(camera.getVideoTracks().first);
      } catch (_) {}
      await _release(camera);
    }
  }
}
