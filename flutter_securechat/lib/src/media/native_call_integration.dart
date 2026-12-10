import 'dart:async';
import 'package:flutter/services.dart';

import 'call_models.dart';

enum NativeCallEndReason { local, missed, rejected }

enum NativeCallActionType {
  answer,
  end,
  mute,
  unmute,
  speakerOn,
  speakerOff,
  open,
  wake,
}

class NativeCallAction {
  const NativeCallAction({required this.type, required this.callId});
  final NativeCallActionType type;
  final String callId;
}

abstract interface class NativeCallIntegration {
  Stream<NativeCallAction> get actions;
  Future<void> initialize();
  Future<void> reportIncoming(CallSession session);
  Future<void> reportOutgoing(CallSession session);
  Future<void> answer(String callId);
  Future<void> setActive(String callId);
  Future<bool> setSpeaker(String callId, bool enabled);
  Future<void> end(
    String callId, {
    NativeCallEndReason reason = NativeCallEndReason.local,
  });

  /// CallKit ekranindan kabul edilen aramada kabul eylemi HEMEN
  /// tamamlanmaz; Apple baglanti kurulana kadar beklenmesini ister
  /// ("don't fulfill the CXAnswerCallAction immediately"). Baglanti kurulunca
  /// bu cagrilir, kurulamazsa [reportFailed].
  Future<void> confirmAnswered(String callId);

  /// Kabul edilmis ama baglanamamis aramayi CallKit'te "basarisiz" olarak
  /// kapatir; aksi halde arama ekrani sonsuza kadar "baglaniyor" kalir.
  Future<void> reportFailed(String callId);

  /// Push ile arayan bilinmeden baslamis bir calmayi iz birakmadan kapatir.
  /// Arayan engelliyse kullanilir.
  Future<void> dismissPendingIncoming({String? callId});
}

class MethodChannelNativeCallIntegration implements NativeCallIntegration {
  MethodChannelNativeCallIntegration({
    MethodChannel? channel,
    bool Function()? redactIdentity,
  }) : _channel = channel ?? const MethodChannel('com.securechat/native'),
       _redactIdentity = redactIdentity ?? _alwaysRedactIdentity {
    _actions = StreamController<NativeCallAction>.broadcast(
      onListen: _flushPendingActions,
    );
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  /// Own the channel from the first native action, including during registration.
  static Future<MethodChannelNativeCallIntegration> open({
    MethodChannel? channel,
    bool Function()? redactIdentity,
  }) async {
    final integration = MethodChannelNativeCallIntegration(
      channel: channel,
      redactIdentity: redactIdentity,
    );
    try {
      await integration.initialize();
      return integration;
    } catch (_) {
      await integration.dispose();
      rethrow;
    }
  }

  final MethodChannel _channel;
  final bool Function() _redactIdentity;
  late final StreamController<NativeCallAction> _actions;
  final List<NativeCallAction> _pendingActions = [];
  bool _disposed = false;

  @override
  Stream<NativeCallAction> get actions => _actions.stream;

  @override
  Future<void> initialize() => _invoke('registerCallIntegration');

  @override
  Future<void> reportIncoming(CallSession session) =>
      _invoke('reportIncomingCall', _platformCallArguments(session));

  @override
  Future<void> reportOutgoing(CallSession session) =>
      _invoke('reportOutgoingCall', _platformCallArguments(session));

  Map<String, Object?> _platformCallArguments(CallSession session) {
    // Android may show a private notification in full on the lock screen,
    // depending on device settings. Give both systems only the permitted name.
    return nativeCallArguments(session, redactIdentity: _redactIdentity());
  }

  @override
  Future<void> setActive(String callId) =>
      _invoke('setNativeCallActive', {'callId': callId});

  @override
  Future<void> answer(String callId) =>
      _invoke('answerNativeCall', {'callId': callId});

  @override
  Future<bool> setSpeaker(String callId, bool enabled) async =>
      await _channel.invokeMethod<bool>('setCallSpeaker', {
        'callId': callId,
        'enabled': enabled,
      }) ??
      false;

  @override
  Future<void> end(
    String callId, {
    NativeCallEndReason reason = NativeCallEndReason.local,
  }) => _invoke('endNativeCall', {
    'callId': callId,
    if (reason == NativeCallEndReason.missed) 'missed': true,
    if (reason == NativeCallEndReason.rejected) 'rejected': true,
  });

  @override
  Future<void> confirmAnswered(String callId) =>
      _invoke('confirmNativeCallAnswered', {'callId': callId});

  @override
  Future<void> reportFailed(String callId) =>
      _invoke('reportNativeCallFailed', {'callId': callId});

  @override
  Future<void> dismissPendingIncoming({String? callId}) => _invoke(
    'dismissIncomingCallHint',
    {if (callId != null) 'callId': callId},
  );

  Future<void> _invoke(String method, [Map<String, Object?>? arguments]) async {
    await _channel.invokeMethod<void>(method, arguments);
  }

  Future<void> _handleNativeCall(MethodCall call) async {
    if (_disposed) return;
    if (call.method != 'nativeCallAction' || call.arguments is! Map) return;
    final values = Map<Object?, Object?>.from(call.arguments as Map);
    final callId = values['callId']?.toString();
    final action = values['action']?.toString().toLowerCase();
    if (callId == null || action == null) return;
    final type = switch (action) {
      'answer' => NativeCallActionType.answer,
      'end' => NativeCallActionType.end,
      'mute' => NativeCallActionType.mute,
      'unmute' => NativeCallActionType.unmute,
      'speakeron' => NativeCallActionType.speakerOn,
      'speakeroff' => NativeCallActionType.speakerOff,
      'open' => NativeCallActionType.open,
      'wake' => NativeCallActionType.wake,
      _ => null,
    };
    if (type == null) return;
    final event = NativeCallAction(type: type, callId: callId);
    if (_actions.hasListener) {
      _actions.add(event);
    } else {
      if (_pendingActions.length == 8) _pendingActions.removeAt(0);
      _pendingActions.add(event);
    }
  }

  void _flushPendingActions() {
    if (_disposed || _pendingActions.isEmpty) return;
    final pending = List<NativeCallAction>.of(_pendingActions);
    _pendingActions.clear();
    for (final action in pending) {
      _actions.add(action);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _pendingActions.clear();
    _channel.setMethodCallHandler(null);
    await _actions.close();
  }
}

bool _alwaysRedactIdentity() => true;

Map<String, Object?> nativeCallArguments(
  CallSession session, {
  required bool redactIdentity,
}) {
  final hideName =
      redactIdentity && (session.isGroupCall || !session.hasDeviceContactName);
  return {
    'callId': session.callId,
    'peerName': hideName ? 'Elçim araması' : session.peerName,
    // A redacted call must not put an account identifier into an OS-owned
    // Telecom/CallKit payload. Dart routes all native actions by the opaque callId.
    'peerId': redactIdentity ? 'private' : session.peerId,
    'redactIdentity': hideName,
    'hasVideo': session.callType == CallType.video,
  };
}
