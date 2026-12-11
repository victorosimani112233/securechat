part of 'incoming_message_handler.dart';

extension _IncomingChatMessage on IncomingMessageHandler {
  Future<_EncryptedProcessingResult> _storeChatMessage(
    EncryptedSignalMessage signal,
    ParsedMessageEnvelope parsed, {
    required String conversationId,
    required bool isGroup,
    required IncomingDelivery? delivery,
  }) async {
    final conversation = await _incomingConversation(
      conversationId,
      senderId: signal.senderId,
      isGroup: isGroup,
    );
    final message = MessageEntity(
      id:
          parsed.messageId ??
          '${signal.timestamp.microsecondsSinceEpoch}-${signal.senderId.hashCode.abs()}',
      conversationId: conversationId,
      senderId: signal.senderId,
      content: parsed.content,
      contentType: parsed.contentType,
      timestamp: _boundedTimestamp(signal.timestamp),
      status: StorageMessageStatus.delivered,
      replyToId: parsed.replyToId,
      isOutgoing: false,
      expiresAt: parsed.absoluteExpiresAt,
      isViewOnce: parsed.isViewOnce,
    );
    final preview = conversationPreview(
      content: parsed.content,
      contentType: parsed.contentType,
      isViewOnce: parsed.isViewOnce,
    );
    final stored = await _database.messages.receive(
      message,
      conversation: conversation,
      preview: preview,
      onDurable: delivery == null
          ? null
          : (tx) => _completeDelivery(
              tx,
              delivery,
              signal.senderId,
              parsed.messageId,
            ),
    );

    switch (stored) {
      case IncomingMessageWrite.conflict:
        return const _EncryptedProcessingResult.rejected();
      case IncomingMessageWrite.duplicate when delivery == null:
        return const _EncryptedProcessingResult.handled();
      case IncomingMessageWrite.inserted:
        await _publishStoredMessage(
          message,
          parsed,
          isGroup: isGroup,
          preview: preview,
          timestamp: signal.timestamp,
        );
      case IncomingMessageWrite.duplicate:
      case IncomingMessageWrite.expired:
        break;
    }
    return _EncryptedProcessingResult.handled(parsed.messageId);
  }

  Future<ConversationEntity> _incomingConversation(
    String conversationId, {
    required String senderId,
    required bool isGroup,
  }) async {
    final identity = isGroup
        ? null
        : await _identityResolver?.resolve(senderId);
    final existing = await _database.conversations.getById(conversationId);
    if (existing != null) return existing;

    var name = identity?.displayName ?? '';
    if (isGroup) {
      name = conversationId;
    } else if (isOpaquePeerName(name, peerId: senderId)) {
      name =
          await ProfileNameSharingService.storedLabel(_database, senderId) ??
          '';
    }
    return ConversationEntity(
      id: conversationId,
      peerId: conversationId,
      peerName: name,
      peerPhone: identity?.phoneNumber ?? '',
      isGroup: isGroup,
      groupMembers: isGroup ? senderId : null,
    );
  }

  Future<void> _publishStoredMessage(
    MessageEntity message,
    ParsedMessageEnvelope parsed, {
    required bool isGroup,
    required String preview,
    required DateTime timestamp,
  }) async {
    final conversation = await _database.conversations.getById(
      message.conversationId,
    );
    final isMention = parsed.mentionedUserIds.contains(_session.userId);
    final title = isGroup
        ? '${await _groupMemberName(message.senderId)} (${conversation?.peerName ?? message.conversationId})'
        : peerDisplayName(
            conversation?.peerName ?? '',
            peerId: message.senderId,
            phone: conversation?.peerPhone ?? '',
            unknown: (await _strings.load()).unknown_contact,
          );
    _messageController.add(
      IncomingMessageEvent(
        messageId: message.id,
        conversationId: message.conversationId,
        title: title,
        preview: preview,
        timestamp: timestamp,
        isMuted: conversation?.isMuted == true,
        isMention: isMention,
        customSound: conversation?.customNotificationUri,
        expiresAt: message.expiresAt,
      ),
    );
  }
}
