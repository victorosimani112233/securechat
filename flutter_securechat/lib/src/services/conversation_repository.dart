import 'dart:async';

import '../core/models.dart';
import '../domain/send_message_use_case.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart' as storage;
import 'session_store.dart';

abstract interface class ConversationRepository {
  Stream<List<Conversation>> watchConversations();

  /// Sohbetin mesajlari, eskiden yeniye. [limit] verilirse yalniz en yeni
  /// [limit] mesaj gelir; sohbet ekrani gecmisi sayfa sayfa acar.
  Stream<List<LocalMessage>> watchMessages(String conversationId, {int? limit});

  /// Tek mesaj; yuklu sayfanin disindaki bir yanit alintisi icin.
  Future<LocalMessage?> getMessage(String messageId);

  /// Sohbette sabitlenmis (gecerli) mesaj; yoksa null. Sayfanin disinda
  /// kalsa bile bant gosterilebilsin diye ayri izlenir.
  Stream<LocalMessage?> watchPinnedMessage(String conversationId);
  Future<List<LocalMessage>> searchAllMessages(String query, {int limit = 100});
  Future<void> sendText(
    String conversationId,
    String text, {
    String? replyToId,
    bool isViewOnce = false,
    List<String> mentionedUserIds = const [],
  });
  Future<void> markConversationRead(String conversationId);
  Future<void> setArchived(String conversationId, bool archived);
  Future<void> setPinned(String conversationId, bool pinned);
  Future<void> setFavorite(String conversationId, bool favorite);
  Future<void> setManuallyUnread(String conversationId, bool unread);
  Future<void> deleteConversation(String conversationId);

  /// Sohbetin kayitli taslagi; yoksa null.
  Future<String?> loadDraft(String conversationId);

  /// Bos ya da yalniz bosluk olan metin taslagi siler.
  Future<void> saveDraft(String conversationId, String? text);
}

/// Sohbet bandinda gosterilecek sabitlenmis mesaj: silinmemis, suresi
/// dolmamis olanlarin en yenisi.
LocalMessage? latestPinnedMessage(Iterable<LocalMessage> messages) => messages
    .where((message) => message.isPinned && message.canBePinned)
    .lastOrNull;

// A pin outside the visible history has no page expiry timer. Stop showing it
// at its own deadline, even when there are no database writes in the chat.
Stream<LocalMessage?> _expirePin(Stream<LocalMessage?> source) =>
    Stream.multi((listener) {
      Timer? deadline;
      final subscription = source.listen(
        (pin) {
          deadline?.cancel();
          final expiry = pin?.expiresAt;
          if (expiry != null) {
            final remaining = expiry.difference(DateTime.now());
            if (remaining <= Duration.zero) return listener.addSync(null);
            deadline = Timer(remaining, () => listener.add(null));
          }
          listener.addSync(pin);
        },
        onError: listener.addErrorSync,
        onDone: () {
          deadline?.cancel();
          listener.closeSync();
        },
      );
      listener.onCancel = () {
        deadline?.cancel();
        return subscription.cancel();
      };
    });

/// Taslak olarak saklanacak metin; bossa null.
String? normalizeDraft(String? text) {
  if (text == null || text.trim().isEmpty) return null;
  return text.length > maxDraftLength
      ? text.substring(0, maxDraftLength)
      : text;
}

/// Mesaj kutusunun kabul ettigi uzunlukla ayni.
const maxDraftLength = 10000;

class InMemoryConversationRepository implements ConversationRepository {
  InMemoryConversationRepository({
    required List<Conversation> conversations,
    required Map<String, List<LocalMessage>> messages,
    SessionStore? session,
  }) : _conversations = conversations,
       _session = session,
       _messages = messages {
    _conversationController.add(List.unmodifiable(_conversations));
  }

  final List<Conversation> _conversations;
  final SessionStore? _session;
  final Map<String, List<LocalMessage>> _messages;
  final _conversationController =
      StreamController<List<Conversation>>.broadcast();
  final _messageControllers = <String, StreamController<List<LocalMessage>>>{};

