import 'dart:convert';

import '../core/models.dart' show isPersonalNotes;
import '../core/signal_message.dart';
import '../services/crypto_service.dart';
import '../services/session_store.dart';
import '../services/signaling_service.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart';
import 'conversation_preview.dart';
import 'message_reactions.dart';
import 'private_chat_control.dart';

export 'message_reactions.dart'
    show parseReactions, allowedMessageReactions, isValidMessageReaction;

class MessageInteractionService {
  MessageInteractionService({
    required SecureChatDatabase database,
    required SignalingService signaling,
    required SessionStore session,
    required CryptoService crypto,
  }) : _database = database,
       _signaling = signaling,
       _session = session,
       _crypto = crypto;

  final SecureChatDatabase _database;
  final SignalingService _signaling;
  final SessionStore _session;
  final CryptoService _crypto;
  final _reactionTails = <String, Future<void>>{};
  final _pinTails = <String, Future<void>>{};

  Future<void> setStarred(String messageId, bool value) =>
      _database.messages.updateStarred(messageId, value);

  Future<void> deleteLocally(String messageId) async {
    final message = await _database.messages.getById(messageId);
    if (message == null) return;
    await _database.messages.delete(messageId);
    await _refreshLastMessage(message.conversationId);
  }

  Future<bool> deleteForEveryone(String messageId) async {
    final context = await _context(messageId);
    if (context == null || !context.message.isOutgoing) return false;
    final sent = await _fanout(
      context,
      (recipient) => MessageDeleteSignal(
        senderId: context.userId,
        recipientId: recipient,
        timestamp: DateTime.now(),
        messageId: messageId,
      ),
    );
    if (!sent) return false;
    await _database.messages.updateContent(
      messageId,
      'Bu mesaj silindi',
      StorageMessageContentType.deleted,
    );
    await _refreshLastMessage(context.message.conversationId);
    return true;
  }

  Future<bool> edit(String messageId, String newContent) async {
    final clean = newContent.trim();
    final context = await _context(messageId);
    if (context == null ||
        clean.isEmpty ||
        clean.length > 10000 ||
        !context.message.isOutgoing ||
        context.message.contentType != StorageMessageContentType.text ||
        context.message.isViewOnce ||
        DateTime.now().millisecondsSinceEpoch - context.message.timestamp >
            const Duration(minutes: 15).inMilliseconds) {
      return false;
    }
    final editedAt = DateTime.now();
    final sent = await _fanout(
      context,
      (recipient) => MessageEditSignal(
        senderId: context.userId,
        recipientId: recipient,
        timestamp: editedAt,
        messageId: messageId,
        newContent: clean,
      ),
    );
    if (!sent) return false;
    await _database.messages.updateContentEdited(
      messageId,
      clean,
      editedAt.millisecondsSinceEpoch,
      jsonEncode([context.message.content]),
    );
    await _refreshLastMessage(context.message.conversationId);
    return true;
  }

  Future<bool> toggleReaction(String messageId, String emoji) {
    final previous = _reactionTails[messageId] ?? Future<void>.value();
    final result = previous.then((_) => _toggleReaction(messageId, emoji));
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _reactionTails[messageId] = tail;
    return result.whenComplete(() {
      if (identical(_reactionTails[messageId], tail))
        _reactionTails.remove(messageId);
    });
  }

  Future<bool> _toggleReaction(String messageId, String emoji) async {
    if (!isValidMessageReaction(emoji)) return false;
    final context = await _context(messageId);
    if (context == null ||
        context.message.contentType == StorageMessageContentType.deleted) {
      return false;
    }
    final reactions = parseReactions(context.message.reactions);
    final removing = reactions[emoji]?.contains(context.userId) ?? false;
    final sent = await _fanout(
      context,
      (recipient) => MessageReactionSignal(
        senderId: context.userId,
        recipientId: recipient,
        timestamp: DateTime.now(),
        messageId: messageId,
        emoji: emoji,
        remove: removing,
      ),
    );
    if (!sent) return false;
    await _database.messages.applyReaction(
      messageId,
      userId: context.userId,
      emoji: emoji,
      remove: removing,
    );
    return true;
  }

  Future<bool> setPinned(String messageId, bool value) async {
    final message = await _database.messages.getById(messageId);
    if (message == null) return false;
    final id = message.conversationId;
    final previous = _pinTails[id] ?? Future<void>.value();
    final result = previous.then((_) => _setPinned(messageId, value));
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _pinTails[id] = tail;
    return result.whenComplete(() {
      if (identical(_pinTails[id], tail)) _pinTails.remove(id);
    });
  }

