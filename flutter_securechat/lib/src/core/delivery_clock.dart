import 'dart:io';

import 'package:flutter/foundation.dart';

/// Delivery deadlines use the authenticated server's HTTP Date and elapsed
/// time. Peer timestamps must never be able to advance or reset this clock.
final class DeliveryClock {
  DeliveryClock({DateTime Function()? wallTime, Duration Function()? elapsed})
    : _wallTime = wallTime ?? DateTime.now,
      _elapsed = elapsed ?? _stopwatch();

  static final shared = DeliveryClock();
  static DateTime now() => shared.read();

  final DateTime Function() _wallTime;
  final Duration Function() _elapsed;
  DateTime? _reference;
  Duration _start = Duration.zero;

  static Duration Function() _stopwatch() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  DateTime read() {
    final elapsed = _elapsed();
    if (_reference == null) {
      _reference = _wallTime().toUtc();
      _start = elapsed;
    }
    return _reference!.add(elapsed - _start).toLocal();
  }

  /// Call only after peer pin and WebSocket upgrade validation. Missing or
  /// malformed dates leave the last usable reference intact.
  void observeServerDate(String? date) {
    if (date == null) return;
    try {
      final server = HttpDate.parse(date);
      if (server.year < 2023 || server.year > 2100) return;
      _reference = server;
      _start = _elapsed();
    } on HttpException {
      return;
    } on FormatException {
      return;
    }
  }

  @visibleForTesting
  void reset() => _reference = null;
}
