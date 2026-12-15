import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../chat/conversation_preview.dart';
import '../chat/view_once_receipts.dart';
import '../contacts/contact_service.dart';
import '../contacts/phone_number_sharing_service.dart';
import '../contacts/profile_name_sharing_service.dart';
import '../core/models.dart';
import '../core/peer_display_name.dart';
import '../groups/private_group_control.dart';
import '../incoming/incoming_message_handler.dart';
import '../l10n/service_strings.dart';
import '../safety/block_list.dart';
import '../services/async_operation_tracker.dart';
import '../services/session_store.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart';
import '../storage/storage_management_service.dart';
import 'file_transfer_manager.dart';
import 'media_attachment.dart';
import 'media_vault.dart';
import 'voice_note_service.dart';

class MediaSendOutcome {
  const MediaSendOutcome({required this.attachment, required this.result});
  final MediaAttachment attachment;
  final FileTransferResult result;
}

class MediaMessageService {
  MediaMessageService({
    required SecureChatDatabase database,
    required FileTransferManager transfers,
    required SessionStore session,
    required Directory localMediaDirectory,
    StorageManagementService? storageManagement,
    NetworkKindProvider? networkKindProvider,
    AsyncOperationFailureHandler? onAsyncFailure,
    this.sendDeliveredReceipt,
    PhoneNumberSharingService? phoneSharing,
    ProfileNameSharingService? profileNames,
    ViewOnceReceipts? viewOnceReceipts,
    MediaVault? vault,
    PrivateGroupControlSender? groupControls,
    ContactIdentityResolver? identityResolver,
    ServiceStrings? strings,
  }) : _database = database,
       _transfers = transfers,
       _session = session,
       _localMediaDirectory = localMediaDirectory,
       _storageManagement = storageManagement,
       _networkKindProvider = networkKindProvider,
       _phoneSharing = phoneSharing,
       _profileNames = profileNames,
       _viewOnceReceipts = viewOnceReceipts,
       _vault = vault,
       _groupControls = groupControls,
       _identityResolver =
           identityResolver ?? ContactIdentityResolver(database: database),
       _strings =
           strings ??
           ServiceStrings(languageCode: () async => session.languagePreference),
       _operations = AsyncOperationTracker(onFailure: onAsyncFailure);

  final SecureChatDatabase _database;
  final FileTransferManager _transfers;
  final SessionStore _session;
  final Directory _localMediaDirectory;
  final Future<bool> Function(String recipientId, String messageId)?
  sendDeliveredReceipt;
  final StorageManagementService? _storageManagement;
  final NetworkKindProvider? _networkKindProvider;
  final PhoneNumberSharingService? _phoneSharing;
  final ProfileNameSharingService? _profileNames;
  final ViewOnceReceipts? _viewOnceReceipts;

  /// Gonderilen dosyanin yerel kopyasi diske sifreli yazilir (Bulgu 11).
  final MediaVault? _vault;
  final PrivateGroupControlSender? _groupControls;
  final ContactIdentityResolver _identityResolver;
  final ServiceStrings _strings;
  final _acceptedMessages = StreamController<IncomingMessageEvent>.broadcast(
    sync: true,
  );
  Stream<IncomingMessageEvent> get acceptedMessages => _acceptedMessages.stream;
  final AsyncOperationTracker _operations;
  final Random _random = Random.secure();
  StreamSubscription<ReceivedFile>? _receivedSubscription;
  Future<void> _incomingTail = Future<void>.value();
  Future<void>? _closeTask;
  bool _closed = false;
  final _activeViewOnce = <String>{};
  final _purgingViewOnce = <String>{};
  final _handledDirectly = <String>{};

  void start() {
    if (_closed) throw StateError('Media message service is closed');
    if (_receivedSubscription == null) {
      _operations.run(
        'media.view-once.recover-cleanup',
        cleanupViewedOnceMedia(),
      );
    }
    try {
      _transfers.setIncomingFilePersistence(
        persist: _persistIncomingDirectly,
        isPersisted: _isIncomingMessagePersisted,
        onOutgoingBlobSettled: _onOutgoingBlobSettled,
      );
    } on NoSuchMethodError {
      // Minimal test fakes only implement receivedFiles.
    }
    _receivedSubscription ??= _transfers.receivedFiles.listen((received) {
      if (_handledDirectly.remove(received.transferId)) return;
      final pending = _enqueuePersistIncoming(
        received,
        acknowledgeChunks: true,
      );
      _operations.run('media-message.persist-incoming', pending);
    });
  }

