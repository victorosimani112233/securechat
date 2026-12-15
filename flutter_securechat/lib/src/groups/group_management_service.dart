import 'dart:convert';
import 'dart:typed_data';

import '../contacts/contact_service.dart';
import '../services/crypto_service.dart';
import '../services/session_store.dart';
import '../services/signaling_service.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart';
import 'group_removals.dart';
import 'group_invite.dart';
import 'private_group_control.dart';

class GroupManagementException implements Exception {
  const GroupManagementException(this.message);
  final String message;
  @override
  String toString() => message;
}

class GroupLeaveDeliveryException implements Exception {
  const GroupLeaveDeliveryException();
}

class GroupManagementService {
  GroupManagementService({
    required SecureChatDatabase database,
    required SessionStore session,
    required SignalingService signaling,
    required CryptoService crypto,
  }) : _database = database,
       _session = session,
       _signaling = signaling,
       _crypto = crypto,
       _controls = PrivateGroupControlSender(
         crypto: crypto,
         signaling: signaling,
       );

  static const maximumMembers = 256;
  final SecureChatDatabase _database;
  final SessionStore _session;
  final SignalingService _signaling;
  final CryptoService _crypto;
  final PrivateGroupControlSender _controls;
  final _leaving = <String, Future<void>>{};

  Stream<ConversationEntity?> watchGroup(String groupId) =>
      _database.conversations.observeById(groupId);

  Stream<List<ContactEntity>> watchContacts() => _database.contacts.getAll();

  Stream<Map<String, ContactIdentity>> watchMemberIdentities(String groupId) {
    final resolver = ContactIdentityResolver(database: _database);
    // Database watchers also emit on local contact/verified-phone updates.
    return watchGroup(
      groupId,
    ).asyncMap((group) => resolver.resolveMany(_split(group?.groupMembers)));
  }

  bool isLocalAdmin(ConversationEntity group) {
    if (!isLocalMember(group)) return false;
    final members = _split(group.groupMembers);
    final admins = _split(group.groupAdmins);
    final effective = admins.isEmpty && members.isNotEmpty
        ? <String>[members.first]
        : admins;
    return _session.userId != null && effective.contains(_session.userId);
  }

  String? get localUserId => _session.userId;

  bool isLocalMember(ConversationEntity group) =>
      _session.userId != null &&
      _split(group.groupMembers).contains(_session.userId);

  Future<void> setMuted(String groupId, bool muted) =>
      _database.conversations.updateMuted(groupId, muted);

  Future<void> setLocked(String groupId, bool locked) =>
      _database.conversations.updateLocked(groupId, locked);

  Future<GroupInvite> issueInvite(String id) async {
    final state = await _adminState(id);
    final invite = GroupInvite.create(state.userId);
    final until = DateTime.now().add(const Duration(hours: 24));
    await _database.cryptoState.put(
      'group-invite:${invite.token}',
      jsonEncode({
        'group': id,
        'issuer': state.userId,
        'until': until.millisecondsSinceEpoch,
      }),
    );
    return invite;
  }

  Future<ConversationEntity?> invitedGroup(String token) async {
    final key = 'group-invite:$token';
    final raw = await _database.cryptoState.get(key);
    if (raw == null) return null;
    final entry = jsonDecode(raw) as Map;
    if (entry['issuer'] != localUserId) return null;
    if ((entry['until'] as int) <= DateTime.now().millisecondsSinceEpoch) {
      await _database.cryptoState.delete(key);
      return null;
    }
    final group = await _database.conversations.getById(
      entry['group'] as String,
    );
    if (group == null || !group.isGroup || !isLocalAdmin(group)) return null;
    return group;
  }

  Future<void> approveInvite(
    String token,
    String messageId,
    String applicant,
  ) async {
    final message = await _database.messages.getById(messageId);
    final group = await invitedGroup(token);
    if (group == null ||
        message == null ||
        message.isOutgoing ||
        message.isViewOnce ||
        message.senderId != applicant ||
        message.conversationId != applicant ||
        GroupInvite.requestToken(message.content) != token ||
        (message.expiresAt != null &&
            message.expiresAt! <= DateTime.now().millisecondsSinceEpoch)) {
      throw const GroupManagementException('Invalid invitation');
    }
    await addMembers(group.id, [applicant]);
  }

