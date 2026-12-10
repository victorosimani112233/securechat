part of 'secure_chat_database.dart';

class _StorageSnapshot {
  _StorageSnapshot({
    required Map<String, ConversationEntity> conversations,
    required this.messages,
    required Map<String, ContactEntity> contacts,
    required Map<String, CallLogEntity> callLogs,
    required Map<String, ScheduledMessageEntity> scheduledMessages,
    required Map<String, ScheduledMessageHistoryEntity> scheduledMessageHistory,
    required Map<String, ExportLogEntity> exportLogs,
    required Map<String, PendingTimerUpdateEntity> pendingTimerUpdates,
    required Map<String, IdentityEntity> identities,
    required Map<int, PreKeyEntity> preKeys,
    required Map<int, SignedPreKeyEntity> signedPreKeys,
    required Map<String, SessionEntity> sessions,
    required Map<String, SenderKeyEntity> senderKeys,
    required Map<String, PendingSignalEntity> pendingSignals,
    required Map<String, String> cryptoState,
    required Map<String, VodozemacAccountEntity> vodozemacAccount,
    required Map<String, VodozemacSessionEntity> vodozemacSessions,
    required Map<String, VodozemacGroupSessionEntity> vodozemacGroupSessions,
    required Map<String, VodozemacInboundGroupSessionEntity>
    vodozemacInboundGroupSessions,
  }) : conversations = _TrackedMap(
         'conversations',
         conversations,
         (value) => value.toJson(),
         (key) => key,
       ),
       contacts = _TrackedMap(
         'contacts',
         contacts,
         (value) => value.toJson(),
         (key) => key,
       ),
       callLogs = _TrackedMap(
         'callLogs',
         callLogs,
         (value) => value.toJson(),
         (key) => key,
       ),
       scheduledMessages = _TrackedMap(
         'scheduledMessages',
         scheduledMessages,
         (value) => value.toJson(),
         (key) => key,
       ),
       scheduledMessageHistory = _TrackedMap(
         'scheduledMessageHistory',
         scheduledMessageHistory,
         (value) => value.toJson(),
         (key) => key,
       ),
       exportLogs = _TrackedMap(
         'exportLogs',
         exportLogs,
         (value) => value.toJson(),
         (key) => key,
       ),
       pendingTimerUpdates = _TrackedMap(
         'pendingTimerUpdates',
         pendingTimerUpdates,
         (value) => value.toJson(),
         (key) => key,
       ),
       identities = _TrackedMap(
         'identities',
         identities,
         (value) => value.toJson(),
         (key) => key,
       ),
       preKeys = _TrackedMap(
         'preKeys',
         preKeys,
         (value) => value.toJson(),
         (key) => key.toString(),
       ),
       signedPreKeys = _TrackedMap(
         'signedPreKeys',
         signedPreKeys,
         (value) => value.toJson(),
         (key) => key.toString(),
       ),
       sessions = _TrackedMap(
         'sessions',
         sessions,
         (value) => value.toJson(),
         (key) => key,
       ),
       senderKeys = _TrackedMap(
         'senderKeys',
         senderKeys,
         (value) => value.toJson(),
         (key) => key,
       ),
       pendingSignals = _TrackedMap(
         'pendingSignals',
         pendingSignals,
         (value) => value.toJson(),
         (key) => key,
       ),
       cryptoState = _TrackedMap(
         'cryptoState',
         cryptoState,
         (value) => {'value': value},
         (key) => key,
       ),
       vodozemacAccount = _TrackedMap(
         'vodozemacAccount',
         vodozemacAccount,
         (value) => value.toJson(),
         (key) => key,
       ),
       vodozemacSessions = _TrackedMap(
         'vodozemacSessions',
         vodozemacSessions,
         (value) => value.toJson(),
         (key) => key,
       ),
       vodozemacGroupSessions = _TrackedMap(
         'vodozemacGroupSessions',
         vodozemacGroupSessions,
         (value) => value.toJson(),
         (key) => key,
       ),
       vodozemacInboundGroupSessions = _TrackedMap(
         'vodozemacInboundGroupSessions',
         vodozemacInboundGroupSessions,
         (value) => value.toJson(),
         (key) => key,
       );