  Future<void> persist() async {}

  @override
  Stream<List<Conversation>> watchConversations() async* {
    yield List.unmodifiable(_conversations);
    yield* _conversationController.stream;
  }

  @override
  Stream<List<LocalMessage>> watchMessages(
    String conversationId, {
    int? limit,
  }) async* {
    final controller = _messageControllers.putIfAbsent(
      conversationId,
      () => StreamController<List<LocalMessage>>.broadcast(),
    );
    List<LocalMessage> page(List<LocalMessage> all) => List.unmodifiable(
      limit == null || all.length <= limit
          ? all
          : all.sublist(all.length - limit),
    );
    yield page(_messages[conversationId] ?? const []);
    yield* controller.stream.map(page);
  }

  @override
  Future<LocalMessage?> getMessage(String messageId) async => _messages.values
      .expand((messages) => messages)
      .where((message) => message.id == messageId)
      .firstOrNull;

  @override
  Stream<LocalMessage?> watchPinnedMessage(String conversationId) =>
      _expirePin(watchMessages(conversationId).map(latestPinnedMessage));

  @override
  Future<List<LocalMessage>> searchAllMessages(
    String query, {
    int limit = 100,
  }) async {
    final clean = query.trim().toLowerCase();
    if (clean.length < 2 || limit <= 0) return const [];
    final matches =
        _messages.values
            .expand((messages) => messages)
            .where(
              (message) => message.searchText.toLowerCase().contains(clean),
            )
            .toList(growable: false)
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return matches.take(limit).toList(growable: false);
  }

  @override
  Future<void> sendText(
    String conversationId,
    String text, {
    String? replyToId,
    bool isViewOnce = false,
    List<String> mentionedUserIds = const [],
  }) async {
    final message = LocalMessage(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      conversationId: conversationId,
      senderId: 'me',
      peerId: conversationId,
      content: text,
      contentType: MessageContentType.text,
      timestamp: DateTime.now(),
      status: MessageStatus.sending,
      isOutgoing: true,
      replyToId: replyToId,
      isViewOnce: isViewOnce,
    );
    final list = _messages.putIfAbsent(conversationId, () => []);
    list.add(message);
    _touchConversation(conversationId, text, message.timestamp);
    _notifyMessages(conversationId);
    _notifyConversations();
    await persist();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final index = list.indexWhere((m) => m.id == message.id);
    if (index >= 0) {
      list[index] = message.copyWith(status: MessageStatus.sent);
      _notifyMessages(conversationId);
      await persist();
    }
  }

  @override
  Future<void> markConversationRead(String conversationId) async {
    final i = _conversations.indexWhere((c) => c.id == conversationId);
    if (i < 0) return;
    final c = _conversations[i];
    _conversations[i] = c.copyWith(unreadCount: 0, manuallyUnread: false);
    _notifyConversations();
    await persist();
  }

  @override
  Future<void> setArchived(String conversationId, bool archived) =>
      _updateConversation(
        conversationId,
        (conversation) => conversation.copyWith(isArchived: archived),
      );

  @override
  Future<void> setPinned(String conversationId, bool pinned) =>
      _updateConversation(
        conversationId,
        (conversation) => conversation.copyWith(isPinned: pinned),
      );

  @override
  Future<void> setFavorite(String conversationId, bool favorite) =>
      _updateConversation(
        conversationId,
        (conversation) => conversation.copyWith(isFavorite: favorite),
      );

  @override
  Future<void> setManuallyUnread(String conversationId, bool unread) =>
      _updateConversation(
        conversationId,
        (conversation) => conversation.copyWith(manuallyUnread: unread),
      );

  @override
  Future<String?> loadDraft(String conversationId) async => _conversations
      .where((conversation) => conversation.id == conversationId)
      .firstOrNull
      ?.draft;

