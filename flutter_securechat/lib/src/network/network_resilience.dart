import 'dart:async';

import '../core/signal_message.dart';
import '../services/signaling_service.dart';
import '../services/async_operation_tracker.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart';

class QueueFlushResult {
  const QueueFlushResult({required this.sent, required this.remaining});

  final int sent;
  final int remaining;
}

/// Persistent offline signaling queue. Only already-encrypted wire signals are
/// accepted, so plaintext never enters the queue even transiently.
class OfflineMessageQueue {
  OfflineMessageQueue({
    required SecureChatDatabase database,
    required SignalingService signaling,
    AsyncOperationFailureHandler? onAsyncFailure,
    DateTime Function() now = DateTime.now,
  }) : _database = database,
       _signaling = signaling,
       _onAsyncFailure = onAsyncFailure,
       _now = now,
       _operations = AsyncOperationTracker(onFailure: onAsyncFailure);

  final DateTime Function() _now;

  final SecureChatDatabase _database;
  final SignalingService _signaling;
  final AsyncOperationFailureHandler? _onAsyncFailure;
  final AsyncOperationTracker _operations;
  StreamSubscription<SignalingStatus>? _connectionSubscription;
  Future<QueueFlushResult>? _activeFlush;
  var _sequence = 0;
  Future<void>? _closeTask;
  bool _closed = false;

  void start() {
    if (_closed) throw StateError('Offline message queue is closed');
    _connectionSubscription ??= _signaling.statuses.listen((status) {
      if (status.isConnected && !_closed) {
        _operations.run('offline-queue.flush', flushQueue());
      }
    });
    // Startup cleanup enforces local retention even if the device is still
    // offline. A concurrent connected-status flush coalesces via _activeFlush.
    _operations.run('offline-queue.startup-flush', flushQueue());
  }

