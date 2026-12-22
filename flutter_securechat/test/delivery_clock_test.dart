import 'dart:io';

import 'package:flutter_securechat/src/core/delivery_clock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('authenticated time survives wall clock jumps and invalid headers', () {
    final server = DateTime.utc(2026, 12, 22, 10);
    var device = server.add(const Duration(seconds: 90));
    var elapsed = Duration.zero;
    final clock = DeliveryClock(wallTime: () => device, elapsed: () => elapsed);
    expect(clock.read().toUtc(), device);
    clock.observeServerDate(HttpDate.format(server));
    device = device.subtract(const Duration(days: 1));
    elapsed = const Duration(seconds: 61);
    clock.observeServerDate(null);
    clock.observeServerDate('invalid');
    expect(clock.read().toUtc(), server.add(elapsed));
    clock.observeServerDate(
      HttpDate.format(server.add(const Duration(minutes: 5))),
    );
    expect(clock.read().toUtc(), server.add(const Duration(minutes: 5)));
  });
}
