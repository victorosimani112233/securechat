part of 'file_transfer_manager.dart';

class _BlobPointerDelivery {
  const _BlobPointerDelivery({
    required this.crypto,
    required this.newDeliveryId,
    required this.send,
  });

  final CryptoService crypto;
  final String Function() newDeliveryId;
  final ReliableSignalSender send;

  /// Enqueue one encrypted reference per recipient after the upload is durable.
  Future<void> queue(_OutgoingBlobJob job, UploadedAttachment uploaded) async {
    final pointer = _encodeUploadedBlobPointer(job, uploaded);
    final timestamp = DateTime.now();
    final groupEnvelope = job.isGroup
        ? await _encryptGroupBlobPointer(job, pointer, timestamp)
        : null;
    late final plaintext = groupEnvelope == null
        ? pointer
        : encodePrivateGroupRoute(
            groupId: job.recipientId,
            groupEnvelope: groupEnvelope,
          );
    if (job.isGroup) {
      await checkGroupRecipients(
        crypto,
        job.recipientId,
        job.localUserId,
        job.recipients,
      );
    }
    for (final recipient in job.recipients) {
      await _queueForRecipient(job, recipient, plaintext, timestamp);
    }
  }

  Future<void> _queueForRecipient(
    _OutgoingBlobJob job,
    String recipient,
    String plaintext,
    DateTime timestamp,
  ) async {
    final envelope = await crypto.encryptDirect(
      recipientId: recipient,
      plaintext: plaintext,
    );
    final deliveryId = newDeliveryId();
    await send(
      EncryptedSignalMessage(
        senderId: job.localUserId,
        recipientId: recipient,
        timestamp: timestamp,
        envelope: envelope,
        deliveryId: deliveryId,
        soundTag: remoteSoundTag(
          deliveryId,
          group: job.isGroup ? job.recipientId : null,
        ),
      ),
      messageId: job.messageId,
    );
  }

  Future<String> _encryptGroupBlobPointer(
    _OutgoingBlobJob job,
    String pointer,
    DateTime timestamp,
  ) async {
    // Recipients need the sender key before they can open the shared pointer.
    await distributeGroupSenderKey(
      crypto: crypto,
      senderId: job.localUserId,
      groupId: job.recipientId,
      members: job.groupMembers,
      timestamp: timestamp,
      send: (key) => send(
        EncryptedSignalMessage(
          senderId: key.senderId,
          recipientId: key.recipientId,
          timestamp: key.timestamp,
          envelope: key.envelope,
          deliveryId: key.deliveryId ?? newDeliveryId(),
          soundTag: key.soundTag,
          suppressPush: key.suppressPush,
        ),
        messageId: job.messageId,
      ),
    );
    return crypto.encryptGroup(
      senderId: job.localUserId,
      groupId: job.recipientId,
      plaintext: pointer,
    );
  }
}

String _encodeUploadedBlobPointer(
  _OutgoingBlobJob job,
  UploadedAttachment uploaded,
) {
  final manifest = _PrivateFileManifest(
    fileName: job.fileName,
    mimeType: job.mimeType,
    fileSize: job.fileSize,
    caption: job.caption,
    isViewOnce: job.isViewOnce,
    originalMessageId: job.messageId,
    absoluteExpiresAt: job.absoluteExpiresAt,
  );
  return blobPointerPrefix +
      jsonEncode(<String, Object?>{
        'v': 1,
        'id': uploaded.id,
        'key': base64Encode(job.key),
        'size': job.sealedSize,
        // A group member must not be able to delete the file for the other members.
        if (!job.isGroup && uploaded.deleteToken != null)
          'del': uploaded.deleteToken,
        'manifest': manifest.toJson(),
      });
}