  Future<void> addMembers(String groupId, Iterable<String> newMemberIds) async {
    final state = await _adminState(groupId);
    final additions = newMemberIds
        .where((id) => id.isNotEmpty && !state.members.contains(id))
        .toSet();
    if (additions.isEmpty) {
      throw const GroupManagementException('Eklenecek yeni üye yok.');
    }
    if (state.members.length + additions.length > maximumMembers) {
      throw const GroupManagementException('Grup üye limiti doldu (256).');
    }
    final updated = [...state.members, ...additions];
    await _database.conversations.updateGroupMembers(
      groupId,
      updated.join(','),
    );
    final removals = GroupRemovals(_database.cryptoState);
    for (final member in additions) {
      await removals.clear(groupId, member);
    }
    for (final newMember in additions) {
      // A new member has no local group record yet, so bootstrap it with an
      // authenticated private CREATE envelope. Existing members receive the
      // narrower ADD event for their local audit/system-message history.
      await _controls.send(
        senderId: state.userId,
        groupId: state.group.id,
        groupName: state.group.peerName,
        memberIds: updated,
        recipients: [newMember],
        action: 'CREATE',
        isInvitation: true,
        description: state.group.groupDescription,
        photo: state.group.groupPhoto,
      );
      if (state.group.isReadOnly) {
        await _fanout(
          state.group,
          [newMember],
          action: 'SET_READ_ONLY',
          targetMemberId: 'true',
          advertisedMembers: updated,
        );
      }
      await _fanout(
        state.group,
        state.members,
        action: 'ADD_MEMBER',
        targetMemberId: newMember,
        advertisedMembers: updated,
      );
    }
  }

  Future<void> removeMember(String groupId, String memberId) async {
    final state = await _adminState(groupId);
    if (memberId == state.userId) {
      throw const GroupManagementException(
        'Kendinizi yönetici işlemiyle çıkaramazsınız.',
      );
    }
    if (!state.members.contains(memberId)) {
      throw const GroupManagementException('Kullanıcı grup üyesi değil.');
    }
    final updated = state.members.where((id) => id != memberId).toList();
    await _database.conversations.updateGroupMembers(
      groupId,
      updated.join(','),
    );
    if (state.admins.contains(memberId)) {
      await _database.conversations.updateGroupAdmins(
        groupId,
        state.admins.where((id) => id != memberId).join(','),
      );
    }
    await GroupRemovals(_database.cryptoState).record(groupId, memberId);
    // Cikarilan uye eski anahtarla yeni mesajlari cozemesin: sonraki mesaj
    // yeni oturumla gider ve anahtar yalniz kalan uyelere dagitilir.
    if (_crypto case final GroupCryptoService group) {
      await group.resetLocalSenderKey(groupId, state.userId);
    }
    await _fanout(
      state.group,
      {...updated, memberId},
      action: 'REMOVE_MEMBER',
      targetMemberId: memberId,
      advertisedMembers: updated,
    );
  }

  Future<void> promoteToAdmin(String groupId, String memberId) async {
    final state = await _adminState(groupId);
    if (!state.members.contains(memberId)) {
      throw const GroupManagementException('Kullanıcı grup üyesi değil.');
    }
    if (state.admins.contains(memberId)) {
      throw const GroupManagementException('Kullanıcı zaten yönetici.');
    }
    await _database.conversations.updateGroupAdmins(
      groupId,
      [...state.admins, memberId].join(','),
    );
    await _fanout(
      state.group,
      state.members,
      action: 'UPDATE_ADMIN',
      targetMemberId: memberId,
    );
  }

  Future<void> updateName(String groupId, String newName) async {
    final state = await _adminState(groupId);
    final clean = newName.trim();
    if (clean.isEmpty) {
      throw const GroupManagementException('Grup adı boş olamaz.');
    }
    if (clean == state.group.peerName) {
      throw const GroupManagementException('Grup adı zaten bu.');
    }
    await _database.conversations.updatePeerName(groupId, clean);
    await _fanout(
      state.group.copyWith(peerName: clean),
      state.members,
      action: 'UPDATE_NAME',
    );
  }

  /// Bos metin aciklamayi kaldirir.
  Future<void> updateDescription(String groupId, String description) async {
    final state = await _adminState(groupId);
    final clean = description.trim();
    if (clean.length > maxGroupDescriptionLength) {
      throw const GroupManagementException('Grup açıklaması çok uzun.');
    }
    if (clean == (state.group.groupDescription ?? '')) return;
    await _database.conversations.updateGroupDescription(
      groupId,
      clean.isEmpty ? null : clean,
    );
    await _fanout(
      state.group,
      state.members,
      action: 'UPDATE_DESCRIPTION',
      description: clean,
    );
  }