  @override
  Future<void> saveDraft(String conversationId, String? text) async {
    final draft = normalizeDraft(text);
    if (await loadDraft(conversationId) == draft) return;
    await _updateConversation(
      conversationId,
      (conversation) => conversation.copyWith(draft: draft),
    );
  }

  @override
  Future<void> deleteConversation(String conversationId) async {
    final groupIndex = _conversations.indexWhere(
      (c) =>
          c.id == conversationId &&
          c.isGroup &&
          !c.hasLeftGroup(_session?.userId),
    );
    if (groupIndex >= 0) {
      _conversations[groupIndex] = _conversations[groupIndex].copyWith(
        clearLastMessage: true,
        unreadCount: 0,
        manuallyUnread: false,
      );
    }
    _conversations.removeWhere(
      (conversation) =>
          conversation.id == conversationId &&
          (!conversation.isGroup ||
              conversation.hasLeftGroup(_session?.userId)),
    );
    _messages.remove(conversationId);
    _notifyConversations();
    _notifyMessages(conversationId);
    await persist();
  }

  Future<void> _updateConversation(
    String conversationId,
    Conversation Function(Conversation conversation) update,
  ) async {
    final index = _conversations.indexWhere(
      (conversation) => conversation.id == conversationId,
    );
    if (index < 0) return;
    _conversations[index] = update(_conversations[index]);
    _notifyConversations();
    await persist();
  }

  void _touchConversation(
    String conversationId,
    String lastMessage,
    DateTime timestamp,
  ) {
    final i = _conversations.indexWhere((c) => c.id == conversationId);
    if (i < 0) {
      _conversations.add(
        Conversation(
          id: conversationId,
          peerId: conversationId,
          peerName: conversationId,
          peerPhone: '',
          lastMessage: lastMessage,
          lastMessageTimestamp: timestamp,
        ),
      );
      return;
    }
    _conversations[i] = _conversations[i].copyWith(
      lastMessage: lastMessage,
      lastMessageTimestamp: timestamp,
    );
    _conversations.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      final at = a.lastMessageTimestamp?.millisecondsSinceEpoch ?? 0;
      final bt = b.lastMessageTimestamp?.millisecondsSinceEpoch ?? 0;
      return bt.compareTo(at);
    });
  }

  void _notifyConversations() {
    _conversationController.add(List.unmodifiable(_conversations));
  }

  void _notifyMessages(String conversationId) {
    _messageControllers[conversationId]?.add(
      List.unmodifiable(_messages[conversationId] ?? const []),
    );
  }

  Map<String, Object?> toJson() => {
    'schema': 1,
    'conversations': _conversations.map((c) => c.toJson()).toList(),
    'messages': _messages.map(
      (key, value) => MapEntry(key, value.map((m) => m.toJson()).toList()),
    ),
  };
}

class StorageConversationRepository implements ConversationRepository {
  StorageConversationRepository(
    this._db, {
    required SendMessageUseCase sender,
    SessionStore? session,
  }) : _sender = sender,
       _session = session;

  final SecureChatDatabase _db;

  List<LocalMessage> filterMessages({
    required Set<String> conversations,
    required String query,
    required bool Function(LocalMessage) matches,
  }) {
    final results = <LocalMessage>[];
    _db.messages.searchWithin(conversations, query, (entity) {
      final local = _messageFromEntity(entity, isGroup: false);
      if (matches(local)) results.add(local);
      return results.length >= 100;
    });
    return results;
  }

  Future<Conversation> personalNotes(String label) async {
    final owner = _session!.userId!;
    final id = personalNotesId(owner);
    var entity = await _db.conversations.getById(id);
    if (entity == null) {
      entity = storage.ConversationEntity(
        id: id,
        peerId: id,
        peerName: label,
        peerPhone: '',
      );
      await _db.conversations.insert(entity);
    }
    return _conversationFromEntity(entity);
  }

  final SendMessageUseCase _sender;
  final SessionStore? _session;

