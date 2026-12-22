import 'dart:math';
import 'dart:convert';

import 'package:crypto/crypto.dart' as hashes;

import '../core/delivery_clock.dart';
import '../config/app_config.dart';
import '../domain/send_message_use_case.dart';
import '../services/session_store.dart';
import '../services/signaling_service.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart';
import 'background_scheduler.dart';

enum ScheduledRepeat { once, daily, custom }

class ScheduledMessageDraft {
  const ScheduledMessageDraft({
    required this.content,
    required this.recipients,
    required this.recipientNames,
    required this.hour,
    required this.minute,
    this.repeat = ScheduledRepeat.once,
    this.days = const {},
  });

  final String content;
  final List<String> recipients;
  final List<String> recipientNames;
  final int hour;
  final int minute;
  final ScheduledRepeat repeat;
  final Set<int> days;
}

class ScheduledMessageService {
  ScheduledMessageService({
    required ScheduledMessageDao dao,
    required SendMessageUseCase sender,
    required SignalingService signaling,
    required SessionStore session,
    required BackgroundScheduler scheduler,
    DateTime Function()? now,
    Random? random,
  }) : _dao = dao,
       _sender = sender,
       _signaling = signaling,
       _session = session,
       _scheduler = scheduler,
       _now = now ?? DeliveryClock.now,
       _random = random ?? Random.secure();

  final ScheduledMessageDao _dao;
  final SendMessageUseCase _sender;
  final SignalingService _signaling;
  final SessionStore _session;
  final BackgroundScheduler _scheduler;
  final DateTime Function() _now;
  final Random _random;
  static final _claimRandom = Random.secure();
  final _processing = <String>{};

  Stream<List<ScheduledMessageEntity>> watchAll() => _dao.getAll();
  Stream<List<ScheduledMessageHistoryEntity>> watchHistory() =>
      _dao.watchHistory();

  Future<ScheduledMessageEntity> save(
    ScheduledMessageDraft draft, {
    String? id,
  }) async {
    final content = draft.content.trim();
    final recipientNames = <String, String>{};
    for (var index = 0; index < draft.recipients.length; index++) {
      final recipient = draft.recipients[index].trim();
      if (recipient.isEmpty) continue;
      final name = index < draft.recipientNames.length
          ? draft.recipientNames[index].trim()
          : '';
      recipientNames.putIfAbsent(
        recipient,
        () => name.isEmpty ? recipient : name,
      );
    }
    final recipients = recipientNames.keys.toList(growable: false);
    if (content.isEmpty) throw ArgumentError.value(content, 'content');
    if (recipients.isEmpty) {
      throw ArgumentError.value(recipients, 'recipients');
    }
    if (draft.hour < 0 ||
        draft.hour > 23 ||
        draft.minute < 0 ||
        draft.minute > 59) {
      throw ArgumentError('Scheduled time is outside the valid clock range');
    }
    final normalizedDays = draft.days
        .where((day) => day >= 1 && day <= 7)
        .toSet();
    if (draft.repeat == ScheduledRepeat.custom && normalizedDays.isEmpty) {
      throw ArgumentError('Custom repetition requires at least one weekday');
    }
    final existing = id == null ? null : await _dao.getById(id);
    final entity = ScheduledMessageEntity(
      id: id ?? _newId(),
      messageContent: content,
      repeatType: draft.repeat.name.toUpperCase(),
      repeatDays: draft.repeat == ScheduledRepeat.custom
          ? (normalizedDays.toList()..sort()).join(',')
          : null,
      hour: draft.hour,
      minute: draft.minute,
      recipientIds: recipients.join(','),
      recipientNames: recipientNames.values.join(','),
      recipientDisplayNames: recipientNames.values.toList(growable: false),
      isEnabled: existing?.isEnabled ?? true,
      nextTriggerTime: calculateNextTrigger(
        hour: draft.hour,
        minute: draft.minute,
        repeat: draft.repeat,
        days: normalizedDays,
        now: _now(),
      ).millisecondsSinceEpoch,
      createdAt: existing?.createdAt,
    );
    await _dao.insert(entity);
    if (entity.isEnabled && _session.scheduledMessagesEnabled) {
      await _scheduler.scheduleMessage(entity);
    }
    return entity;
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final current = await _dao.getById(id);
    if (current == null) return;
    final next = enabled
        ? calculateNextTrigger(
            hour: current.hour,
            minute: current.minute,
            repeat: parseRepeat(current.repeatType),
            days: parseDays(current.repeatDays),
            now: _now(),
          ).millisecondsSinceEpoch
        : current.nextTriggerTime;
    final updated = current.copyWith(isEnabled: enabled, nextTriggerTime: next);
    await _dao.update(updated);
    if (enabled && _session.scheduledMessagesEnabled) {
      await _scheduler.scheduleMessage(updated);
    } else {
      await _scheduler.cancelScheduledMessage(id);
    }
  }

