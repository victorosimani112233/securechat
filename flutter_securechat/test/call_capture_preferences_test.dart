import 'package:flutter/foundation.dart';
import 'package:flutter_securechat/src/media/media_engine.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android capture receives numeric targets for both call types', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final group in [false, true]) {
      final normal = callVideoConstraints(false, group: group);
      expect(normal['width'], group ? 960 : 1280);
      expect(normal['height'], group ? 540 : 720);
      expect(normal['frameRate'], group ? 24 : 30);
      final low = callVideoConstraints(true, group: group);
      expect(low, {
        'facingMode': 'user',
        'width': 480,
        'height': 270,
        'frameRate': 15,
      });
    }
  });

  test(
    'iOS video constraints stay unchanged and saver caps both call types',
    () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      for (final group in [false, true]) {
        final normal = callVideoConstraints(false, group: group);
        expect(normal['width'], {'ideal': group ? 960 : 1280});
        expect(normal['height'], {'ideal': group ? 540 : 720});
        expect(normal['frameRate'], {'ideal': group ? 24 : 30, 'max': 30});
        final low = callVideoConstraints(true, group: group);
        expect(low['width'], {'ideal': 480});
        expect(low['height'], {'ideal': 270});
        expect(low['frameRate'], {'ideal': 15, 'max': 15});
      }
    },
  );

  test(
    'changing noise suppression preserves echo cancellation and gain control',
    () {
      final session = SessionStore();
      expect(session.callDataSaver, isFalse);
      expect(session.callNoiseFilter, isTrue);
      for (final enabled in [true, false]) {
        final config = callAudioConstraints(enabled);
        expect(config['noiseSuppression'], enabled);
        expect(config['autoGainControl'], isTrue);
        expect(config['echoCancellation'], isTrue);
      }
    },
  );
}