  Future<bool> _setPinned(String messageId, bool value) async {
    final context = await _context(messageId);
    if (context == null) return false;
    if (context.conversation.isGroup &&
        (!_csv(context.conversation.groupAdmins).contains(context.userId) ||
            !_csv(
              context.conversation.groupMembers,
            ).contains(context.userId))) {
      return false;
    }
    final pinnedAt = value ? DateTime.now() : null;
    var wasPinned = false;
    if (value) {
      // Claim before sending: local and incoming pins share the same DB guard.
      final claim = await _database.messages.updatePinned(
        messageId,
        true,
        pinnedAt!.millisecondsSinceEpoch,
      );
      if (!claim.accepted) return false;
      wasPinned = claim.wasPinned;
    }
    var mayHaveSent = false;
    var sent = false;
    try {
      sent = await _fanout(
        context,
        (recipient) => MessagePinSignal(
          senderId: context.userId,
          recipientId: recipient,
          timestamp: DateTime.now(),
          messageId: messageId,
          isPinned: value,
          pinnedAt: pinnedAt,
          groupId: context.conversation.isGroup
              ? context.conversation.id
              : null,
        ),
        onSent: () => mayHaveSent = true,
      );
    } catch (_) {
      // A thrown send can have written to the socket. Do not free its slot.
      mayHaveSent = true;
    }
    if (!sent) {
      if (value && !wasPinned && !mayHaveSent) {
        await _database.messages.updatePinned(
          messageId,
          false,
          null,
          expectedPinnedAt: pinnedAt!.millisecondsSinceEpoch,
        );
      }
      return false;
    }
    if (!value) {
      final update = await _database.messages.updatePinned(
        messageId,
        false,
        null,
        expectedPinnedAt: context.message.pinnedAt,
      );
      return update.accepted;
    }
    return (await _database.messages.getById(messageId))?.isPinned == true;
  }

  Future<_InteractionContext?> _context(String messageId) async {
    final userId = _session.userId;
    final message = await _database.messages.getById(messageId);
    if (userId == null || userId.isEmpty || message == null) return null;
    final conversation = await _database.conversations.getById(
      message.conversationId,
    );
    if (conversation == null) return null;
    return _InteractionContext(userId, message, conversation);
  }

  Future<bool> _fanout(
    _InteractionContext context,
    SignalMessage Function(String recipient) build, {
    void Function()? onSent,
  }) async {
    if (isPersonalNotes(context.conversation.id)) {
      onSent?.call();
      return true;
    }
    final recipients = context.conversation.isGroup
        ? _csv(
            context.conversation.groupMembers,
          ).where((id) => id != context.userId).toList(growable: false)
        : [context.conversation.peerId];
    if (recipients.isEmpty) return false;
    await _signaling.ensureConnected(timeout: const Duration(seconds: 8));
    var allSent = true;
    for (final recipient in recipients) {
      var sent = false;
      for (var attempt = 0; attempt < 3 && !sent; attempt++) {
        sent = await sendPrivateChatControl(
          crypto: _crypto,
          signaling: _signaling,
          control: build(recipient),
        );
        if (sent) onSent?.call();
      }
      allSent = allSent && sent;
    }
    return allSent;
  }

  Future<void> _refreshLastMessage(String conversationId) async {
    final latest = await _database.messages.getMessagesPaginated(
      conversationId,
      1,
      0,
    );
    if (latest.isEmpty) {
      await _database.conversations.clearLastMessage(conversationId);
      return;
    }
    final message = latest.single;
    await _database.conversations.updateLastMessageById(
      conversationId,
      message.contentType == StorageMessageContentType.deleted
          ? 'Bu mesaj silindi'
          : conversationPreview(
              content: message.content,
              isViewOnce: message.isViewOnce,
              contentType: message.contentType,
            ),
      message.timestamp,
      type: message.contentType,
      outgoing: message.isOutgoing,
      status: message.status,
    );
  }
}

class _InteractionContext {
  const _InteractionContext(this.userId, this.message, this.conversation);
  final String userId;
  final MessageEntity message;
  final ConversationEntity conversation;
}

Set<String> _csv(String? raw) => raw == null
    ? <String>{}
    : raw
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toSet();
