import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_securechat/src/debug/notification_debug_harness.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/media/native_call_integration.dart';
import 'package:flutter_securechat/src/notifications/message_notification_service.dart';
import 'package:flutter_securechat/src/notifications/missed_call_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('startup notification smoke test is explicit opt-in only', () {
    final source = File('lib/main.dart').readAsStringSync();

    expect(source, contains('SECURECHAT_NOTIFICATION_SMOKE_TEST'));
    expect(source, contains('defaultValue: false'));
    expect(source, contains("'elcim_smoke_test'"));
    expect(source, contains("body: 'Bildirim katmani calisiyor'"));
  });

  test(
    'debug harness drives incoming, missed and privacy notification paths',
    () async {
      final native = _FakeNativeCalls();
      final missed = _FakeMissedCalls();
      final notifications = _FakeNotifications();
      final harness = NotificationDebugHarness(
        nativeCalls: native,
        missedCalls: missed,
        notifications: notifications,
        random: Random(1),
      );

      final incoming = await harness.simulateIncomingCall(
        callerName: 'Debug Alice',
        callType: CallType.video,
      );
      final missedSession = await harness.simulateMissedCall();
      await harness.simulateMessageNotification(
        sender: 'Secret Sender',
        message: 'Secret Body',
        hideContent: true,
      );
      await harness.initializeNotificationChannels();

      expect(native.incoming.single, same(incoming));
      expect(incoming.state, CallState.ringing);
      expect(missed.triggered.single, same(missedSession));
      expect(notifications.initializations, 1);
      expect(notifications.shown.single.title, 'Elçim');
      expect(notifications.shown.single.body, '1 yeni mesaj');
      expect(notifications.shown.single.payload, isNull);
      expect(notifications.shown.single.hideOnLockScreen, isTrue);
    },
  );
}

class _FakeNativeCalls implements NativeCallIntegration {
  final incoming = <CallSession>[];

  @override
  Stream<NativeCallAction> get actions => const Stream.empty();
  @override
  Future<void> initialize() async {}
  @override
  Future<void> reportIncoming(CallSession session) async =>
      incoming.add(session);
  @override
  Future<void> reportOutgoing(CallSession session) async {}
  @override
  Future<void> setActive(String callId) async {}
  @override
  Future<void> answer(String callId) async {}
  @override
  Future<bool> setSpeaker(String callId, bool enabled) async => false;
  @override
  Future<void> end(
    String callId, {
    NativeCallEndReason reason = NativeCallEndReason.local,
  }) async {}

  @override
  Future<void> confirmAnswered(String callId) async {}

  @override
  Future<void> reportFailed(String callId) async {}

  @override
  Future<void> dismissPendingIncoming({String? callId}) async {}
}

class _FakeMissedCalls implements MissedCallLifecycle {
  final triggered = <CallSession>[];
  @override
  void start(CallSession session) {}
  @override
  void cancel(String callId) {}
  @override
  Future<void> triggerNow(CallSession session) async => triggered.add(session);
  @override
  Future<void> close() async {}
}

class _FakeNotifications implements LocalNotificationPresenter {
  final shown = <LocalMessageNotification>[];
  var initializations = 0;
  @override
  Stream<String> get taps => const Stream.empty();
  @override
  Stream<NotificationDismissal> get dismissals => const Stream.empty();
  @override
  Future<void> initialize() async => initializations++;
  @override
  Future<void> show(LocalMessageNotification notification) async =>
      shown.add(notification);
  @override
  Future<void> reconcileDismissals() async {}
  @override
  Future<void> cancelAll() async {}
}