  @override
  Stream<List<Conversation>> watchConversations() {
    return _db.conversations.getAll().map(
      (items) => items.map(_conversationFromEntity).toList(growable: false),
    );
  }

  @override
  Future<LocalMessage?> getMessage(String messageId) async {
    final entity = await _db.messages.getById(messageId);
    if (entity == null) return null;
    final conversation = await _db.conversations.getById(entity.conversationId);
    return _messageFromEntity(entity, isGroup: conversation?.isGroup ?? false);
  }

  @override
  Stream<LocalMessage?> watchPinnedMessage(String conversationId) => _expirePin(
    _db.messages.observeLatestPinned(conversationId).asyncMap((entity) async {
      if (entity == null) return null;
      final conversation = await _db.conversations.getById(conversationId);
      return _messageFromEntity(
        entity,
        isGroup: conversation?.isGroup ?? false,
      );
    }),
  );

  @override
  Stream<List<LocalMessage>> watchMessages(
    String conversationId, {
    int? limit,
  }) {
    final source = limit == null
        ? _db.messages.getMessages(conversationId)
        : _db.messages.getLatestPage(conversationId, limit);
    return source.asyncMap((items) async {
      final conversation = await _db.conversations.getById(conversationId);
      return items
          .map(
            (item) => _messageFromEntity(
              item,
              isGroup: conversation?.isGroup ?? false,
            ),
          )
          .toList(growable: false);
    });
  }