  Future<void> delete(String id) async {
    await _scheduler.cancelScheduledMessage(id);
    await _dao.deleteById(id);
  }

  Future<int> processDue() async {
    if (!_session.scheduledMessagesEnabled) return 0;
    final due = await _dao.getDueMessages(_now().millisecondsSinceEpoch);
    var processed = 0;
    for (final plan in due) {
      if (await processPlan(plan.id, onlyWhenDue: true)) processed++;
    }
    return processed;
  }

  Future<void> setGloballyEnabled(bool enabled) async {
    final plans = await _dao.getAllImmediate();
    for (final plan in plans) {
      if (!plan.isEnabled) continue;
      if (enabled) {
        // A plan that came due while paused should resume at its next slot.
        final now = _now();
        final resumed = plan.nextTriggerTime <= now.millisecondsSinceEpoch
            ? plan.copyWith(
                nextTriggerTime: calculateNextTrigger(
                  hour: plan.hour,
                  minute: plan.minute,
                  repeat: parseRepeat(plan.repeatType),
                  days: parseDays(plan.repeatDays),
                  now: now,
                ).millisecondsSinceEpoch,
              )
            : plan;
        if (!identical(resumed, plan)) await _dao.update(resumed);
        await _scheduler.scheduleMessage(resumed);
      } else {
        await _scheduler.cancelScheduledMessage(plan.id);
      }
    }
  }

  Future<bool> processPlan(String id, {bool onlyWhenDue = false}) async {
    if (!_session.scheduledMessagesEnabled || !_processing.add(id))
      return false;
    try {
      return await _processPlan(id, onlyWhenDue: onlyWhenDue);
    } finally {
      _processing.remove(id);
    }
  }

  Future<bool> _processPlan(String id, {required bool onlyWhenDue}) async {
    final plan = await _dao.getById(id);
    if (plan == null ||
        !plan.isEnabled ||
        (onlyWhenDue && plan.nextTriggerTime > _now().millisecondsSinceEpoch)) {
      return false;
    }
    final recipients = _csv(plan.recipientIds);
    if (!await _ensureConnected() || !_session.scheduledMessagesEnabled) {
      return false;
    }
    final owner = base64UrlEncode(
      List<int>.generate(16, (_) => _claimRandom.nextInt(256)),
    );
    final executedAt = _now().millisecondsSinceEpoch;
    // Connecting can correct a device clock that made this job appear due.
    if (onlyWhenDue && plan.nextTriggerTime > executedAt) return false;
    if (!await _dao.claimRun(plan, owner, executedAt)) return false;
    final results = <ScheduledMessageRecipientResult>[];
    final names = plan.recipientNameList;
    var retainContent = true;
    for (var index = 0; index < recipients.length; index++) {
      if (index > 0 &&
          !await _dao.claimRun(
            plan,
            owner,
            _now().millisecondsSinceEpoch,
            renew: true,
          ))
        return false;
      final recipient = recipients[index];
      final conversation = await _dao.getRecipient(recipient);
      if (conversation == null || conversation.disappearingDuration > 0) {
        retainContent = false;
      }
      // Legacy plans used ambiguous CSV names. Prefer the current conversation
      // name for those plans; new plans retain their exact structured names.
      final name =
          plan.recipientDisplayNames == null &&
              conversation != null &&
              conversation.peerName.trim().isNotEmpty
          ? conversation.peerName
          : index < names.length && names[index].trim().isNotEmpty
          ? names[index]
          : conversation?.peerName ?? recipient;
      ScheduledRecipientOutcome outcome;
      try {
        final sent = await _sender(
          SendMessageRequest(
            conversationId: recipient,
            content: plan.messageContent,
            scheduledMessageId: hashes.sha256
                .convert(
                  utf8.encode(
                    jsonEncode([
                      'elcim/schedule/v1',
                      _session.userId,
                      plan.id,
                      plan.nextTriggerTime,
                      recipient,
                    ]),
                  ),
                )
                .toString(),
          ),
        );
        outcome = switch (sent) {
          SendMessageOutcome.sent => ScheduledRecipientOutcome.sent,
          SendMessageOutcome.encryptionFailed =>
            ScheduledRecipientOutcome.encryptionFailed,
          SendMessageOutcome.deliveryFailed =>
            ScheduledRecipientOutcome.deliveryFailed,
        };
      } catch (_) {
        // Keep fan-out independent without storing exception text or plaintext
        // diagnostics. An exception is never evidence of a successful send.
        outcome = ScheduledRecipientOutcome.failed;
      }
      results.add(
        ScheduledMessageRecipientResult(
          recipientId: recipient,
          recipientName: name,
          outcome: outcome,
          wasLocked: conversation?.isLocked ?? false,
        ),
      );
    }

    final repeat = parseRepeat(plan.repeatType);
    final updated = repeat == ScheduledRepeat.once || recipients.isEmpty
        ? null
        : plan.copyWith(
            nextTriggerTime: calculateNextTrigger(
              hour: plan.hour,
              minute: plan.minute,
              repeat: repeat,
              days: parseDays(plan.repeatDays),
              now: _now(),
            ).millisecondsSinceEpoch,
          );
    final completed = await _dao.completeRun(
      ScheduledMessageHistoryEntity(
        id: _newId(),
        planId: plan.id,
        // History must not keep a second, non-expiring copy of timed messages.
        messageContent: retainContent ? plan.messageContent : '',
        contentRetained: retainContent,
        repeatType: plan.repeatType,
        repeatDays: plan.repeatDays,
        scheduledAt: plan.nextTriggerTime,
        executedAt: executedAt,
        completedAt: _now().millisecondsSinceEpoch,
        recipients: results,
      ),
      nextPlan: updated,
      owner: owner,
    );
    if (!completed) return false;
    if (updated == null) {
      await _scheduler.cancelScheduledMessage(id);
    } else if (_session.scheduledMessagesEnabled) {
      await _scheduler.scheduleMessage(updated);
    }
    return true;
  }

