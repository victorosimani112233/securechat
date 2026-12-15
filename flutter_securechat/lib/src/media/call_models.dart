import 'dart:convert';

import 'package:crypto/crypto.dart';

enum CallType { voice, video }

/// Bind a sender's direct call ID to that peer's history entry on this device.
String? incomingDirectCallLogId(String senderId, String? callId) {
  if (callId == null ||
      !RegExp(r'^[a-f0-9]{1,16}-[a-f0-9]{32}$').hasMatch(callId)) {
    return null;
  }
  return 'offer-${sha256.convert(utf8.encode(jsonEncode([senderId, callId])))}';
}

/// Arayan dahil bir grup aramasinda bulunabilecek en fazla kisi sayisi.
const int maxGroupCallParticipants = 8;

enum CallDirection { incoming, outgoing }

class ActiveGroupCall {
  const ActiveGroupCall({
    required this.groupId,
    required this.routingToken,
    required this.callId,
    required this.coordinatorId,
    required this.callType,
    required this.mediaE2ee,
    required this.participants,
  });
  final String groupId;
  final String routingToken;
  final String callId;
  final String coordinatorId;
  final CallType callType;
  final bool mediaE2ee;
  final List<String> participants;
}

enum CallState {
  idle,
  initiating,
  ringing,
  connecting,
  active,
  reconnecting,
  ended,
  rejected,
  busy,
  failed,

  /// Calma suresi doldu, kimse cevaplamadi. Hata degil: kayitta "Cevapsiz".
  noAnswer,
}

class CallSession {
  const CallSession({
    required this.callId,
    required this.peerId,
    required this.peerName,
    this.hasDeviceContactName = false,
    required this.callType,
    required this.direction,
    required this.state,
    this.createdAt,
    this.startTime,
    this.duration,
    this.isMuted = false,
    this.isSpeakerOn = false,
    this.isCameraEnabled = true,
    this.isUsingFrontCamera = true,
    this.isRemoteCameraEnabled = true,
    this.isGroupCall = false,
    this.groupId,
    this.peerIds = const [],
    this.connectedPeerIds = const [],
  });

  final String callId;
  final String peerId;
  final String peerName;
  final bool hasDeviceContactName;
  final CallType callType;
  final CallDirection direction;
  final CallState state;
  final DateTime? createdAt;
  final DateTime? startTime;
  final Duration? duration;
  final bool isMuted;
  final bool isSpeakerOn;
  final bool isCameraEnabled;
  final bool isUsingFrontCamera;
  final bool isRemoteCameraEnabled;
  final bool isGroupCall;
  final String? groupId;
  final List<String> peerIds;
  final List<String> connectedPeerIds;

  bool get isTerminal => const {
    CallState.ended,
    CallState.rejected,
    CallState.busy,
    CallState.failed,
    CallState.noAnswer,
  }.contains(state);

  CallSession copyWith({
    CallType? callType,
    String? peerId,
    String? peerName,
    bool? hasDeviceContactName,
    CallState? state,
    DateTime? startTime,
    bool clearStartTime = false,
    Duration? duration,
    bool? isMuted,
    bool? isSpeakerOn,
    bool? isCameraEnabled,
    bool? isUsingFrontCamera,
    bool? isRemoteCameraEnabled,
    List<String>? connectedPeerIds,
    List<String>? peerIds,
  }) => CallSession(
    callId: callId,
    peerId: peerId ?? this.peerId,
    peerName: peerName ?? this.peerName,
    hasDeviceContactName:
        hasDeviceContactName ??
        (this.hasDeviceContactName &&
            (peerId == null || peerId == this.peerId) &&
            (peerName == null || peerName == this.peerName)),
    callType: callType ?? this.callType,
    direction: direction,
    state: state ?? this.state,
    createdAt: createdAt,
    startTime: clearStartTime ? null : startTime ?? this.startTime,
    duration: duration ?? this.duration,
    isMuted: isMuted ?? this.isMuted,
    isSpeakerOn: isSpeakerOn ?? this.isSpeakerOn,
    isCameraEnabled: isCameraEnabled ?? this.isCameraEnabled,
    isUsingFrontCamera: isUsingFrontCamera ?? this.isUsingFrontCamera,
    isRemoteCameraEnabled: isRemoteCameraEnabled ?? this.isRemoteCameraEnabled,
    isGroupCall: isGroupCall,
    groupId: groupId,
    peerIds: peerIds ?? this.peerIds,
    connectedPeerIds: connectedPeerIds ?? this.connectedPeerIds,
  );
}

class IceServerConfig {
  const IceServerConfig({required this.urls, this.username, this.credential});

  final List<String> urls;
  final String? username;
  final String? credential;

  Map<String, Object> toWebRtcJson() => {
    'urls': urls,
    if (username != null) 'username': username!,
    if (credential != null) 'credential': credential!,
  };
}

/// Kabul edilmemis, calmakta olan bir GELEN cagri mi.
///
/// Sistem bildirimindeki "Reddet" ile aktif cagridaki "Kapat" ayni native
/// aksiyona dusuyor; arayan tarafin "reddedildi" ile "gorusme bitti" ayrimini
/// yapabilmesi icin bu ayrim burada verilir.
bool isUnansweredIncomingCall(CallSession session) =>
    session.direction == CallDirection.incoming &&
    (session.state == CallState.ringing ||
        session.state == CallState.initiating);