  @override
  Future<List<LocalMessage>> searchAllMessages(
    String query, {
    int limit = 100,
  }) async {
    final items = await _db.messages.searchAllMessages(query, limit: limit);
    final groups = <String>{};
    for (final id in items.map((item) => item.conversationId).toSet()) {
      if ((await _db.conversations.getById(id))?.isGroup == true)
        groups.add(id);
    }
    return items
        .map(
          (item) => _messageFromEntity(
            item,
            isGroup: groups.contains(item.conversationId),
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<void> sendText(
    String conversationId,
    String text, {
    String? replyToId,
    bool isViewOnce = false,
    List<String> mentionedUserIds = const [],
  }) async {
    await _sender(
      SendMessageRequest(
        conversationId: conversationId,
        content: text,
        replyToId: replyToId,
        isViewOnce: isViewOnce,
        mentionedUserIds: mentionedUserIds,
      ),
    );
  }

  @override
  Future<void> markConversationRead(String conversationId) {
    return _db.conversations.markAsRead(conversationId);
  }

  @override
  Future<void> setArchived(String conversationId, bool archived) =>
      _db.conversations.updateArchived(conversationId, archived);

  @override
  Future<void> setPinned(String conversationId, bool pinned) =>
      _db.conversations.updatePinned(conversationId, pinned);

  @override
  Future<void> setFavorite(String conversationId, bool favorite) =>
      _db.conversations.updateFavorite(conversationId, favorite);

  @override
  Future<String?> loadDraft(String conversationId) async =>
      (await _db.conversations.getById(conversationId))?.draft;

  @override
  Future<void> saveDraft(String conversationId, String? text) =>
      _db.conversations.updateDraft(conversationId, normalizeDraft(text));

  @override
  Future<void> setManuallyUnread(String conversationId, bool unread) =>
      _db.conversations.updateManuallyUnread(conversationId, unread);

  @override
  Future<void> deleteConversation(String conversationId) => _db.conversations
      .deleteLocalHistory(conversationId, localUserId: _session?.userId);
}

Conversation _conversationFromEntity(storage.ConversationEntity entity) {
  return Conversation(
    id: entity.id,
    peerId: entity.peerId,
    peerName: entity.peerName,
    peerPhone: entity.peerPhone,
    lastMessage: entity.lastMessage,
    lastMessageTimestamp: entity.lastMessageTimestamp == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(entity.lastMessageTimestamp!),
    lastMessageType: entity.lastMessageType == null
        ? null
        : _contentTypeFromStorage(
            storage.StorageMessageContentType.values.firstWhere(
              (value) => value.name == entity.lastMessageType,
              orElse: () => storage.StorageMessageContentType.text,
            ),
          ),
    lastMessageOutgoing: entity.lastMessageOutgoing,
    lastMessageStatus: entity.lastMessageStatus == null
        ? null
        : _statusFromStorage(
            storage.StorageMessageStatus.values.firstWhere(
              (value) => value.name == entity.lastMessageStatus,
              orElse: () => storage.StorageMessageStatus.sent,
            ),
          ),
    unreadCount: entity.unreadCount,
    isMuted: entity.isMuted,
    isPinned: entity.isPinned,
    isGroup: entity.isGroup,
    groupMembers: _csv(entity.groupMembers),
    groupAdmins: _csv(entity.groupAdmins),
    isArchived: entity.isArchived,
    disappearingDuration: Duration(milliseconds: entity.disappearingDuration),
    isFavorite: entity.isFavorite,
    isLocked: entity.isLocked,
    manuallyUnread: entity.manuallyUnread,
    isReadOnly: entity.isReadOnly,
    isExportEnabled: entity.isExportEnabled,
    groupDescription: entity.groupDescription,
    groupPhoto: entity.groupPhoto,
    draft: entity.draft,
  );
}

LocalMessage _messageFromEntity(
  storage.MessageEntity entity, {
  bool isGroup = false,
}) {
  return LocalMessage(
    id: entity.id,
    conversationId: entity.conversationId,
    senderId: entity.senderId,
    peerId: entity.conversationId,
    content: entity.content,
    contentType: _contentTypeFromStorage(entity.contentType),
    timestamp: DateTime.fromMillisecondsSinceEpoch(entity.timestamp),
    status:
        isGroup &&
            entity.isOutgoing &&
            entity.receiptRecipients == null &&
            (entity.status == storage.StorageMessageStatus.read ||
                entity.status == storage.StorageMessageStatus.delivered)
        ? MessageStatus.sent
        : _statusFromStorage(entity.status),
    isOutgoing: entity.isOutgoing,
    replyToId: entity.replyToId,
    isStarred: entity.isStarred,
    expiresAt: entity.expiresAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(entity.expiresAt!),
    editedAt: entity.editedAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(entity.editedAt!),
    reactions: entity.reactions,
    caption: entity.caption,
    isViewOnce: entity.isViewOnce,
    isViewed: entity.isViewed,
    isMediaPreviewDeferred: entity.isMediaPreviewDeferred,
    receiptRecipients: entity.receiptRecipients,
    deliveredTo: entity.deliveredTo,
    readBy: entity.readBy,
    isPinned: entity.isPinned,
    pinnedAt: entity.pinnedAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(entity.pinnedAt!),
  );
}

List<String> _csv(String? value) => value == null || value.trim().isEmpty
    ? const []
    : value.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

MessageContentType _contentTypeFromStorage(
  storage.StorageMessageContentType type,
) {
  return switch (type) {
    storage.StorageMessageContentType.text => MessageContentType.text,
    storage.StorageMessageContentType.image => MessageContentType.image,
    storage.StorageMessageContentType.file => MessageContentType.file,
    storage.StorageMessageContentType.voiceNote => MessageContentType.voiceNote,
    storage.StorageMessageContentType.system => MessageContentType.system,
    storage.StorageMessageContentType.deleted => MessageContentType.deleted,
    storage.StorageMessageContentType.poll => MessageContentType.poll,
  };
}

MessageStatus _statusFromStorage(storage.StorageMessageStatus status) {
  return switch (status) {
    storage.StorageMessageStatus.sending => MessageStatus.sending,
    storage.StorageMessageStatus.sent => MessageStatus.sent,
    storage.StorageMessageStatus.delivered => MessageStatus.delivered,
    storage.StorageMessageStatus.read => MessageStatus.read,
    storage.StorageMessageStatus.failed => MessageStatus.failed,
  };
}