  Future<bool> _ensureConnected() async {
    if (_signaling.currentStatus.isConnected) return true;
    final userId = _session.userId;
    final token = _session.accessToken;
    if (userId == null || userId.isEmpty || token == null || token.isEmpty) {
      return false;
    }
    try {
      await _signaling.connect(
        userId: userId,
        url: AppConfig.current.signalingUrl,
        accessToken: token,
        tokenProvider: () async => _session.accessToken,
      );
      return _signaling.ensureConnected(timeout: const Duration(seconds: 8));
    } catch (_) {
      return false;
    }
  }

  String _newId() {
    final suffix = List.generate(
      16,
      (_) => _random.nextInt(16).toRadixString(16),
    ).join();
    return '${_now().microsecondsSinceEpoch}-$suffix';
  }

  static ScheduledRepeat parseRepeat(String value) =>
      switch (value.toUpperCase()) {
        'DAILY' => ScheduledRepeat.daily,
        'CUSTOM' => ScheduledRepeat.custom,
        _ => ScheduledRepeat.once,
      };

  static Set<int> parseDays(String? value) => value == null
      ? <int>{}
      : value
            .split(',')
            .map(int.tryParse)
            .whereType<int>()
            .where((day) => day >= 1 && day <= 7)
            .toSet();

  static DateTime calculateNextTrigger({
    required int hour,
    required int minute,
    required ScheduledRepeat repeat,
    required Set<int> days,
    required DateTime now,
  }) {
    var target = DateTime(now.year, now.month, now.day, hour, minute);
    if (repeat == ScheduledRepeat.once || repeat == ScheduledRepeat.daily) {
      if (!target.isAfter(now)) target = target.add(const Duration(days: 1));
      return target;
    }
    final validDays = days.where((day) => day >= 1 && day <= 7).toSet();
    if (validDays.isEmpty) {
      if (!target.isAfter(now)) target = target.add(const Duration(days: 1));
      return target;
    }
    for (var offset = 0; offset <= 7; offset++) {
      final candidate = target.add(Duration(days: offset));
      if (validDays.contains(candidate.weekday) && candidate.isAfter(now)) {
        return candidate;
      }
    }
    return target.add(const Duration(days: 7));
  }
}

List<String> _csv(String value) => value
    .split(',')
    .map((part) => part.trim())
    .where((part) => part.isNotEmpty)
    .toList(growable: false);