  Future<bool> sendOrQueue(SignalMessage encryptedSignal) async {
    if (encryptedSignal is! EncryptedSignalMessage &&
        encryptedSignal is! GroupMessageFanoutSignal &&
        encryptedSignal is! FileTransferSignal) {
      throw ArgumentError.value(
        encryptedSignal.type,
        'encryptedSignal',
        'Offline queue accepts encrypted payload signals only',
      );
    }
    if (encryptedSignal is EncryptedSignalMessage && encryptedSignal.liveOnly) {
      return _sendSafely('offline-queue.live', encryptedSignal);
    }
    if (await _sendSafely('offline-queue.send', encryptedSignal)) return true;

    final now = DateTime.now().microsecondsSinceEpoch;
    await _database.pendingSignals.put(
      PendingSignalEntity(
        id: '$now-${_sequence++}',
        encodedSignal: encryptedSignal.encode(),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    return false;
  }

  /// Mesaj ciphertext'ini gondermeden once sifreli yerel outbox'a yazar.
  /// Socket basarisindan sonra silmez; yalniz alicinin E2EE DELIVERED makbuzu
  /// bu kaydi kaldirabilir.
  Future<bool> sendReliably(
    EncryptedSignalMessage encryptedSignal, {
    required String messageId,
  }) async {
    final deliveryId = encryptedSignal.deliveryId;
    if (deliveryId == null ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(deliveryId)) {
      throw ArgumentError.value(
        deliveryId,
        'encryptedSignal.deliveryId',
        'Reliable messages require a 256-bit delivery id',
      );
    }
    await _database.pendingSignals.putReliableIfAbsent(
      PendingSignalEntity(
        id: deliveryId,
        encodedSignal: encryptedSignal.encode(),
        createdAt: _now().millisecondsSinceEpoch,
        messageId: messageId,
        recipientId: encryptedSignal.recipientId,
        retainUntilReceipt: true,
      ),
    );
    final sent = await _sendPending('reliable-outbox.send', encryptedSignal);
    if (sent == null) return true;
    if (sent) {
      await _database.pendingSignals.markSent(
        deliveryId,
        _now().millisecondsSinceEpoch,
      );
    } else {
      await _database.pendingSignals.incrementAttempts(deliveryId);
    }
    // Yerel sifreli outbox'a atomik olarak kabul edilmesi mesaj kaybi
    // olmadan kullanici akisinin devam etmesi icin yeterlidir.
    return true;
  }

  Future<void> acknowledgeReceipt(String messageId, String recipientId) =>
      _database.pendingSignals.deleteDelivered(messageId, recipientId);

  Future<int> getPendingCount() => _database.pendingSignals.count();

  /// Include records committed while an earlier flush was taking its snapshot.
  Future<QueueFlushResult> flushEnqueuedSignals() async {
    await _activeFlush;
    return flushQueue();
  }

  Future<QueueFlushResult> flushQueue() {
    final running = _activeFlush;
    if (running != null) return running;
    final flush = _flush();
    _activeFlush = flush;
    return flush.whenComplete(() => _activeFlush = null);
  }

  Future<QueueFlushResult> _flush() async {
    var sent = 0;
    final snapshot = await _database.pendingSignals.getAll();
    final now = _now();
    final retentionCutoff = now
        .subtract(reliableOutboxRetention)
        .millisecondsSinceEpoch;
    for (final pending in snapshot) {
      if (pending.retainUntilReceipt && pending.createdAt < retentionCutoff) {
        await _database.pendingSignals.delete(pending.id);
        final messageId = pending.messageId;
        if (messageId != null) {
          await _database.messages.markFailedIfUndelivered(messageId);
        }
        continue;
      }
      if (!_resendDue(pending, now)) continue;
      final SignalMessage signal;
      try {
        signal = SignalMessage.decode(pending.encodedSignal);
      } on FormatException {
        await _discardMalformed(pending);
        continue;
      } on TypeError {
        await _discardMalformed(pending);
        continue;
      }
      if ((signal is EncryptedSignalMessage && signal.liveOnly) ||
          (pending.retainUntilReceipt && signal is! EncryptedSignalMessage)) {
        await _database.pendingSignals.delete(pending.id);
        continue;
      }
      // A shared/background engine can momentarily belong to another session.
      if (_signaling.currentUserId != null &&
          signal.senderId != _signaling.currentUserId)
        continue;
      final invite = _groupInviteId.firstMatch(pending.id);
      if (invite != null) {
        final group = await _database.conversations.getById(invite.group(1)!);
        final members = (group?.groupMembers ?? '').split(',');
        if (group?.isGroup != true ||
            !members.contains(signal.senderId) ||
            !members.contains(signal.recipientId)) {
          await _database.pendingSignals.delete(pending.id);
          continue;
        }
      }
      final deliveredToSocket = await _sendPending(
        'offline-queue.flush-send',
        signal,
        row: pending,
      );
      if (deliveredToSocket == null) continue;
      if (deliveredToSocket) {
        if (pending.retainUntilReceipt) {
          await _database.pendingSignals.markSent(
            pending.id,
            now.millisecondsSinceEpoch,
          );
        } else {
          await _database.pendingSignals.delete(pending.id);
        }
        sent++;
      } else {
        await _database.pendingSignals.incrementAttempts(pending.id);
        break;
      }
    }
    return QueueFlushResult(
      sent: sent,
      remaining: await _database.pendingSignals.count(),
    );
  }

  // This is the persisted ID format used by ContactService for invitations,
  // including already queued invitations from earlier app versions.
  static final _groupInviteId = RegExp(
    r'^(group-[A-Za-z0-9_-]{32})-invite-[0-9]+$',
  );

  Future<void> _discardMalformed(PendingSignalEntity row) async {
    final id = row.messageId;
    if (id != null && row.retainUntilReceipt)
      await _database.messages.markFailedIfUndelivered(id);
    await _database.pendingSignals.delete(row.id);
  }

  static const reliableOutboxRetention = Duration(days: 30);

  /// Gonderilmis ama makbuzu gelmemis kaydin yeniden gonderim araligi.
  ///
  /// Ilk yeniden gonderim beklemez: soketin "gonderildi" demesi sunucunun
  /// aldigi anlamina gelmez (kapanan surec, arka plan isci soketi); kayit
  /// bir sonraki baglantida hemen yeniden gider. Sonrakiler 1, 2, 4 ...
  /// dakika arayla, en cok 6 saatte bir gider. Onceden her baglantida ve
  /// her 15 dakikalik arka plan calismasinda yeniden gonderiliyordu; hic
  /// makbuz vermeyen bir aliciya (silinmis ya da eski hesap) giden mesajlar
  /// 30 gun boyunca veri ve pil harcadi. Kayit silinmez: sunucu kuyrugu
  /// kaybolsa da (yeniden baslatma) mesaj yine ulasir.
  static Duration resendDelay(int sendCount) {
    if (sendCount <= 1) return Duration.zero;
    final minutes = 1 << (sendCount - 2).clamp(0, 9);
    return Duration(minutes: minutes.clamp(1, 360));
  }

  static bool _resendDue(PendingSignalEntity pending, DateTime now) {
    final last = pending.lastSentAt;
    if (!pending.retainUntilReceipt || last == null) return true;
    final dueAt = DateTime.fromMillisecondsSinceEpoch(
      last,
    ).add(resendDelay(pending.sendCount));
    return !now.isBefore(dueAt);
  }

  Future<void> clearQueue() => _database.pendingSignals.clear();

  Future<bool?> _sendPending(
    String operation,
    SignalMessage signal, {
    PendingSignalEntity? row,
  }) async {
    if (!_signaling.currentStatus.isConnected) return false;
    if (signal.senderId != _signaling.currentUserId) return false;
    if ((row == null || row.retainUntilReceipt) &&
        signal is EncryptedSignalMessage) {
      final id = row?.id ?? signal.deliveryId;
      if (id == null || id != signal.deliveryId) {
        if (row != null) await _database.pendingSignals.delete(row.id);
        return null;
      }
      final ready = await _database.pendingSignals.prepareReliableSend(
        id,
        signal.senderId,
        _now().millisecondsSinceEpoch,
      );
      if (ready == null) return null;
      if (ready.senderId != _signaling.currentUserId) return false;
      signal = ready;
    }
    return _sendSafely(operation, signal);
  }

  Future<bool> _sendSafely(String operation, SignalMessage signal) async {
    if (_signaling.currentUserId != null &&
        _signaling.currentUserId != signal.senderId)
      return false;
    try {
      return await _signaling.send(signal);
    } catch (error, stackTrace) {
      try {
        await _onAsyncFailure?.call(operation, error, stackTrace);
      } catch (_) {
        // Diagnostics must not turn a recoverable transport failure into
        // message loss. The already-encrypted signal remains queueable.
      }
      return false;
    }
  }

  Future<void> close() {
    final active = _closeTask;
    if (active != null) return active;
    _closed = true;
    final operation = _close();
    _closeTask = operation;
    return operation;
  }

  Future<void> _close() async {
    await _connectionSubscription?.cancel();
    _connectionSubscription = null;
    await _operations.close();
    await _activeFlush;
  }
}

class StuckMessageRecovery {
  StuckMessageRecovery(this._database, {this.hasPendingAttachment});

  final Future<bool> Function(String messageId)? hasPendingAttachment;

  static const defaultTimeout = Duration(seconds: 30);
  final SecureChatDatabase _database;

  Future<int> recoverStuckMessages({
    Duration timeout = defaultTimeout,
    DateTime? now,
  }) async {
    final cutoff = (now ?? DateTime.now())
        .subtract(timeout)
        .millisecondsSinceEpoch;
    final keepSending = <String>{};
    final hasAttachment = hasPendingAttachment;
    if (hasAttachment != null) {
      final candidates = await _database.messages.getStuckSendingMessages(
        cutoff,
      );
      for (final message in candidates) {
        if (await hasAttachment(message.id)) keepSending.add(message.id);
      }
    }
    return _database.messages.markStuckMessagesAsFailed(
      cutoff,
      keepSending: keepSending,
    );
  }
}