  final _TrackedMap<String, ConversationEntity> conversations;
  final _MessageTable messages;
  final _TrackedMap<String, ContactEntity> contacts;
  final _TrackedMap<String, CallLogEntity> callLogs;
  final _TrackedMap<String, ScheduledMessageEntity> scheduledMessages;
  final _TrackedMap<String, ScheduledMessageHistoryEntity>
  scheduledMessageHistory;
  final _TrackedMap<String, ExportLogEntity> exportLogs;
  final _TrackedMap<String, PendingTimerUpdateEntity> pendingTimerUpdates;
  final _TrackedMap<String, IdentityEntity> identities;
  final _TrackedMap<int, PreKeyEntity> preKeys;
  final _TrackedMap<int, SignedPreKeyEntity> signedPreKeys;
  final _TrackedMap<String, SessionEntity> sessions;
  final _TrackedMap<String, SenderKeyEntity> senderKeys;
  final _TrackedMap<String, PendingSignalEntity> pendingSignals;
  final _TrackedMap<String, String> cryptoState;
  final _TrackedMap<String, VodozemacAccountEntity> vodozemacAccount;
  final _TrackedMap<String, VodozemacSessionEntity> vodozemacSessions;
  final _TrackedMap<String, VodozemacGroupSessionEntity> vodozemacGroupSessions;
  final _TrackedMap<String, VodozemacInboundGroupSessionEntity>
  vodozemacInboundGroupSessions;

  /// Degisiklik izleyen tum koleksiyonlar.
  List<_Tracked> get tracked => [
    conversations,
    messages,
    contacts,
    callLogs,
    scheduledMessages,
    scheduledMessageHistory,
    exportLogs,
    pendingTimerUpdates,
    identities,
    preKeys,
    signedPreKeys,
    sessions,
    senderKeys,
    pendingSignals,
    cryptoState,
    // Vodozemac koleksiyonlari BU LISTEDE olmak zorunda: `_persist()`
    // diske yalniz buradakileri yaziyor. Eksik olduklari surece Olm
    // hesabi, Olm oturumlari ve Megolm grup oturumlari yalnizca bellekte
    // yasiyordu ve her uygulama kapanisinda kayboluyordu.
    //
    // Cihazda gorunen belirti prekey yayininin surekli reddedilmesiydi:
    // hesap diskte olmadigi icin her acilista yenisi uretiliyor, sunucu da
    // —dogru olarak— degisen kimligi "Explicit identity recovery required"
    // ile reddediyordu. Daha agir sonucu ise oturumlarin kaybolmasiydi;
    // yeniden baslatmadan sonra mevcut sohbetler cozulemezdi.
    vodozemacAccount,
    vodozemacSessions,
    vodozemacGroupSessions,
    vodozemacInboundGroupSessions,
  ];

  bool get isPristineForLegacyImport =>
      conversations.isEmpty &&
      messages.isEmpty &&
      contacts.isEmpty &&
      callLogs.isEmpty &&
      scheduledMessages.isEmpty &&
      scheduledMessageHistory.isEmpty &&
      exportLogs.isEmpty &&
      pendingTimerUpdates.isEmpty &&
      identities.isEmpty &&
      preKeys.isEmpty &&
      signedPreKeys.isEmpty &&
      sessions.isEmpty &&
      senderKeys.isEmpty &&
      pendingSignals.isEmpty &&
      vodozemacAccount.isEmpty &&
      vodozemacSessions.isEmpty &&
      vodozemacGroupSessions.isEmpty &&
      vodozemacInboundGroupSessions.isEmpty;

  factory _StorageSnapshot.empty({required EncryptedRecordStore? store}) =>
      _StorageSnapshot(
        conversations: {},
        messages: _MessageTable.detached(store),
        contacts: {},
        callLogs: {},
        scheduledMessages: {},
        scheduledMessageHistory: {},
        exportLogs: {},
        pendingTimerUpdates: {},
        identities: {},
        preKeys: {},
        signedPreKeys: {},
        sessions: {},
        senderKeys: {},
        cryptoState: {},
        pendingSignals: {},
        vodozemacAccount: {},
        vodozemacSessions: {},
        vodozemacGroupSessions: {},
        vodozemacInboundGroupSessions: {},
      );

