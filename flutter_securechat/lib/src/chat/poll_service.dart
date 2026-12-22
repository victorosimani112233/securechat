import 'dart:convert';
import 'dart:math';

import '../core/models.dart' show isPersonalNotes;
import '../core/signal_message.dart';
import '../crypto/group_sender_key_distribution.dart';
import '../domain/send_message_use_case.dart';
import '../groups/private_group_route.dart';
import '../services/crypto_service.dart';
import '../services/session_store.dart';
import '../services/signaling_service.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart';

class PollData {
  PollData({
    required this.question,
    required List<String> options,
    required this.singleChoice,
    this.endsAt,
    this.eventAt,
    this.closed = false,
    Map<int, List<String>> votes = const {},
  }) : options = List.unmodifiable(options),
       votes = {
         for (final entry in votes.entries)
           entry.key: List.unmodifiable(entry.value.toSet()),
       } {
    if (question.trim().isEmpty || question.trim().length > 500) {
      throw const FormatException('Anket sorusu 1-500 karakter olmalıdır.');
    }
    if (this.options.length < 2 || this.options.length > 4) {
      throw const FormatException('Anket 2-4 seçenek içermelidir.');
    }
    if (this.options.any(
      (option) => option.trim().isEmpty || option.length > 200,
    )) {
      throw const FormatException(
        'Anket seçenekleri 1-200 karakter olmalıdır.',
      );
    }
  }

  final String question;
  final List<String> options;
  final bool singleChoice;
  final DateTime? endsAt;
  final DateTime? eventAt;
  final bool closed;
  bool get expired =>
      closed || (endsAt != null && !DateTime.now().isBefore(endsAt!));
  PollData end() => PollData(
    question: question,
    options: options,
    singleChoice: singleChoice,
    votes: votes,
    endsAt: endsAt,
    eventAt: eventAt,
    closed: true,
  );

  static DateTime? _date(Object? value) =>
      value is int && value > 0 && value <= 8640000000000000
      ? DateTime.fromMillisecondsSinceEpoch(value)
      : null;
  final Map<int, List<String>> votes;

  factory PollData.parse(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) throw const FormatException('Geçersiz anket verisi');
    final json = decoded.cast<String, Object?>();
    final options =
        (json['options'] as List?)
            ?.whereType<String>()
            .map((value) => value.trim())
            .toList(growable: false) ??
        const <String>[];
    final votes = <int, List<String>>{};
    final rawVotes = json['votes'];
    if (rawVotes is Map) {
      for (final entry in rawVotes.entries) {
        final index = int.tryParse(entry.key.toString());
        if (index == null || index < 0 || index >= options.length) continue;
        final value = entry.value;
        if (value is List) {
          votes[index] = value
              .whereType<String>()
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList(growable: false);
        }
      }
    }
    return PollData(
      question: json['question'] as String? ?? '',
      options: options,
      singleChoice: json['singleChoice'] as bool? ?? true,
      votes: votes,
      eventAt: _date(json['eventAt']),
      endsAt: _date(json['endsAt']),
      closed: json['closed'] == true,
    );
  }

  PollData toggleVote(String userId, int optionIndex) => setVote(
    userId,
    optionIndex,
    selected: !(votes[optionIndex]?.contains(userId) ?? false),
  );

  PollData setVote(String userId, int optionIndex, {required bool selected}) {
    if (userId.isEmpty || optionIndex < 0 || optionIndex >= options.length) {
      throw const FormatException('Geçersiz anket oyu');
    }
    if (expired) return this;
    final mutable = {
      for (final entry in votes.entries) entry.key: entry.value.toSet(),
    };
    if (singleChoice && selected) {
      for (final voters in mutable.values) {
        voters.remove(userId);
      }
    }
    if (selected) {
      mutable.putIfAbsent(optionIndex, () => <String>{}).add(userId);
    } else {
      mutable[optionIndex]?.remove(userId);
    }
    return PollData(
      question: question,
      options: options,
      singleChoice: singleChoice,
      endsAt: endsAt,
      eventAt: eventAt,
      closed: closed,
      votes: {
        for (final entry in mutable.entries)
          if (entry.value.isNotEmpty) entry.key: entry.value.toList(),
      },
    );
  }

  int get totalVotes =>
      votes.values.fold(0, (sum, value) => sum + value.length);

  String encode() => jsonEncode({
    if (endsAt != null) 'endsAt': endsAt!.millisecondsSinceEpoch,
    if (eventAt != null) 'eventAt': eventAt!.millisecondsSinceEpoch,
    if (closed) 'closed': true,
    'question': question.trim(),
    'options': options.map((option) => option.trim()).toList(),
    'singleChoice': singleChoice,
    'votes': {for (final entry in votes.entries) '${entry.key}': entry.value},
  });
}

class PollService {
  PollService({
    required SecureChatDatabase database,
    required SendMessageUseCase sender,
    required SignalingService signaling,
    required SessionStore session,
    required CryptoService crypto,
    Random? random,
  }) : _database = database,
       _sender = sender,
       _signaling = signaling,
       _session = session,
       _crypto = crypto,
       _random = random ?? Random.secure();

