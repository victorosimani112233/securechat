import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android call notification lifecycle uses one immutable CallStyle', () {
    final root = Directory.current.path;
    final notifications = File(
      '$root/android/app/src/main/kotlin/com/securechat/app/'
      'SecureChatCallNotificationManager.kt',
    ).readAsStringSync();
    final activity = File(
      '$root/android/app/src/main/kotlin/com/securechat/app/MainActivity.kt',
    ).readAsStringSync();
    final connection = File(
      '$root/android/app/src/main/kotlin/com/securechat/app/'
      'SecureChatConnectionService.kt',
    ).readAsStringSync();
    final controller = File(
      '$root/android/app/src/main/kotlin/com/securechat/app/'
      'SecureChatNativeCallController.kt',
    ).readAsStringSync();
    final pushReceiver = File(
      '$root/android/app/src/main/kotlin/com/securechat/app/'
      'SecureChatFirebaseMessagingReceiver.kt',
    ).readAsStringSync();
    final service = File(
      '$root/android/app/src/main/kotlin/com/securechat/app/'
      'SecureChatCallService.kt',
    ).readAsStringSync();
    final tones = File(
      '$root/android/app/src/main/kotlin/com/securechat/app/'
      'SecureChatCallTonePlayer.kt',
    ).readAsStringSync();
    final manifest = File(
      '$root/android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final rawResourceKeepRules = File(
      '$root/android/app/src/main/res/raw/keep.xml',
    ).readAsStringSync();

    expect(notifications, contains('const val NOTIFICATION_ID = 1200'));
    expect(notifications, contains('CallStyle.forIncomingCall'));
    expect(notifications, contains('incoming_call_channel_v2'));
    expect(notifications, contains('R.raw.elcim_bell'));
    expect(notifications, contains('USAGE_NOTIFICATION_RINGTONE'));
    expect(notifications, contains('Notification.FLAG_INSISTENT'));
    expect(notifications, contains('enableVibration(true)'));
    expect(notifications, contains('CallStyle.forOngoingCall'));
    expect(notifications, contains('setFullScreenIntent'));
    expect(notifications, contains('VISIBILITY_PRIVATE'));
    expect(notifications, contains('setPublicVersion'));
    expect(notifications, contains('unlockedPeerName'));
    expect(notifications, contains('PendingIntent.FLAG_IMMUTABLE'));
    expect(
      notifications,
      contains('.notify(callId, NOTIFICATION_ID, notification)'),
    );
    expect(notifications, contains('.cancel(callId, NOTIFICATION_ID)'));
    expect(notifications, contains('SecureChatCallService.start'));
    expect(controller, contains('notifications.showIncoming(info)'));
    expect(
      controller,
      matches(
        RegExp(r'try\s*\{\s*val includeInHistory = register\(appContext\)'),
      ),
    );
    expect(controller, contains('incoming_telecom_unavailable:'));
    expect(notifications, contains('incoming_notification_posted'));
    expect(notifications, contains('call_notification_permission_denied'));
    expect(
      controller,
      contains('NativeCallRegistry.isEndedOffer(info.callId)'),
    );
    expect(controller, contains('NativeCallRegistry.promoteHint(info)'));
    expect(controller, contains('NativeCallRegistry.scheduleHintExpiry('));
    expect(pushReceiver, contains('PushHintCipher.open(key, encryptedHint)'));
    expect(pushReceiver, contains('PushHintCipher.openCallReference('));
    expect(pushReceiver, contains('NativeCallRegistry.isEndedOffer('));
    expect(
      pushReceiver,
      contains('SecureChatNativeCallController.reportIncoming('),
    );
    expect(pushReceiver, contains('NativeCallRegistry.emitWake('));
    expect(activity, contains('callNotifications.showConnecting(info)'));
    expect(activity, contains('callNotifications.showEstablished(info)'));
    expect(activity, contains('handleCallNotificationIntent(intent)'));
    expect(activity, contains('unlockedPeerName'));
    expect(
      activity,
      contains('NativeCallRegistry.dismissHint(expectedCallId)'),
    );
    expect(connection, contains('pendingActions'));
    expect(connection, contains('endedOffers'));
    expect(connection, contains('fun emitWake('));
    expect(connection, contains('fun scheduleHintExpiry('));
    expect(connection, contains('fun expireHintIfCurrent('));
    expect(connection, contains('fun isEndedOffer('));
    expect(connection, contains('HINT_LIFETIME_MS'));
    expect(connection, contains('emitResolved("open", callId)'));
    expect(connection, contains('notifications.showConnecting(info)'));
    expect(connection, contains('setAudioModeIsVoip(true)'));
    expect(connection, contains('requestCallEndpointChange('));
    expect(connection, contains('setAudioRoute(route)'));
    expect(connection, contains('CallAudioState.ROUTE_SPEAKER'));
    expect(activity, contains('"setCallSpeaker" -> setCallSpeaker'));
    expect(activity, contains('"startNativeCallRingback"'));
    expect(activity, contains('"stopNativeCallTones"'));
    expect(activity, contains('"playNativeCallCue"'));
    expect(tones, contains('USAGE_VOICE_COMMUNICATION_SIGNALLING'));
    expect(tones, contains('R.raw.elcim_ringback'));
    expect(tones, contains('R.raw.elcim_call_connected'));
    expect(tones, contains('R.raw.elcim_call_ended'));
    expect(service, contains('startForeground('));
    expect(service, contains('FOREGROUND_SERVICE_TYPE_PHONE_CALL'));
    expect(service, contains('NativeCallRegistry.emit("end", callId)'));
    expect(service, contains('stopForeground(STOP_FOREGROUND_REMOVE)'));
    expect(service, contains('PendingIntent.FLAG_IMMUTABLE'));
    expect(manifest, contains('android:name=".SecureChatCallService"'));
    expect(manifest, contains('android:foregroundServiceType="phoneCall"'));
    expect(rawResourceKeepRules, contains('tools:keep="@raw/elcim_*"'));
  });
}
