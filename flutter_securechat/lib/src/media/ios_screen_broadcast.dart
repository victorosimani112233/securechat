import 'package:flutter/services.dart';

/// One ReplayKit picker and its matching flutter_webrtc socket.
class IosScreenBroadcast {
  IosScreenBroadcast(this._channel);

  final MethodChannel _channel;
  static int _nextAttempt = 0;
  final int _attempt = ++_nextAttempt;
  bool _closed = false;

  // The native panel owns the real system picker. Don't open a second picker.
  static const videoConstraints = {'deviceId': 'broadcast-manual'};

  Future<bool> request() async {
    if (_closed) return false;
    final accepted = await _channel.invokeMethod<bool>(
      'beginIosBroadcast',
      _attempt,
    );
    return !_closed && accepted == true;
  }

  Future<bool> connect() async {
    if (_closed) return false;
    final live = await _channel.invokeMethod<bool>(
      'connectIosBroadcast',
      _attempt,
    );
    return !_closed && live == true;
  }

  Future<void> watchEnd(void Function() onEnd) async {
    if (_closed) return;
    try {
      await _channel.invokeMethod<void>('waitIosBroadcastEnd', _attempt);
    } on PlatformException {
      // If the control channel fails, restore the camera.
    } on MissingPluginException {
      // The engine was detached.
    }
    if (!_closed) onEnd();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _channel.invokeMethod<void>('stopIosBroadcast', _attempt);
    } on PlatformException {
      // Continue releasing the WebRTC track even if ReplayKit stopped first.
    } on MissingPluginException {
      // The engine was detached.
    }
  }
}