  final SecureChatDatabase _database;
  final SendMessageUseCase _sender;
  final SignalingService _signaling;
  final SessionStore _session;
  final CryptoService _crypto;
  final Random _random;
  Future<void> _voteTail = Future.value();

  Future<SendMessageOutcome> create(String conversationId, PollData poll) =>
      _sender(
        SendMessageRequest(
          conversationId: conversationId,
          content: poll.encode(),
          contentType: StorageMessageContentType.poll,
        ),
      );

  // The reserved index is outside every legacy poll's option range.
  static const endPollIndex = -1;
  Future<bool> closePoll(String id) => _queue(id, endPollIndex);
  Future<bool> vote(String pollMessageId, int optionIndex) => optionIndex < 0
      ? Future.value(false)
      : _queue(pollMessageId, optionIndex);

  Future<bool> _queue(String pollMessageId, int optionIndex) {
    final userId = _session.userId;
    if (userId == null || userId.isEmpty) return Future.value(false);
    final epoch = _session.sessionEpoch;
    final next = _voteTail.then<bool>((_) {
      if (_session.sessionEpoch != epoch || _session.userId != userId) {
        return false;
      }
      return _sendVote(pollMessageId, optionIndex, userId, epoch);
    });
    _voteTail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<bool> _sendVote(
    String pollMessageId,
    int optionIndex,
    String userId,
    int epoch,
  ) async {
    final message = await _database.messages.getById(pollMessageId);
    if (message == null ||
        message.contentType != StorageMessageContentType.poll) {
      return false;
    }
    final poll = PollData.parse(message.content);
    final closing = optionIndex == endPollIndex;
    if (poll.expired ||
        optionIndex >= poll.options.length ||
        (closing && (message.senderId != userId || !message.isOutgoing)))
      return false;
    final conversation = await _database.conversations.getById(
      message.conversationId,
    );
    if (conversation == null ||
        isPersonalNotes(conversation.id) ||
        !conversation.canPublish(userId))
      return false;
    final selected = !(poll.votes[optionIndex]?.contains(userId) ?? false);
    final plaintext =
        'MSGID:${_newId()}:POLLVOTE:$pollMessageId:$optionIndex:${selected ? 1 : 0}';
    late final List<SignalMessage> signals;
    try {
      if (!await _signaling.ensureConnected(
        timeout: const Duration(seconds: 8),
      )) {
        return false;
      }
      if (conversation.isGroup) {
        final members = _members(
          conversation.groupMembers,
        ).where((id) => id != userId).toList(growable: false);
        if (members.isEmpty) return false;
        await distributeGroupSenderKey(
          crypto: _crypto,
          senderId: userId,
          groupId: conversation.id,
          members: members,
          timestamp: DateTime.now(),
          send: _signaling.send,
        );
        final encrypted = await _crypto.encryptGroup(
          senderId: userId,
          groupId: conversation.id,
          plaintext: plaintext,
        );
        await checkGroupRecipients(_crypto, conversation.id, userId, members);
        final route = encodePrivateGroupRoute(
          groupId: conversation.id,
          groupEnvelope: encrypted,
        );
        signals = [];
        for (final member in members) {
          signals.add(
            EncryptedSignalMessage(
              senderId: userId,
              recipientId: member,
              timestamp: DateTime.now(),
              deliveryId: _newDeliveryId(),
              envelope: await _crypto.encryptDirect(
                recipientId: member,
                plaintext: route,
              ),
              suppressPush: true,
            ),
          );
        }
      } else {
        signals = [
          EncryptedSignalMessage(
            senderId: userId,
            recipientId: conversation.peerId,
            timestamp: DateTime.now(),
            deliveryId: _newDeliveryId(),
            envelope: await _crypto.encryptDirect(
              recipientId: conversation.peerId,
              plaintext: plaintext,
            ),
            suppressPush: true,
          ),
        ];
      }
    } catch (_) {
      return false;
    }
    var pending = signals;
    for (var attempt = 0; attempt < 3 && pending.isNotEmpty; attempt++) {
      final failed = <SignalMessage>[];
      for (final signal in pending) {
        if (_session.sessionEpoch != epoch) return false;
        if (!await _signaling.send(signal)) failed.add(signal);
      }
      pending = failed;
    }
    if (pending.isNotEmpty || _session.sessionEpoch != epoch) return false;
    // Another participant can vote while our encrypted update is in flight.
    await _database.writeProtocol((tx) {
      tx.updatePollContent(
        pollMessageId,
        conversationId: conversation.id,
        update: (group, content) {
          if (!group.canPublish(userId)) return null;
          final current = PollData.parse(content);
          return (closing
                  ? current.end()
                  : current.setVote(userId, optionIndex, selected: selected))
              .encode();
        },
      );
    });
    return true;
  }

  String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch}-'
      '${List.generate(12, (_) => _random.nextInt(16).toRadixString(16)).join()}';

  String _newDeliveryId() => base64UrlEncode(
    List<int>.generate(32, (_) => _random.nextInt(256)),
  ).replaceAll('=', '');
}

List<String> _members(String? csv) => csv == null
    ? const []
    : csv
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toSet()
          .toList(growable: false);
