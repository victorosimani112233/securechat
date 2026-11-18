import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'export gate rejects missing crypto or SQLCipher symbols in the final IPA',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'elcim-ipa-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final ipa = '${directory.path}/app.ipa';
      final fixture = await Process.run('python3', [
        '-c',
        '''
import plistlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'w') as z:
    z.writestr('Payload/Runner.app/Info.plist', plistlib.dumps({
        'CFBundleExecutable': 'Runner', 'CFBundleShortVersionString': '1.0.79',
        'CFBundleVersion': '79'}))
    z.writestr('Payload/Runner.app/Runner', b'fixture')
''',
        ipa,
      ]);
      expect(fixture.exitCode, 0, reason: '${fixture.stderr}');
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

      final valid = await check(symbols);
      expect(valid.exitCode, 0, reason: '${valid.stderr}');
      for (final missing in ['sc_abi_version', 'sqlite3_key']) {
        final invalid = await check(symbols.difference({missing}));
        expect(invalid.exitCode, isNot(0));
        expect(invalid.stderr, contains(missing));
      }
    },
  );
}