  Future<void> _persistIncomingDirectly(ReceivedFile received) async {
    _handledDirectly.add(received.transferId);
    try {
      await _enqueuePersistIncoming(received);
    } catch (_) {
      _handledDirectly.remove(received.transferId);
      rethrow;
    }
  }

  Future<void> _onOutgoingBlobSettled(
    String messageId, {
    required bool succeeded,
  }) async {
    await _database.messages.updateStatusIfSending(
      messageId,
      succeeded ? StorageMessageStatus.sent : StorageMessageStatus.failed,
      includeFailed: true,
    );
  }

  Future<bool> _isIncomingMessagePersisted(String messageId) async =>
      await _database.messages.getById(messageId) != null;

  Future<void> _enqueuePersistIncoming(
    ReceivedFile received, {
    bool acknowledgeChunks = false,
  }) {
    // Replays can use different transfer IDs; serialize the message-ID
    // deduplication and unread update, not just chunk assembly.
    final pending = _incomingTail.then(
      (_) => _persistIncoming(received, acknowledgeChunks: acknowledgeChunks),
    );
    _incomingTail = pending.then<void>((_) {}, onError: (_, _) {});
    return pending;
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
    if (_receivedSubscription != null) {
      try {
        _transfers.setIncomingFilePersistence(
          persist: null,
          isPersisted: null,
          onOutgoingBlobSettled: null,
        );
      } on NoSuchMethodError {
        // Minimal test fakes only implement receivedFiles.
      }
    }
    _handledDirectly.clear();
    await _receivedSubscription?.cancel();
    _receivedSubscription = null;
    _activeViewOnce.clear();
    _operations.run(
      'media.view-once.shutdown-cleanup',
      cleanupViewedOnceMedia(),
    );
    await _operations.close();
    await _acceptedMessages.close();
  }

  /// Deterministic boundary for background/file callbacks already delivered
  /// to this service. Production shutdown uses [close]; tests and foreground
  /// reconciliation can await persistence without stopping the service.
  Future<void> waitForIdle() => _operations.waitForIdle();