  /// [photo] null ise fotograf kaldirilir.
  Future<void> updatePhoto(String groupId, Uint8List? photo) async {
    final state = await _adminState(groupId);
    if (photo != null && !isAcceptedGroupPhoto(photo)) {
      throw const GroupManagementException(
        'Fotoğraf çok büyük ya da desteklenmiyor.',
      );
    }
    final encoded = photo == null ? null : base64.encode(photo);
    if (encoded == state.group.groupPhoto) return;
    await _database.conversations.updateGroupPhoto(groupId, encoded);
    await _fanout(
      state.group,
      state.members,
      action: 'UPDATE_PHOTO',
      photo: encoded ?? '',
    );
  }

  Future<void> setReadOnly(String groupId, bool enabled) async {
    final state = await _adminState(groupId);
    await _database.conversations.updateReadOnly(groupId, enabled);
    await _fanout(
      state.group,
      state.members,
      action: 'SET_READ_ONLY',
      targetMemberId: enabled.toString(),
    );
  }

  Future<void> leaveGroup(String groupId) => _leaving.putIfAbsent(
    groupId,
    () => _leaveGroup(groupId).whenComplete(() {
      _leaving.remove(groupId);
    }),
  );

  Future<void> _leaveGroup(String groupId) async {
    final userId = _session.userId;
    final group = await _group(groupId);
    if (userId == null) {
      throw const GroupManagementException('Kullanıcı giriş yapmamış.');
    }
    if (!isLocalMember(group)) return;
    final remaining = _split(
      group.groupMembers,
    ).where((id) => id != userId).toList();
    if (remaining.isNotEmpty &&
        !await _signaling.ensureConnected(
          timeout: const Duration(seconds: 8),
        )) {
      throw const GroupLeaveDeliveryException();
    }
    await _controls.send(
      senderId: userId,
      groupId: group.id,
      groupName: group.peerName,
      memberIds: remaining,
      recipients: remaining,
      action: 'LEAVE_GROUP',
      sendSignal: (signal) async {
        if (await _signaling.send(signal)) return true;
        // Reuse the encrypted envelope if the socket drops during fanout.
        if (!await _signaling.ensureConnected(
              timeout: const Duration(seconds: 3),
            ) ||
            !await _signaling.send(signal)) {
          throw const GroupLeaveDeliveryException();
        }
        return true;
      },
    );
    await _database.conversations.completeLocalGroupLeave(groupId, userId);
  }

  Future<_AdminState> _adminState(String groupId) async {
    final userId = _session.userId;
    if (userId == null) {
      throw const GroupManagementException('Kullanıcı giriş yapmamış.');
    }
    final group = await _group(groupId);
    final members = _split(group.groupMembers);
    final storedAdmins = _split(group.groupAdmins);
    final admins = storedAdmins.isEmpty && members.isNotEmpty
        ? <String>[members.first]
        : storedAdmins;
    if (!members.contains(userId) || !admins.contains(userId)) {
      throw const GroupManagementException(
        'Bu işlem yalnızca grup yöneticilerine açık.',
      );
    }
    return _AdminState(
      userId: userId,
      group: group,
      members: members,
      admins: admins,
    );
  }

  Future<ConversationEntity> _group(String groupId) async {
    final group = await _database.conversations.getById(groupId);
    if (group == null || !group.isGroup) {
      throw const GroupManagementException('Grup bulunamadı.');
    }
    return group;
  }

  Future<void> _fanout(
    ConversationEntity group,
    Iterable<String> recipients, {
    required String action,
    String? targetMemberId,
    List<String>? advertisedMembers,
    String? description,
    String? photo,
  }) async {
    final userId = _session.userId!;
    await _controls.send(
      senderId: userId,
      groupId: group.id,
      groupName: group.peerName,
      memberIds: advertisedMembers ?? _split(group.groupMembers),
      recipients: recipients,
      action: action,
      targetMemberId: targetMemberId,
      description: description,
      photo: photo,
    );
  }

  static List<String> _split(String? value) =>
      value?.split(',').where((id) => id.isNotEmpty).toList() ?? const [];
}

class _AdminState {
  const _AdminState({
    required this.userId,
    required this.group,
    required this.members,
    required this.admins,
  });
  final String userId;
  final ConversationEntity group;
  final List<String> members;
  final List<String> admins;
}
