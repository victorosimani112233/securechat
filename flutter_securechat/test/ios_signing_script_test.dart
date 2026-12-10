import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory fixture;
  late String script;

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('elcim-signing-');
    script = File(
      Platform.environment['IOS_SIGNING_SCRIPT_UNDER_TEST'] ??
          'tool/ios_build.sh',
    ).readAsStringSync();
    await Directory('${fixture.path}/ios/Runner').create(recursive: true);
    await Directory('${fixture.path}/ios/Runner.xcodeproj').create();
    await File(
      '${fixture.path}/ios/Runner/Runner.entitlements',
    ).writeAsString('aps-environment=development\n');
    await File(
      '${fixture.path}/ios/Runner.xcodeproj/project.pbxproj',
    ).writeAsString('PRODUCT_BUNDLE_IDENTIFIER = com.elcim.app;\n');
  });

  tearDown(() => fixture.delete(recursive: true));

  Future<ProcessResult> run(String executable, List<String> args) =>
      Process.run(executable, args, workingDirectory: fixture.path);

  String section(String begin, String end, {String? source}) {
    final contents = source ?? script;
    final start = contents.indexOf(begin);
    expect(start, greaterThanOrEqualTo(0));
    final finish = contents.indexOf(end, start);
    expect(finish, greaterThan(start));
    return contents.substring(start, finish);
  }

  const helpers = '''
set -euo pipefail
step() { :; }
ok() { :; }
note() { :; }
die() { echo "\$1" >&2; exit 1; }
''';

  test(
    'TestFlight passes the selected team and credentials at archive and export',
    () async {
      final release = File('tool/ios_testflight.sh').readAsStringSync();
      final archiveAndExport = section(
        'defines=()',
        r'bash "$script_directory/verify_ios_ipa_symbols.sh"',
        source: release,
      );
      final result = await run('bash', [
        '-c',
        '''
$helpers
project_directory="\$PWD"
team_id=PAIDTEAM01
key_file="\$PWD/test key.p8"
key_id=TESTKEY
issuer=TESTISSUER
trace=false
securechat_dart_defines() { echo --dart-define=EXAMPLE=1; }
flutter() { printf '%s\\n' "\$@" > flutter.args; }
mktemp() { echo "\$PWD/export-options"; }
xcodebuild() {
  printf '%s\\n' "\$@" > "\$1.args"
  case "\$1" in
    archive) mkdir -p "\$archive" ;;
    -exportArchive) mkdir -p build/ios/ipa; touch build/ios/ipa/test.ipa ;;
  esac
}
$archiveAndExport
''',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      Future<List<String>> args(String name) =>
          File('${fixture.path}/$name.args').readAsLines();
      expect(
        await args('flutter'),
        containsAll([
          '--release',
          '--config-only',
          '--obfuscate',
          '--dart-define=EXAMPLE=1',
        ]),
      );
      final archive = await args('archive');
      final export = await args('-exportArchive');
      expect(
        archive,
        containsAll([
          '-workspace',
          'ios/Runner.xcworkspace',
          'Runner',
          'Release',
          'DEVELOPMENT_TEAM=PAIDTEAM01',
          'CODE_SIGN_STYLE=Automatic',
        ]),
      );
      for (final invocation in [archive, export]) {
        expect(
          invocation,
          containsAllInOrder([
            '-allowProvisioningUpdates',
            '-authenticationKeyPath',
            '${fixture.path}/test key.p8',
            '-authenticationKeyID',
            'TESTKEY',
            '-authenticationKeyIssuerID',
            'TESTISSUER',
          ]),
        );
      }
      final plist = File(
        '${fixture.path}/export-options.plist',
      ).readAsStringSync();
      expect(plist, contains('<key>teamID</key><string>PAIDTEAM01</string>'));
    },
  );

  test('automatic update preserves the team Xcode saved locally', () async {
    for (final args in [
      ['init', '-q', '-b', 'main'],
      ['add', '.'],
      [
        '-c',
        'user.name=Signing Test',
        '-c',
        'user.email=test@example.invalid',
        'commit',
        '-qm',
        'fixture',
      ],
    ]) {
      final result = await run('git', args);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }
    final project = File(
      '${fixture.path}/ios/Runner.xcodeproj/project.pbxproj',
    );
    const selected =
        'PRODUCT_BUNDLE_IDENTIFIER = com.elcim.app;\n'
        'DEVELOPMENT_TEAM = PAIDTEAM01;\n';
    await project.writeAsString(selected);
    final result = await run('bash', [
      '-c',
      '''
$helpers
SKIP_GIT_UPDATE=0
signing_files=(ios/Runner/Runner.entitlements ios/Runner.xcodeproj/project.pbxproj)
public_url="\$PWD/no-remote"
github_remote() { echo fixture; }
${section('# --- 1. Depo', '# --- 2. Xcode')}
''',
    ]);
    expect(await project.readAsString(), selected);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(
      await File(
        '${fixture.path}/ios/Runner/Runner.entitlements',
      ).readAsString(),
      'aps-environment=development\n',
    );
  });

  test(
    'Personal Team failure does not remove push or retry with another bundle',
    () async {
      await Directory('${fixture.path}/tool').create();
      final personal = File('${fixture.path}/tool/ios_personal_signing.sh');
      await personal.writeAsString('''#!/usr/bin/env bash
echo push-removed > ios/Runner/Runner.entitlements
echo bundle-changed > ios/Runner.xcodeproj/project.pbxproj
''');
      expect((await run('chmod', ['+x', personal.path])).exitCode, 0);
      final result = await run('bash', [
        '-c',
        '''
$helpers
personal_suffix=""
build_release() {
  echo attempt >> attempts
  echo 'Personal development teams do not support Push Notifications' > "\$build_output"
  return 1
}
${section('step "Release derleme (canli sunucu)"', '# Dart cekirdegi dlsym')}
''',
      ]);
      expect(result.exitCode, 1);
      expect(
        await File(
          '${fixture.path}/ios/Runner/Runner.entitlements',
        ).readAsString(),
        'aps-environment=development\n',
      );
      expect(await File('${fixture.path}/attempts').readAsLines(), ['attempt']);
      expect(
        await File(
          '${fixture.path}/ios/Runner.xcodeproj/project.pbxproj',
        ).readAsString(),
        'PRODUCT_BUNDLE_IDENTIFIER = com.elcim.app;\n',
      );
    },
  );
}
