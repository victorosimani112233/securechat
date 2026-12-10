part of 'file_transfer_manager.dart';

typedef _PendingBlobDownload = ({
  _BlobPointer pointer,
  String senderId,
  String? groupId,
  String? stagedOutputPath,
});

/// Tamamlanmamış HTTP aktarımlarının şifreli disk kayıtları.
class _PendingBlobStore {
  _PendingBlobStore(Directory root, this._metadataCrypto, this._newId)
    : incoming = Directory('${root.path}/incoming_blobs'),
      outgoing = Directory('${root.path}/outgoing_blobs');

  final Directory incoming;
  final Directory outgoing;
  final LocalAeadCryptoService _metadataCrypto;
  final String Function() _newId;

  File incomingMarker(String transferId) =>
      File('${incoming.path}/$transferId.pending');
  File outgoingMarker(String jobId) => File('${outgoing.path}/$jobId.pending');

  Future<_OutgoingBlobJob> readOutgoing(File marker) async =>
      _OutgoingBlobJob.fromJson(await _read(marker));

  Future<void> writeOutgoing(File marker, _OutgoingBlobJob job) =>
      _write(marker, job.toJson());

  Future<_PendingBlobDownload> readIncoming(
    File marker, {
    required int maximumFileSize,
  }) async {
    final json = await _read(marker);
    return (
      pointer: _BlobPointer.fromJson(
        (json['pointer'] as Map).cast<String, Object?>(),
        maximumFileSize: maximumFileSize,
      ),
      senderId: json['senderId'] as String,
      groupId: json['groupId'] as String?,
      stagedOutputPath: json['stagedOutput'] as String?,
    );
  }

  Future<void> writeIncoming(
    File marker, {
    required _BlobPointer pointer,
    required String senderId,
    required String? groupId,
    String? stagedOutputPath,
  }) async {
    await _write(marker, {
      'pointer': pointer.toJson(),
      'senderId': senderId,
      'groupId': groupId,
      if (stagedOutputPath != null) 'stagedOutput': stagedOutputPath,
    });
  }

  Future<Map<String, Object?>> _read(File marker) async {
    final plaintext = await _metadataCrypto.decryptStorageJson(
      await marker.readAsString(),
    );
    return (jsonDecode(plaintext) as Map).cast<String, Object?>();
  }

  /// Sifreli JSON kaydini ayni dizinde gecici dosyaya yazip atomik olarak
  /// yerine gecirir; yazma ortasinda cokme olursa mevcut `.pending` bozulmaz.
  Future<void> _write(File target, Map<String, Object?> payload) async {
    final encrypted = await _metadataCrypto.encryptStorageJson(
      jsonEncode(payload),
    );
    final temp = File('${target.path}.tmp-${_newId()}');
    try {
      await temp.writeAsString(encrypted, flush: true);
      await temp.rename(target.path);
    } catch (_) {
      if (await temp.exists()) {
        try {
          await temp.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }
}

/// Kalici giden ek kuyrugu kaydi (sifreli olarak diske yazilir).
class _OutgoingBlobJob {
  const _OutgoingBlobJob({
    required this.jobId,
    required this.localUserId,
    required this.recipientId,
    required this.isGroup,
    required this.groupMembers,
    required this.recipients,
    required this.messageId,
    required this.fileName,
    required this.mimeType,
    required this.fileSize,
    required this.sealedSize,
    required this.caption,
    required this.isViewOnce,
    required this.absoluteExpiresAt,
    required this.key,
    required this.uploadKey,
    this.uploaded,
  });

  final String jobId;
  final String localUserId;
  final String recipientId;
  final bool isGroup;
  final List<String> groupMembers;
  final List<String> recipients;
  final String messageId;
  final String fileName;
  final String mimeType;
  final int fileSize;
  final int sealedSize;
  final String? caption;
  final bool isViewOnce;
  final DateTime? absoluteExpiresAt;
  final List<int> key;
  final String uploadKey;
  final UploadedAttachment? uploaded;

  _OutgoingBlobJob withUploaded(UploadedAttachment value) => _OutgoingBlobJob(
    jobId: jobId,
    localUserId: localUserId,
    recipientId: recipientId,
    isGroup: isGroup,
    groupMembers: groupMembers,
    recipients: recipients,
    messageId: messageId,
    fileName: fileName,
    mimeType: mimeType,
    fileSize: fileSize,
    sealedSize: sealedSize,
    caption: caption,
    isViewOnce: isViewOnce,
    absoluteExpiresAt: absoluteExpiresAt,
    key: key,
    uploadKey: uploadKey,
    uploaded: value,
  );

  factory _OutgoingBlobJob.fromJson(Map<String, Object?> json) {
    final uploadedMap = json['uploaded'] as Map?;
    final uploaded = uploadedMap == null
        ? null
        : UploadedAttachment(
            uploadedMap['id'] as String,
            deleteToken: uploadedMap['del'] as String?,
          );
    final rawExpires = json['expiresAt'] as num?;
    return _OutgoingBlobJob(
      jobId: json['jobId'] as String,
      localUserId: json['localUserId'] as String,
      recipientId: json['recipientId'] as String,
      isGroup: json['isGroup'] as bool? ?? false,
      groupMembers: (json['groupMembers'] as List? ?? const [])
          .cast<String>()
          .toList(growable: false),
      recipients: (json['recipients'] as List).cast<String>().toList(
        growable: false,
      ),
      messageId: json['messageId'] as String,
      fileName: json['fileName'] as String,
      mimeType: json['mimeType'] as String,
      fileSize: (json['fileSize'] as num).toInt(),
      sealedSize: (json['sealedSize'] as num).toInt(),
      caption: json['caption'] as String?,
      isViewOnce: json['isViewOnce'] as bool? ?? false,
      absoluteExpiresAt: rawExpires == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(rawExpires.toInt()),
      key: base64Decode(json['key'] as String),
      uploadKey: json['uploadKey'] as String,
      uploaded: uploaded,
    );
  }

  Map<String, Object?> toJson() => {
    'v': 1,
    'jobId': jobId,
    'localUserId': localUserId,
    'recipientId': recipientId,
    'isGroup': isGroup,
    'groupMembers': groupMembers,
    'recipients': recipients,
    'messageId': messageId,
    'fileName': fileName,
    'mimeType': mimeType,
    'fileSize': fileSize,
    'sealedSize': sealedSize,
    if (caption != null) 'caption': caption,
    'isViewOnce': isViewOnce,
    if (absoluteExpiresAt != null)
      'expiresAt': absoluteExpiresAt!.millisecondsSinceEpoch,
    'key': base64Encode(key),
    'uploadKey': uploadKey,
    if (uploaded != null)
      'uploaded': {
        'id': uploaded!.id,
        if (uploaded!.deleteToken != null) 'del': uploaded!.deleteToken,
      },
  };
}
