import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_securechat/src/media/ios_screen_broadcast.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.securechat/native');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late IosScreenBroadcast broadcast;
  late Completer<bool> permission;
  late Completer<void> end;
  setUp(() {
    calls.clear();
    permission = Completer<bool>();
    end = Completer<void>();
    broadcast = IosScreenBroadcast(channel);
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'beginIosBroadcast':
          return permission.future;
        case 'connectIosBroadcast':
          return true;
        case 'waitIosBroadcastEnd':
          await end.future;
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'system stop restores the camera exactly once for this attempt',
    () async {
      permission.complete(true);
      expect(await broadcast.request(), isTrue);
      expect(await broadcast.connect(), isTrue);
      var restored = 0;
      final watch = broadcast.watchEnd(() => restored++);
      end.complete();
      await watch;
      expect(restored, 1);
      await broadcast.close();
      await broadcast.close();
      expect(calls.map((c) => c.method), [
        'beginIosBroadcast',
        'connectIosBroadcast',
        'waitIosBroadcastEnd',
        'stopIosBroadcast',
      ]);
      expect(calls.map((c) => c.arguments).toSet(), hasLength(1));
    },
  );

  test('hangup rejects a late ReplayKit acceptance', () async {
    final pending = broadcast.request();
    await broadcast.close();
    permission.complete(true);
    expect(await pending, isFalse);
    expect(await broadcast.connect(), isFalse);
    expect(calls.map((c) => c.method), [
      'beginIosBroadcast',
      'stopIosBroadcast',
    ]);
  });

  test('a previous end cannot stop the next broadcast', () async {
    permission.complete(true);
    await broadcast.request();
    await broadcast.connect();
    final watch = broadcast.watchEnd(() => fail('stale end'));
    await broadcast.close();
    final next = IosScreenBroadcast(channel);
    expect(await next.request(), isTrue);
    expect(calls.first.arguments, isNot(calls.last.arguments));
    end.complete();
    await watch;
    await next.close();
  });
}
