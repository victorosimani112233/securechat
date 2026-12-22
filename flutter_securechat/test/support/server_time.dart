import 'dart:io';

import 'package:flutter_securechat/src/core/delivery_clock.dart';
import 'package:flutter_test/flutter_test.dart';

/// Supply the WSS handshake time independently of the message timestamp.
void useServerDate(DateTime timestamp) {
  DeliveryClock.shared.observeServerDate(HttpDate.format(timestamp));
  addTearDown(DeliveryClock.shared.reset);
}