  Future<List<MediaSendOutcome>> send({
    required String conversationId,
    required String recipientId,
    required List<MediaAttachment> attachments,
    required bool isGroup,
    required List<String> groupMembers,
    String? caption,
    bool isViewOnce = false,
    VoiceNoteMetadata? voiceNote,
  }) async {
    final localUserId = _session.userId;
    if (localUserId == null || localUserId.isEmpty) {
      throw StateError('Medya göndermek için oturum açılmalıdır.');
    }
    if (attachments.isEmpty) return const [];
    if (voiceNote != null && attachments.length != 1) {
      throw ArgumentError('Sesli mesaj tek bir ses kaydı içermelidir.');
    }
    final conversation = await _database.conversations.getById(conversationId);
    if (conversation != null && conversation.isGroup != isGroup) {
      throw StateError('Conversation type changed; reopen the conversation');
    }
    final notes = isPersonalNotes(conversationId);
    if (notes &&
        (conversationId != personalNotesId(localUserId) ||
            isGroup ||
            recipientId != conversationId)) {
      throw StateError('Invalid notes destination');
    }
    if (!isGroup && !notes) {
      await _phoneSharing?.shareWith(recipientId);
      await _profileNames?.shareWith(recipientId);
    }
    final album =
        attachments.where((item) => item.isImage).length > 1 && !isViewOnce
        ? _newId('album')
        : null;
    final outcomes = <MediaSendOutcome>[];
    for (var index = 0; index < attachments.length; index++) {
      var recipients = <String>[recipientId];
      var transferMembers = const <String>[];
      if (isGroup) {
        final group = await _database.conversations.getById(conversationId);
        final members = (group?.groupMembers ?? '')
            .split(',')
            .map((id) => id.trim())
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();
        if (group?.isGroup != true ||
            !group!.canPublish(localUserId) ||
            recipientId != conversationId) {
          throw StateError('Group membership is required to send media');
        }
        // A picker can stay open while a member leaves. Never use its stale
        // recipient list to distribute new media keys to departed members.
        recipients = List<String>.unmodifiable(
          members.where((id) => id != localUserId),
        );
        // Transfer membership validation includes self; receipt targets do not.
        transferMembers = List<String>.unmodifiable(members);
        await _groupControls?.send(
          senderId: localUserId,
          groupId: conversationId,
          groupName: group.peerName,
          memberIds: members,
          recipients: members,
          action: 'CREATE',
        );
      }
      final attachment = attachments[index];
      final messageId = album != null && attachment.isImage
          ? '${album}_$index'
          : _newId('media');
      final retained = await _retain(attachment, messageId);
      final itemCaption = index == 0 ? _cleanCaption(caption) : null;
      final wireCaption = voiceNote?.encode() ?? itemCaption;
      await _persistOutgoing(
        messageId: messageId,
        conversationId: conversationId,
        localUserId: localUserId,
        attachment: attachment,
        retained: retained,
        caption: itemCaption,
        isViewOnce: isViewOnce,
        voiceNote: voiceNote,
        status: notes
            ? StorageMessageStatus.read
            : StorageMessageStatus.sending,
        receiptRecipients: notes ? const [] : recipients,
      );
      if (notes) {
        outcomes.add(
          MediaSendOutcome(
            attachment: attachment,
            result: FileTransferSuccess(
              transferId: messageId,
              fileName: attachment.fileName,
              mimeType: attachment.mimeType,
              fileSize: attachment.fileSize,
            ),
          ),
        );
        continue;
      }
      late final FileTransferResult result;
      // Sifreli yerel kopya degil, kullanicinin sectigi duz kaynak gonderilir.
      final source = _vault == null ? retained : File(attachment.path);
      try {
        result = await _transfers.sendFile(
          localUserId: localUserId,
          recipientId: recipientId,
          file: source,
          fileName: attachment.fileName,
          mimeType: attachment.mimeType,
          isGroup: isGroup,
          groupMembers: transferMembers,
          caption: wireCaption,
          isViewOnce: isViewOnce,
          originalMessageId: messageId,
        );
      } catch (_) {
        await _database.messages.updateStatusIfSending(
          messageId,
          StorageMessageStatus.failed,
        );
        rethrow;
      } finally {
        // Kaynak ile kopya ayni dosyaysa gonderimden sonra muhurlenir.
        await _vault?.sealInPlace(retained);
      }
      // Persist before transfer so a fast delivery receipt cannot be lost.
      // When a retryable upload stays in the persistent outgoing blob queue,
      // leave the message in `sending` until retryPendingOutgoingBlobs settles it.
      if (result is FileTransferSuccess) {
        await _database.messages.updateStatusIfSending(
          messageId,
          StorageMessageStatus.sent,
        );
      } else if (result is FileTransferFailure && !result.retryable) {
        await _database.messages.updateStatusIfSending(
          messageId,
          StorageMessageStatus.failed,
        );
      }
      outcomes.add(MediaSendOutcome(attachment: attachment, result: result));
    }
    return outcomes;
  }

  Future<MediaSendOutcome> sendVoiceNote({
    required String conversationId,
    required String recipientId,
    required VoiceNoteDraft draft,
    required bool isGroup,
    required List<String> groupMembers,
  }) async {
    try {
      final results = await send(
        conversationId: conversationId,
        recipientId: recipientId,
        attachments: [draft.attachment],
        isGroup: isGroup,
        groupMembers: groupMembers,
        voiceNote: draft.metadata,
      );
      return results.single;
    } finally {
      final draftFile = File(draft.attachment.path);
      if (await draftFile.exists()) await draftFile.delete();
    }
  }

  /// Called only after an explicit open in an authorized chat. This does not
  /// claim view-once media; the caller must still use [markViewOnceViewed].
  Future<LocalMessage?> activateMediaPreview(LocalMessage message) async {
    if (_closed) return null;
    final entity = await _database.messages.activateMediaPreview(
      message.id,
      conversationId: message.conversationId,
    );
    if (entity == null) return null;
    return LocalMessage.fromJson({
      ...entity.toJson(),
      'peerId': message.peerId,
    });
  }

