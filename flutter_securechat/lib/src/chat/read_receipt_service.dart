import 'dart:async';

import '../core/signal_message.dart';
import '../services/crypto_service.dart';
import '../services/session_store.dart';
import '../services/signaling_service.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart';
import 'private_chat_control.dart';
import '../media/peer_capabilities.dart';

class ReadReceiptService {
  ReadReceiptService({
    required SecureChatDatabase database,
    required SessionStore session,
    required SignalingService signaling,
    required CryptoService crypto,
    this.deliveredVisibilityDelay = const Duration(milliseconds: 800),
  }) : _database = database,
       _session = session,
       _signaling = signaling,
       _crypto = crypto;

  final SecureChatDatabase _database;
  final SessionStore _session;
  final SignalingService _signaling;
  final CryptoService _crypto;
  final Duration deliveredVisibilityDelay;
  final Set<String> _reservedMessageIds = {};
  final Set<String> _markedConversationIds = {};
  final Map<String, Future<int>> _operations = {};
  final Map<String, List<MessageEntity>> _pendingReads = {};

  Future<int> markConversationRead(String conversationId) async {
    // Capture the rows at the time of the user's read action. A later delivery
    // must not become read merely because an earlier receipt is still sending.
    _pendingReads[conversationId] = await _database.messages
        .getMessagesImmediate(conversationId);
    final existing = _operations[conversationId];
    if (existing != null) return existing;
    final completer = Completer<int>();
    _operations[conversationId] = completer.future;
    unawaited(() async {
      try {
        var sent = 0;
        do {
          final messages = _pendingReads.remove(conversationId)!;
          sent += await _markConversationRead(conversationId, messages);
        } while (_pendingReads.containsKey(conversationId));
        completer.complete(sent);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        _pendingReads.remove(conversationId);
        _operations.remove(conversationId);
      }
    }());
    return completer.future;
  }

  Future<int> _markConversationRead(
    String conversationId,
    List<MessageEntity> messages,
  ) async {
    final userId = _session.userId;
    if (userId == null || userId.isEmpty) return 0;
    final unread = messages
        .where(
          (message) =>
              !message.isOutgoing &&
              message.status != StorageMessageStatus.read &&
              !_reservedMessageIds.contains(message.id),
        )
        .toList(growable: false);
    _reservedMessageIds.addAll(unread.map((message) => message.id));
    if (_markedConversationIds.add(conversationId) || unread.isNotEmpty) {
      await _database.conversations.markAsRead(
        conversationId,
        seenIds: messages.map((row) => row.id).toSet(),
      );
    }
    if (unread.isEmpty) return 0;
    final shareReceipts = _session.shareReadReceipts;

    if (deliveredVisibilityDelay > Duration.zero) {
      await Future<void>.delayed(deliveredVisibilityDelay);
    }
    var sentCount = 0;
    for (final message in unread) {
      await _database.messages.updateStatus(
        message.id,
        StorageMessageStatus.read,
      );
      if (!shareReceipts || !_session.shareReadReceipts) continue;
      // Yerel sistem satirlarinin (guvenlik numarasi degisti, sure ayari...)
      // gondericisi "SYSTEM"; okundu bilgisi ona oturum kurmaya calisip
      // sunucuda hataya yol aciyordu (QA 2026-10-13 T7).
      if (message.contentType == StorageMessageContentType.system ||
          message.senderId == 'SYSTEM') {
        continue;
      }
      if (await sendPrivateChatControl(
        crypto: _crypto,
        signaling: _signaling,
        control: DeliveryReceiptSignal(
          senderId: userId,
          recipientId: message.senderId,
          timestamp: DateTime.now(),
          messageId: message.id,
          status: 'READ',
          capabilities: localPeerCapabilities,
        ),
      )) {
        sentCount++;
      }
    }
    return sentCount;
  }
}