  factory _StorageSnapshot.fromJson(
    Map<String, Object?> json, {
    required EncryptedRecordStore? store,
  }) {
    return _StorageSnapshot(
      conversations: _indexSnapshotRows(
        json['conversations'],
        ConversationEntity.fromJson,
        (e) => e.id,
      ),
      messages: _MessageTable.detached(
        store,
        _indexSnapshotRows(
          json['messages'],
          MessageEntity.fromJson,
          (e) => e.id,
        ),
      ),
      contacts: _indexSnapshotRows(
        json['contacts'],
        ContactEntity.fromJson,
        (e) => e.id,
      ),
      callLogs: _indexSnapshotRows(
        json['callLogs'],
        CallLogEntity.fromJson,
        (e) => e.id,
      ),
      scheduledMessages: _indexSnapshotRows(
        json['scheduledMessages'],
        ScheduledMessageEntity.fromJson,
        (e) => e.id,
      ),
      scheduledMessageHistory: _indexSnapshotRows(
        json['scheduledMessageHistory'],
        ScheduledMessageHistoryEntity.fromJson,
        (e) => e.id,
      ),
      exportLogs: _indexSnapshotRows(
        json['exportLogs'],
        ExportLogEntity.fromJson,
        (e) => e.id,
      ),
      pendingTimerUpdates: _indexSnapshotRows(
        json['pendingTimerUpdates'],
        PendingTimerUpdateEntity.fromJson,
        (e) => e.id,
      ),
      identities: _indexSnapshotRows(
        json['identities'],
        IdentityEntity.fromJson,
        (e) => e.addressName,
      ),
      preKeys: _indexSnapshotRows(
        json['preKeys'],
        PreKeyEntity.fromJson,
        (e) => e.id,
      ),
      signedPreKeys: _indexSnapshotRows(
        json['signedPreKeys'],
        SignedPreKeyEntity.fromJson,
        (e) => e.id,
      ),
      sessions: _indexSnapshotRows(
        json['sessions'],
        SessionEntity.fromJson,
        (e) => e.id,
      ),
      senderKeys: _indexSnapshotRows(
        json['senderKeys'],
        SenderKeyEntity.fromJson,
        (e) => e.key,
      ),
      cryptoState:
          (json['cryptoState'] as Map?)?.map(
            (key, value) => MapEntry(key.toString(), value.toString()),
          ) ??
          <String, String>{},
      pendingSignals: _indexSnapshotRows(
        json['pendingSignals'],
        PendingSignalEntity.fromJson,
        (entity) => entity.id,
      ),
      vodozemacAccount: _indexSnapshotRows(
        json['vodozemacAccount'],
        VodozemacAccountEntity.fromJson,
        (_) => VodozemacAccountEntity.singletonId,
      ),
      vodozemacSessions: _indexSnapshotRows(
        json['vodozemacSessions'],
        VodozemacSessionEntity.fromJson,
        (entity) => entity.key,
      ),
      vodozemacGroupSessions: _indexSnapshotRows(
        json['vodozemacGroupSessions'],
        VodozemacGroupSessionEntity.fromJson,
        (entity) => entity.groupId,
      ),
      vodozemacInboundGroupSessions: _indexSnapshotRows(
        json['vodozemacInboundGroupSessions'],
        VodozemacInboundGroupSessionEntity.fromJson,
        (entity) => entity.key,
      ),
    );
  }

  Map<String, Object?> toJson() => {
    'schema': 1,
    'conversations': conversations.values.map((e) => e.toJson()).toList(),
    'messages': messages.all().map((e) => e.toJson()).toList(),
    'contacts': contacts.values.map((e) => e.toJson()).toList(),
    'callLogs': callLogs.values.map((e) => e.toJson()).toList(),
    'scheduledMessages': scheduledMessages.values
        .map((e) => e.toJson())
        .toList(),
    'scheduledMessageHistory': scheduledMessageHistory.values
        .map((e) => e.toJson())
        .toList(),
    'exportLogs': exportLogs.values.map((e) => e.toJson()).toList(),
    'pendingTimerUpdates': pendingTimerUpdates.values
        .map((e) => e.toJson())
        .toList(),
    'identities': identities.values.map((e) => e.toJson()).toList(),
    'preKeys': preKeys.values.map((e) => e.toJson()).toList(),
    'signedPreKeys': signedPreKeys.values.map((e) => e.toJson()).toList(),
    'sessions': sessions.values.map((e) => e.toJson()).toList(),
    'senderKeys': senderKeys.values.map((e) => e.toJson()).toList(),
    'cryptoState': cryptoState,
    'pendingSignals': pendingSignals.values.map((e) => e.toJson()).toList(),
  };
}

Map<K, V> _indexSnapshotRows<K, V>(
  Object? rows,
  V Function(Map<String, Object?> json) decode,
  K Function(V entity) keyOf,
) {
  final result = <K, V>{};
  if (rows is List) {
    for (final row in rows.whereType<Map>()) {
      final entity = decode(row.cast<String, Object?>());
      result[keyOf(entity)] = entity;
    }
  }
  return result;
}