  Future<bool> markViewOnceViewed(LocalMessage message) async {
    if (!message.isViewOnce ||
        message.isOutgoing ||
        message.isViewed ||
        !_activeViewOnce.add(message.id))
      return false;
    try {
      final claimed = await _database.messages.markViewOnceAsViewed(message.id);
      if (!claimed) _activeViewOnce.remove(message.id);
      final receipts = _viewOnceReceipts;
      if (claimed && receipts != null) {
        // Istege bagli bildirim; gosterimi geciktirmez.
        _operations.run(
          'media.view-once.opened',
          receipts.notifyOpened(message),
        );
      }
      return claimed;
    } catch (_) {
      _activeViewOnce.remove(message.id);
      rethrow;
    }
  }

  void finishViewOnce(String id) {
    _activeViewOnce.remove(id);
    if (_closed) return;
    _operations.run('media.view-once.cleanup', _purgeViewedOnce(id));
  }

  Future<void> cleanupViewedOnceMedia() async {
    Object? failure;
    StackTrace? failureStack;
    for (final message in await _database.messages.getAllMessages()) {
      if (message.isViewOnce &&
          message.isViewed &&
          !message.isOutgoing &&
          !_activeViewOnce.contains(message.id) &&
          (message.content.isNotEmpty || message.caption != null)) {
        try {
          await _purgeViewedOnce(message.id);
        } catch (error, stack) {
          failure ??= error;
          failureStack ??= stack;
        }
      }
    }
    if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
  }

  Future<void> _purgeViewedOnce(String id) async {
    if (!_purgingViewOnce.add(id)) return;
    try {
      final entity = await _database.messages.getById(id);
      if (entity == null ||
          !entity.isViewOnce ||
          !entity.isViewed ||
          entity.isOutgoing)
        return;
      final message = LocalMessage.fromJson(entity.toJson());
      final path = message.isFileMessage ? message.filePath : null;
      if (path != null && path.isNotEmpty) {
        final storage = _storage;
        final resolved = await storage.resolveStoredMediaPath(
          path,
          strict: true,
        );
        if (resolved != null) {
          await File(resolved).delete();
          await _vault?.discardOpened(resolved);
        }
      }
      // Keep the viewed tombstone to prevent replay, but not the content or
      // caption. Retain the path on deletion failure so startup can retry.
      await _database.messages.eraseViewedOnceContent(id);
    } finally {
      _purgingViewOnce.remove(id);
    }
  }

  Future<File> _retain(MediaAttachment attachment, String messageId) async {
    final sentDirectory = Directory('${_localMediaDirectory.path}/sent');
    await sentDirectory.create(recursive: true);
    final safeName = sanitizeMediaFileName(attachment.fileName);
    final target = File('${sentDirectory.path}/${messageId}_$safeName');
    final source = File(attachment.path);
    if (source.absolute.path == target.absolute.path) return source;
    final vault = _vault;
    if (vault == null) return source.copy(target.path);
    await vault.sealFiles([source], target);
    return target;
  }

  StorageManagementService get _storage =>
      _storageManagement ??
      StorageManagementService(
        _database,
        mediaDirectory: _localMediaDirectory,
        vault: _vault,
      );

  /// Saklanan medya icin kullanilabilir (gerekirse cozulmus) yol; ileti
  /// ve benzeri yeniden gonderim yollari icin.
  Future<String?> usableMediaPath(String storedPath) async =>
      _vault == null ? storedPath : _storage.resolveMediaPath(storedPath);

