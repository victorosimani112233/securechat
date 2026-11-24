import 'dart:io';

import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/native_call_integration.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const call = CallSession(
    callId: 'opaque-call-id',
    peerId: 'account-identity-123',
    peerName: 'Private Person',
    callType: CallType.video,
    direction: CallDirection.incoming,
    state: CallState.ringing,
  );

  test(
    'new sessions default to private presence and notification previews',
    () {
      final session = SessionStore();

      expect(session.shareLastSeen, isFalse);
      expect(session.showNotificationContent, isFalse);
    },
  );

  test('redacted native call payload contains no peer identity', () {
    final payload = nativeCallArguments(call, redactIdentity: true);

    expect(payload['callId'], 'opaque-call-id');
    expect(payload['peerName'], 'Elçim araması');
    expect(payload['peerId'], 'private');
    expect(payload['redactIdentity'], isTrue);
    expect(payload.toString(), isNot(contains('account-identity-123')));
    expect(payload.toString(), isNot(contains('Private Person')));
  });

  test(
    'only the verified name reaches a private system call and its history',
    () {
      final saved = call.copyWith(
        peerName: 'Osman İş',
        hasDeviceContactName: true,
      );
      final payload = nativeCallArguments(
        saved.copyWith(state: CallState.active),
        redactIdentity: true,
      );
      expect(payload['peerName'], 'Osman İş');
      expect(payload['peerId'], 'private');
      expect(payload['redactIdentity'], isFalse);
      final otherPeer = saved.copyWith(peerId: 'other');
      expect(
        nativeCallArguments(otherPeer, redactIdentity: true)['peerName'],
        'Elçim araması',
      );
      final renamed = saved.copyWith(peerName: '~Profile');
      expect(
        nativeCallArguments(renamed, redactIdentity: true)['peerName'],
        'Elçim araması',
      );
    },
  );

  test('native source allowlists exclude session, key and database roots', () {
    final root = Directory.current.path;
    final swift = File('$root/ios/Runner/AppDelegate.swift').readAsStringSync();
    final kotlin = File(
      '$root/android/app/src/main/kotlin/com/securechat/app/MainActivity.kt',
    ).readAsStringSync();

    for (final source in [swift, kotlin]) {
      expect(source, contains('media'));
      expect(source, contains('crash_logs'));
      expect(
        source,
        contains(
          'Only retained media and local redacted diagnostics may leave private app storage',
        ),
      );
    }
    expect(swift, contains('SecureChatPrivateFilePolicy'));
    expect(swift, contains('resolvingSymlinksInPath'));
    expect(swift, isNot(contains('CNContactThumbnailImageDataKey')));
    expect(kotlin, isNot(contains('Phone.PHOTO_URI')));
    expect(kotlin, isNot(contains('externalCacheDir')));
    expect(kotlin, isNot(contains('getExternalFilesDir')));
  });

  test('iOS background and app-switcher privacy hooks register at launch', () {
    final swift = File(
      '${Directory.current.path}/ios/Runner/AppDelegate.swift',
    ).readAsStringSync();

    expect(swift, contains('installPrivacyOverlayHooks()'));
    expect(swift, contains('WorkmanagerPlugin.registerPeriodicTask('));
    expect(swift, contains('com.securechat.app.background.maintenance'));
    expect(
      swift,
      contains('com.securechat.app.background.sender-key-rotation'),
    );
    expect(
      RegExp(
        r'earliestBeginInSeconds:\s*NSNumber\(value:',
      ).allMatches(swift).length,
      2,
    );
  });

  test('iOS CallKit uses the packaged incoming-call ringtone', () {
    final root = Directory.current.path;
    final swift = File('$root/ios/Runner/AppDelegate.swift').readAsStringSync();

    expect(swift, contains('configuration.ringtoneSound = "elcim_bell.wav"'));
    expect(File('$root/ios/Runner/Sounds/elcim_bell.wav').existsSync(), isTrue);
  });

  test('iOS native call tones cover ringing, connected and ended states', () {
    final root = Directory.current.path;
    final swift = File('$root/ios/Runner/AppDelegate.swift').readAsStringSync();
    final project = File(
      '$root/ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();

    expect(swift, contains('final class SecureChatCallTonePlayer'));
    expect(swift, contains('case "startNativeCallRingback"'));
    expect(swift, contains('case "playNativeCallCue"'));
    for (final name in const [
      'elcim_ringback.wav',
      'elcim_call_connected.wav',
      'elcim_call_ended.wav',
    ]) {
      expect(project, contains('$name in Resources'));
      expect(File('$root/ios/Runner/Sounds/$name').existsSync(), isTrue);
    }
  });
}
