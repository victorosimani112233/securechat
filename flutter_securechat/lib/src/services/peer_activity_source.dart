import 'dart:async';

import '../core/signal_message.dart';
import '../incoming/incoming_message_handler.dart';
import 'session_store.dart';
import 'signaling_service.dart';

class AppPeerActivity {
  const AppPeerActivity({
    this.isTyping = false,
    this.isOnline = false,
    this.lastSeen,
  });

  final bool isTyping;
  final bool isOnline;
  final DateTime? lastSeen;

  @override
  bool operator ==(Object other) =>
      other is AppPeerActivity &&
      other.isTyping == isTyping &&
      other.isOnline == isOnline &&
      other.lastSeen == lastSeen;

  @override
  int get hashCode => Object.hash(isTyping, isOnline, lastSeen);
}

abstract interface class AppPeerActivitySource {
  Stream<AppPeerActivity> watch(String peerId);
}

/// Presentation adapter for the incoming signaling state.
///
/// Feature widgets consume only the privacy-safe activity projection and do
/// not depend on the incoming-message/WebSocket implementation.
class IncomingPeerActivitySource implements AppPeerActivitySource {
  const IncomingPeerActivitySource(
    this._incoming, {
    required SignalingService signaling,
    required SessionStore session,
  }) : _signaling = signaling,
       _session = session;

  final IncomingMessageHandler _incoming;
  final SignalingService _signaling;
  final SessionStore _session;

  @override
  Stream<AppPeerActivity> watch(String peerId) {
    late final StreamController<AppPeerActivity> controller;
    StreamSubscription<Map<String, bool>>? typingSubscription;
    StreamSubscription<SignalMessage>? presenceSubscription;
    StreamSubscription<SignalingStatus>? statusSubscription;
    var typing = false;
    var online = false;
    var subscribed = false;
    var closing = false;
    var connection = 0;
    int? requestedConnection;
    Future<void>? pendingSubscription;
    DateTime? lastSeen;
    AppPeerActivity? previous;

    void emit() {
      final next = AppPeerActivity(
        isTyping: typing,
        isOnline: online,
        lastSeen: lastSeen,
      );
      if (next == previous || controller.isClosed) return;
      previous = next;
      controller.add(next);
    }

    Future<void> subscribe(String userId, int current) async {
      var sent = false;
      try {
        sent = await _signaling.send(
          PresenceSubscribeSignal(
            senderId: userId,
            recipientId: peerId,
            timestamp: DateTime.now(),
          ),
        );
      } catch (_) {
        // Retry on the next connection.
      }
      if (connection != current) return;
      subscribed = sent;
      if (!sent) requestedConnection = null;
    }

    void requestSubscription() {
      final userId = _session.userId;
      if (closing ||
          requestedConnection == connection ||
          userId == null ||
          !_signaling.currentStatus.isConnected)
        return;
      requestedConnection = connection;
      pendingSubscription = subscribe(userId, connection);
    }

    controller = StreamController<AppPeerActivity>(
      onListen: () {
        typingSubscription = _incoming.typingStates.listen((states) {
          typing = states[peerId] ?? false;
          emit();
        }, onError: controller.addError);
        // Each subscription receives a fresh server response. Replaying an
        // old snapshot here would show the previous session's online state.
        presenceSubscription = _signaling.incoming.listen(
          (signal) {
            if (signal is! PresenceUpdateSignal ||
                signal.senderId != peerId ||
                requestedConnection != connection ||
                !_signaling.currentStatus.isConnected)
              return;
            online = signal.isOnline;
            lastSeen = signal.hideLastSeen ? null : signal.lastSeen;
            emit();
          },
          onError: (Object _, StackTrace __) {
            // The incoming-message handler owns transport error reporting.
          },
        );
        statusSubscription = _signaling.statuses.listen((status) {
          if (status.isConnected) {
            requestSubscription();
          } else {
            connection++;
            subscribed = false;
            online = false;
            typing = false;
            lastSeen = null;
            emit();
          }
        }, onError: controller.addError);
      },
      onCancel: () async {
        closing = true;
        await statusSubscription?.cancel();
        await pendingSubscription;
        final userId = _session.userId;
        if (subscribed &&
            userId != null &&
            _signaling.currentStatus.isConnected) {
          try {
            await _signaling.send(
              PresenceUnsubscribeSignal(
                senderId: userId,
                recipientId: peerId,
                timestamp: DateTime.now(),
              ),
            );
          } catch (_) {
            // Socket teardown also clears the server-side subscription.
          }
        }
        await typingSubscription?.cancel();
        await presenceSubscription?.cancel();
      },
    );
    return controller.stream;
  }
}