  Future<void> _persistOutgoing({
    required String messageId,
    required String conversationId,
    required String localUserId,
    required MediaAttachment attachment,
    required File retained,
    required String? caption,
    required bool isViewOnce,
    required VoiceNoteMetadata? voiceNote,
    required StorageMessageStatus status,
    required List<String> receiptRecipients,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final content = voiceNote == null
        ? LocalMessage.buildFileContent(
            fileName: attachment.fileName,
            mimeType: attachment.mimeType,
            fileSize: attachment.fileSize,
            filePath: retained.absolute.path,
          )
        : LocalMessage.buildVoiceNoteContent(
            fileName: attachment.fileName,
            mimeType: attachment.mimeType,
            fileSize: attachment.fileSize,
            filePath: retained.absolute.path,
            duration: voiceNote.duration,
            waveform: voiceNote.waveform,
          );
    await _database.messages.insert(
      MessageEntity(
        id: messageId,
        conversationId: conversationId,
        senderId: localUserId,
        content: content,
        contentType: _contentType(
          attachment.mimeType,
          isVoiceNote: voiceNote != null,
        ),
        timestamp: now,
        status: status,
        isOutgoing: true,
        receiptRecipients: receiptRecipients,
        caption: caption,
        isViewOnce: isViewOnce,
      ),
    );
    await _database.conversations.updateLastMessageById(
      conversationId,
      _preview(
        attachment.mimeType,
        caption,
        attachment.fileName,
        isVoiceNote: voiceNote != null,
        isViewOnce: isViewOnce,
      ),
      now,
      type: _contentType(attachment.mimeType, isVoiceNote: voiceNote != null),
      outgoing: true,
      status: status,
    );
  }

  Future<void> _persistIncoming(
    ReceivedFile received, {
    required bool acknowledgeChunks,
  }) async {
    final expiresAt = received.absoluteExpiresAt;
    final group = received.groupId == null
        ? null
        : await _database.conversations.getById(received.groupId!);
    if (group != null &&
        group.isReadOnly &&
        !group.canPublish(received.senderId)) {
      if (await received.file.exists()) await received.file.delete();
      return;
    }
    if ((expiresAt != null && !expiresAt.isAfter(DateTime.now())) ||
        await BlockList(_database.cryptoState).isBlocked(received.senderId)) {
      try {
        await received.file.delete();
      } on FileSystemException {
        // Dosya zaten yoksa yapilacak bir sey kalmadi.
      }
      return;
    }
    final conversationId = received.groupId ?? received.senderId;
    final messageId = received.originalMessageId?.trim().isNotEmpty == true
        ? received.originalMessageId!.trim()
        : 'file-${received.transferId}';
    final existing = await _database.messages.getById(messageId);
    if (existing != null) {
      final parts = existing.content.split('|');
      final existingPath = parts.length > 3 ? parts[3] : '';
      if (existingPath != received.file.absolute.path &&
          await received.file.exists()) {
        try {
          await received.file.delete();
        } on FileSystemException {
          // Redundant file already gone.
        }
      }
      return;
    }
    var conversation = await _database.conversations.getById(conversationId);
    if (conversation == null) {
      conversation = ConversationEntity(
        id: conversationId,
        peerId: conversationId,
        // Grup adi davetle gelir; birebirde ic kimlik ad olarak saklanmaz
        // (gosterim katmani "Bilinmeyen kisi" der).
        peerName: received.groupId != null
            ? conversationId
            : await ProfileNameSharingService.storedLabel(
                    _database,
                    received.senderId,
                  ) ??
                  '',
        peerPhone: '',
        isGroup: received.groupId != null,
        groupMembers: received.groupId == null ? null : received.senderId,
      );
    }
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final voiceNote = received.mimeType.startsWith('audio/')
        ? VoiceNoteMetadata.tryDecode(received.caption)
        : null;
    final isMediaPreviewDeferred = await _shouldDeferIncomingPreview(
      received,
      isVoiceNote: voiceNote != null,
    );
    final filePath = received.file.absolute.path;
    final content = voiceNote == null
        ? LocalMessage.buildFileContent(
            fileName: sanitizeMediaFileName(received.fileName),
            mimeType: received.mimeType,
            fileSize: received.fileSize,
            filePath: filePath,
          )
        : LocalMessage.buildVoiceNoteContent(
            fileName: sanitizeMediaFileName(received.fileName),
            mimeType: received.mimeType,
            fileSize: received.fileSize,
            filePath: filePath,
            duration: voiceNote.duration,
            waveform: voiceNote.waveform,
          );
    final write = await _database.messages.receive(
      MessageEntity(
        id: messageId,
        conversationId: conversationId,
        senderId: received.senderId,
        content: content,
        contentType: _contentType(
          received.mimeType,
          isVoiceNote: voiceNote != null,
        ),
        timestamp: timestamp,
        status: StorageMessageStatus.delivered,
        isOutgoing: false,
        expiresAt: received.absoluteExpiresAt?.millisecondsSinceEpoch,
        caption: voiceNote == null ? _cleanCaption(received.caption) : null,
        isViewOnce: received.isViewOnce,
        isMediaPreviewDeferred: isMediaPreviewDeferred,
      ),
      conversation: conversation,
      preview: _preview(
        received.mimeType,
        voiceNote == null ? received.caption : null,
        received.fileName,
        isVoiceNote: voiceNote != null,
        isViewOnce: received.isViewOnce,
      ),
    );
    if (write != IncomingMessageWrite.inserted) {
      if (write == IncomingMessageWrite.expired &&
          await received.file.exists()) {
        await received.file.delete();
      }
      return;
    }
    // Publish only after the file and chat state exist, so notifications and
    // background shutdown observe a fully persisted message.
    final strings = await _strings.load();
    final identity = await _identityResolver.resolve(received.senderId);
    final senderName = peerDisplayName(
      identity.displayName,
      peerId: received.senderId,
      phone: conversation.isGroup ? '' : identity.phoneNumber,
      unknown: conversation.isGroup
          ? strings.group_unknown_member
          : strings.unknown_contact,
    );
    _acceptedMessages.add(
      IncomingMessageEvent(
        messageId: messageId,
        conversationId: conversationId,
        title: conversation.isGroup
            ? '$senderName (${conversation.peerName})'
            : senderName,
        preview: received.isViewOnce
            ? strings.view_once
            : voiceNote != null
            ? strings.voice_message
            : received.mimeType.startsWith('image/')
            ? strings.photos
            : strings.file,
        timestamp: DateTime.fromMillisecondsSinceEpoch(timestamp),
        isMuted: conversation.isMuted,
        isMention: false,
        customSound: conversation.customNotificationUri,
        expiresAt: expiresAt?.millisecondsSinceEpoch,
      ),
    );
    // Blob pointers are acknowledged by IncomingMessageHandler. For the chunk
    // protocol the authenticated manifest supplies the sender's message ID.
    if (acknowledgeChunks &&
        received.originalMessageId?.trim().isNotEmpty == true) {
      await sendDeliveredReceipt?.call(received.senderId, messageId);
    }
  }

  Future<bool> _shouldDeferIncomingPreview(
    ReceivedFile received, {
    required bool isVoiceNote,
  }) async {
    // Pushed chunks have already consumed bandwidth and passed authentication.
    // Preserve the only received copy; policy can defer previews, not receipt.
    // True pre-download opt-out requires a transfer handshake in the protocol.
    if (isVoiceNote) return false;
    final storage = _storageManagement;
    final network = _networkKindProvider;
    if (storage == null || network == null) return false;
    final policy = await storage.loadPolicy();
    return !storage.shouldDownload(
      policy: policy,
      category: storage.categoryFor(received.mimeType),
      fileSize: received.fileSize,
      network: network.currentNetworkKind,
    );
  }

  String _newId(String prefix) {
    final bytes = List<int>.generate(12, (_) => _random.nextInt(256));
    final suffix = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '$prefix-${DateTime.now().microsecondsSinceEpoch}-$suffix';
  }
}

StorageMessageContentType _contentType(
  String mimeType, {
  bool isVoiceNote = false,
}) => isVoiceNote
    ? StorageMessageContentType.voiceNote
    : mimeType.startsWith('image/')
    ? StorageMessageContentType.image
    : StorageMessageContentType.file;

String? _cleanCaption(String? caption) {
  final clean = caption?.trim();
  if (clean == null || clean.isEmpty) return null;
  return clean.length <= 1000 ? clean : clean.substring(0, 1000);
}

String _preview(
  String mimeType,
  String? caption,
  String fileName, {
  bool isVoiceNote = false,
  bool isViewOnce = false,
}) {
  if (isViewOnce) return viewOncePreviewLabel;
  if (isVoiceNote) return 'Sesli mesaj';
  final clean = _cleanCaption(caption);
  if (mimeType.startsWith('image/')) {
    return clean == null ? 'Fotoğraf' : 'Fotoğraf · $clean';
  }
  return clean == null ? sanitizeMediaFileName(fileName) : 'Dosya · $clean';
}
