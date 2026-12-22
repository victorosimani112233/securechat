import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'export gate verifies iOS app and extension versions and native exports in the final IPA',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'elcim-ipa-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final ipa = '${directory.path}/app.ipa';
      final config = File('ios/Flutter/AppVersion.xcconfig').readAsStringSync();
      String setting(String name) => RegExp(
        '^$name = (.+)\$',
        multiLine: true,
      ).firstMatch(config)![1]!.trim();
      final version = setting('FLUTTER_BUILD_NAME');
      final build = setting('FLUTTER_BUILD_NUMBER');
      Future<void> writeIpa({
        String? appBuild,
        String? extensionBuild,
        String? shareBuild,
        String? broadcastBuild,
        bool includeBroadcast = true,
        String broadcastGroup = 'group.test',
        bool includeShare = true,
        bool includeIPad = false,
        bool broadcastPrivacy = true,
        String? appVersion,
        bool includeExtension = true,
      }) async {
        final fixture = await Process.run('python3', [
          '-c',
          '''
import plistlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'w') as z:
    z.writestr('Payload/Runner.app/Info.plist', plistlib.dumps({
        'UIDeviceFamily': [1, 2] if sys.argv[12] == 'true' else [1],
        'CFBundleIdentifier': 'test.app', 'RTCScreenSharingExtension': 'test.app.broadcast', 'RTCAppGroupIdentifier': 'group.test',
        'CFBundleExecutable': 'Runner', 'ShareGroup': 'group.test', 'CFBundleShortVersionString': sys.argv[2],
        'CFBundleVersion': sys.argv[3]}))
    if sys.argv[6] == 'true':
        z.writestr('Payload/Runner.app/PlugIns/MessageNotification.appex/Info.plist',
                   plistlib.dumps({'CFBundleShortVersionString': sys.argv[4],
                                   'CFBundleVersion': sys.argv[5]}, fmt=plistlib.FMT_BINARY))
    if sys.argv[8] == 'true':
        z.writestr('Payload/Runner.app/PlugIns/ShareExtension.appex/Info.plist',
                   plistlib.dumps({'CFBundleShortVersionString': sys.argv[4], 'CFBundleVersion': sys.argv[7],
                                  'ShareGroup': 'group.test', 'NSExtension': {'NSExtensionPointIdentifier': 'com.apple.share-services'}}))
    if sys.argv[10] == 'true':
        z.writestr('Payload/Runner.app/PlugIns/ScreenBroadcast.appex/Info.plist',
                   plistlib.dumps({'CFBundleShortVersionString': sys.argv[4], 'CFBundleVersion': sys.argv[9],
                                  'CFBundleIdentifier': 'test.app.broadcast', 'ShareGroup': sys.argv[11],
                                  'NSExtension': {'NSExtensionPointIdentifier': 'com.apple.broadcast-services-upload',
                                                  'NSExtensionPrincipalClass': 'ScreenBroadcast.SampleHandler',
                                                  'RPBroadcastProcessMode': 'RPBroadcastProcessModeSampleBuffer'}}))
    z.write('ios/Runner/PrivacyInfo.xcprivacy', 'Payload/Runner.app/PrivacyInfo.xcprivacy')
    if sys.argv[13] == 'true':
        z.write('ios/ScreenBroadcast/PrivacyInfo.xcprivacy',
                'Payload/Runner.app/PlugIns/ScreenBroadcast.appex/PrivacyInfo.xcprivacy')
    z.writestr('Payload/Runner.app/Runner', b'fixture')
''',
          ipa,
          appVersion ?? version,
          appBuild ?? build,
          version,
          extensionBuild ?? build,
          includeExtension.toString(),
          shareBuild ?? build,
          includeShare.toString(),
          broadcastBuild ?? build,
          includeBroadcast.toString(),
          broadcastGroup,
          includeIPad.toString(),
          broadcastPrivacy.toString(),
        ]);
        expect(fixture.exitCode, 0, reason: '${fixture.stderr}');
      }

      final symbols = <String>{
        ...RegExp(r'\b(sc_[a-z_0-9]+)\s*\(')
            .allMatches(
              File(
                'native/securechat_crypto/include/securechat_crypto.h',
              ).readAsStringSync(),
            )
            .map((m) => m[1]!),
        'sqlite3_key',
        'sqlite3_open_v2',
        'sqlite3_prepare_v2',
        'sqlite3_step',
        'sqlite3_close_v2',
        'sqlite3_libversion',
      };
      final exports = File('${directory.path}/exports');
      final xcrun = File('${directory.path}/xcrun');
      await xcrun.writeAsString('#!/bin/sh\ncat "\$TEST_IPA_EXPORTS"\n');
      expect((await Process.run('chmod', ['+x', xcrun.path])).exitCode, 0);
      Future<ProcessResult> check(Set<String> present) async {
        await exports.writeAsString(
          present.map((s) => '0x1000 _$s').join('\n'),
        );
        return Process.run(
          'bash',
          ['tool/verify_ios_ipa_symbols.sh', ipa],
          environment: {
            'PATH': '${directory.path}:${Platform.environment['PATH']}',
            'TEST_IPA_EXPORTS': exports.path,
          },
        );
      }

      await writeIpa();
      final valid = await check(symbols);
      expect(valid.exitCode, 0, reason: '${valid.stderr}');
      expect(
        valid.stdout,
        contains(
          'Runner, MessageNotification, ShareExtension and ScreenBroadcast $version ($build)',
        ),
      );
      for (final missing in ['sc_abi_version', 'sqlite3_key']) {
        final invalid = await check(symbols.difference({missing}));
        expect(invalid.exitCode, isNot(0));
        expect(invalid.stderr, contains(missing));
      }
      for (final target in [
        'Runner',
        'MessageNotification',
        'ShareExtension',
        'ScreenBroadcast',
      ]) {
        await writeIpa(
          appBuild: target == 'Runner' ? '0' : build,
          broadcastBuild: target == 'ScreenBroadcast' ? '0' : build,
          shareBuild: target == 'ShareExtension' ? '0' : build,
          extensionBuild: target == 'MessageNotification' ? '0' : build,
        );
        final invalid = await check(symbols);
        expect(invalid.exitCode, isNot(0));
        expect(
          invalid.stderr,
          contains('$target: IPA $version (0), expected $version ($build)'),
        );
      }
      await writeIpa(broadcastPrivacy: false);
      expect(
        (await check(symbols)).stderr,
        contains('ScreenBroadcast is missing PrivacyInfo.xcprivacy'),
      );
      await writeIpa(includeIPad: true);
      final universal = await check(symbols);
      expect(universal.exitCode, isNot(0));
      expect(universal.stderr, contains('Runner must target iPhone only'));
      await writeIpa(appVersion: '0.1.0');
      final wrongVersion = await check(symbols);
      expect(wrongVersion.exitCode, isNot(0));
      expect(wrongVersion.stderr, contains('Runner: IPA 0.1.0'));
      await writeIpa(includeBroadcast: false);
      expect(
        (await check(symbols)).stderr,
        contains('ScreenBroadcast is missing'),
      );
      await writeIpa(broadcastGroup: 'group.unrelated');
      expect(
        (await check(symbols)).stderr,
        contains('ScreenBroadcast must match'),
      );
      await writeIpa(includeShare: false);
      expect(
        (await check(symbols)).stderr,
        contains('ShareExtension is missing'),
      );
      await writeIpa(includeExtension: false);
      final missingExtension = await check(symbols);
      expect(missingExtension.exitCode, isNot(0));
      expect(
        missingExtension.stderr,
        contains('MessageNotification is missing'),
      );
    },
  );
}
