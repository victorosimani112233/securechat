import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../auth/phone_privacy.dart';
import '../core/peer_display_name.dart';
import '../groups/private_group_control.dart';
import '../l10n/service_strings.dart';
import '../network/network_resilience.dart';
import '../platform/native_bridge.dart';
import '../services/session_store.dart';
import '../storage/secure_chat_database.dart';
import 'profile_name_sharing_service.dart';
import '../storage/storage_entities.dart';
import 'contact_discovery_api.dart';
import 'contact_index.dart';
import 'private_contact_discovery.dart';

export 'contact_discovery_api.dart';

class DeviceContact {
  const DeviceContact({
    required this.displayName,
    required this.phoneNumber,
    this.avatarUri,
  });

  final String displayName;
  final String phoneNumber;
  final String? avatarUri;

  bool get _hasName =>
      displayName.trim().isNotEmpty && displayName.trim() != phoneNumber.trim();

  // Two address-book entries can have the same normalized number. Pick the
  // same labelled entry even when the OS changes its enumeration order.
  bool _preferredTo(DeviceContact other) {
    if (_hasName != other._hasName) return _hasName;
    final order = compareContactNames(displayName, other.displayName);
    if (order != 0) return order < 0;
    return phoneNumber.compareTo(other.phoneNumber) < 0;
  }

  ContactEntity registeredContact(
    String userId,
    String phoneHash, {
    int? lastSeen,
  }) => ContactEntity(
    id: userId,
    phoneNumber: phoneNumber,
    phoneHash: phoneHash,
    displayName: displayName,
    isRegistered: true,
    avatarUri: avatarUri,
    lastSeen: lastSeen,
  );
}

abstract interface class DeviceContactsGateway {
  Future<bool> requestPermission();
  Future<List<DeviceContact>> getAllContacts();

  /// Sistemin kisi ekleme ekranini acar; acilamazsa `false`.
  Future<bool> openAddContact({required String phone, String name = ''});
}

class NativeDeviceContactsGateway implements DeviceContactsGateway {
  NativeDeviceContactsGateway({NativeBridge? bridge})
    : _bridge = bridge ?? const NativeBridge();

  final NativeBridge _bridge;

  @override
  Future<bool> requestPermission() => _bridge.requestContactsPermission();

  @override
  Future<bool> openAddContact({required String phone, String name = ''}) =>
      _bridge.addDeviceContact(phone: phone, name: name);

  @override
  Future<List<DeviceContact>> getAllContacts() async {
    final records = await _bridge.readContacts();
    final contacts = <DeviceContact>[];
    for (final record in records) {
      final phone = record['phoneNumber']?.toString().trim() ?? '';
      if (phone.isEmpty) continue;
      final name = record['displayName']?.toString().trim() ?? '';
      contacts.add(
        DeviceContact(
          displayName: name.isEmpty ? phone : name,
          phoneNumber: phone,
          avatarUri: record['avatarUri']?.toString(),
        ),
      );
    }
    return contacts;
  }
}

class ContactIdentity {
  const ContactIdentity({required this.displayName, required this.phoneNumber});

  final String displayName;
  final String phoneNumber;
}

/// Resolves an opaque signaling user ID exclusively from local device data.
///
/// The legacy Kotlin endpoint returned phone ciphertext encrypted with one
/// application-wide embedded key. A reverse-engineered client could recover
/// that key and decrypt every captured server row, so the Flutter privacy
/// protocol deliberately performs no UUID-to-phone lookup. Shared numbers are
/// stored locally only after an encrypted introduction passes directory checks.
class ContactIdentityResolver {
  ContactIdentityResolver({required SecureChatDatabase database})
    : _database = database;

  final SecureChatDatabase _database;

  Future<String> callDisplayName(String peerId, ServiceStrings strings) async {
    final conversation = await _database.conversations.getById(peerId);
    if (conversation != null && conversation.isGroup) {
      return conversation.peerName;
    }
    final contact = await _database.contacts.getById(peerId);
    final title = conversation?.peerName ?? '';
    return peerDisplayName(
      isOpaquePeerName(title, peerId: peerId)
          ? contact?.displayName ?? ''
          : title,
      peerId: peerId,
      phone: conversation?.peerPhone ?? contact?.phoneNumber ?? '',
      unknown: (await strings.load()).unknown_contact,
    );
  }

  Future<String?> deviceCallName(String userId) async {
    final contact = await _database.contacts.getById(userId);
    if (contact == null || !contact.isRegistered || contact.phoneHash.isEmpty) {
      return null;
    }
    return const NativeBridge().lookupDeviceContactName(
      contact.phoneNumber,
      userId,
    );
  }

  Future<ContactIdentity> resolve(String userId) async {
    final local = await _database.contacts.getById(userId);
    final conversation = await _database.conversations.getByPeerId(userId);
    return _resolveLocal(userId, local, conversation);
  }

  Future<Map<String, ContactIdentity>> resolveMany(
    Iterable<String> userIds,
  ) async {
    final ids = userIds.toSet();
    if (ids.isEmpty) return const {};
    final contacts = {
      for (final contact in await _database.contacts.getAllOnce())
        if (ids.contains(contact.id)) contact.id: contact,
    };
    final conversations = {
      for (final conversation in await _database.conversations.getByPeerIds(
        ids.toList(),
      ))
        if (!conversation.isGroup) conversation.peerId: conversation,
    };
    return {
      for (final id in ids)
        id: _resolveLocal(id, contacts[id], conversations[id]),
    };
  }

  static ContactIdentity _resolveLocal(
    String userId,
    ContactEntity? local,
    ConversationEntity? conversation,
  ) {
    // Birebir sohbetin basligi karsi tarafin paylastigi "~Ad" olabilir.
    // Ad yazilmamis (numarayla eklenmis) kiside grup uye etiketi de onu
    // gostersin; yoksa grupta numara gorunuyordu (QA 2026-10-14, T2'nin
    // grup tarafi).
    final directTitle = conversation == null || conversation.isGroup
        ? ''
        : conversation.peerName.trim();
    final hasDirectTitle =
        directTitle.isNotEmpty &&
        directTitle != userId &&
        directTitle != conversation?.peerPhone.trim() &&
        directTitle != local?.phoneNumber.trim();
    if (local != null && local.phoneNumber.isNotEmpty) {
      return ContactIdentity(
        displayName:
            hasDirectTitle && ProfileNameSharingService.isUnnamedContact(local)
            ? directTitle
            : local.displayName.isEmpty
            ? local.phoneNumber
            : local.displayName,
        phoneNumber: local.phoneNumber,
      );
    }
    if (conversation != null &&
        !conversation.isGroup &&
        conversation.peerPhone.isNotEmpty) {
      return ContactIdentity(
        displayName: local?.displayName.isNotEmpty == true
            ? local!.displayName
            : hasDirectTitle
            ? directTitle
            : conversation.peerPhone,
        phoneNumber: conversation.peerPhone,
      );
    }
    // Numara paylasilmamis olsa da birebir sohbetin "~Ad" basligi bilinir;
    // grupta "Bilinmeyen uye" yerine o gorunur (QA 2026-10-14).
    return ContactIdentity(
      displayName: local?.displayName.isNotEmpty == true
          ? local!.displayName
          : hasDirectTitle
          ? directTitle
          : userId,
      phoneNumber: local?.phoneNumber ?? '',
    );
  }

  Future<String> resolveDisplayName(String userId) async =>
      (await resolve(userId)).displayName;

  Future<String> resolvePhoneNumber(String userId) async =>
      (await resolve(userId)).phoneNumber;
}

/// Dizine gore kullanicinin girdigi kendi numarasi.
enum OwnPhoneStatus { matches, otherAccount, notRegistered }

class ContactService {
  ContactService({
    required DeviceContactsGateway deviceContacts,
    required ContactDiscoveryApi api,
    required SecureChatDatabase database,
    required SessionStore session,
    PrivateGroupControlSender? groupControls,
    OfflineMessageQueue? offlineQueue,
    Future<String?> Function()? refreshAccessToken,
    DateTime Function() now = DateTime.now,
  }) : _deviceContacts = deviceContacts,
       _api = api,
       _database = database,
       _session = session,
       _groupControls = groupControls,
       _offlineQueue = offlineQueue,
       _refreshAccessToken = refreshAccessToken,
       _now = now;

  /// Otomatik eslemenin en sik araligi. Rehber ekrani her acildiginda tum
  /// rehber listesi sunucudan yeniden indiriliyor ve her numara icin
  /// sunucuda RSA islemi yapiliyordu. Rehber degistiyse ya da kullanici
  /// elle yenilediyse aralik beklenmez.
  static const discoveryInterval = Duration(minutes: 10);

  final DeviceContactsGateway _deviceContacts;
  final ContactDiscoveryApi _api;
  final SecureChatDatabase _database;
  final SessionStore _session;
  final PrivateGroupControlSender? _groupControls;
  final OfflineMessageQueue? _offlineQueue;
  final Future<String?> Function()? _refreshAccessToken;
  final DateTime Function() _now;
  DateTime? _lastDiscoveryAt;
  Set<String> _lastDiscoveryHashes = const {};
  String? _lastDiscoveryUser;
  Future<void> _syncTail = Future.value();

  Stream<List<ContactEntity>> watchRegistered() =>
      _database.contacts.getRegistered();

  /// Kisi kaydi var mi (rehberden ya da numarayla elle eklenmis).
  Future<bool> isKnownContact(String userId) async =>
      await _database.contacts.getById(userId) != null;

  /// Grup uye secicisi icin: rehber kisileri + birebir sohbet karsi taraflari.
  Stream<List<ContactEntity>> watchGroupCandidates() =>
      _database.contacts.watchGroupCandidates();

  Future<bool> requestContactsPermission() =>
      _deviceContacts.requestPermission();

  /// Rehberde olmayan birini cihaz rehberine eklemek icin sistem ekranini
  /// acar. "~Ad" karsi tarafin kendi verdigi ad; rehbere isaretsiz onerilir.
  /// Kayit sistem ekraninda yapilir; donuste [importAndDiscover] kisiyi
  /// bilinir kilar.
  Future<bool> openAddToDeviceContacts({
    required String phone,
    String sharedName = '',
  }) {
    final number = phone.trim();
    if (number.isEmpty) return Future.value(false);
    var name = sharedName.trim();
    if (name.startsWith('~')) name = name.substring(1).trim();
    if (name == number) name = '';
    return _deviceContacts.openAddContact(phone: number, name: name);
  }

  /// Rehberde olup ELÇİM'de bulunmayan kisiler (davet listesi).
  ///
  /// Tamamen cihazda hesaplanir: sunucuya bir sey gitmez ve sonuc
  /// veritabanina yazilmaz. Kayitli kisiler rehber eslemesinin yerel
  /// sonucundan (telefon ozeti) ayiklanir; ayni numara bir kez listelenir.
  Future<List<DeviceContact>> loadInvitableContacts() async {
    if (!await _deviceContacts.requestPermission()) return const [];
    final byHash = await _readPhonebook();
    final registeredHashes = {
      for (final c in await _database.contacts.getAllOnce())
        if (c.isRegistered) c.phoneHash,
    };
    return [
      for (final e in byHash.entries)
        if (!registeredHashes.contains(e.key)) e.value,
    ]..sort((a, b) => compareContactNames(a.displayName, b.displayName));
  }

  Future<Map<String, DeviceContact>> _readPhonebook() async {
    final ownPhone = _session.phoneNumber;
    final own = ownPhone == null ? '' : normalizePhoneDigits(ownPhone);
    final contacts = await _deviceContacts.getAllContacts();
    final input = (own: own, contacts: contacts);
    if (contacts.length < 128) return _indexPhonebook(input);
    return compute(_indexPhonebook, input, debugLabel: 'contact-index');
  }

  static Future<Map<String, DeviceContact>> _indexPhonebook(
    ({String own, List<DeviceContact> contacts}) input,
  ) async {
    final byNumber = <String, DeviceContact>{};
    for (final contact in input.contacts) {
      final digits = normalizePhoneDigits(contact.phoneNumber);
      if (digits.length < 8 || digits == input.own) continue;
      final existing = byNumber[digits];
      if (existing == null || contact._preferredTo(existing)) {
        byNumber[digits] = contact;
      }
    }
    return {
      for (final entry in byNumber.entries)
        await hashPhoneNumber(entry.key): entry.value,
    };
  }

  /// Read the current address book before displaying cached automatic matches.
  /// A directory outage must not make a historical row visible again.
  Future<List<ContactEntity>> importAndDiscover({
    bool force = false,
    void Function(Map<String, DeviceContact>)? onPhonebookRead,
  }) => _enqueueSync(force: force, onPhonebookRead: onPhonebookRead);

  Future<void> prepareCallContacts() async {
    await _enqueueSync(onlyIfAlreadyPermitted: true);
  }

  Future<List<ContactEntity>> _enqueueSync({
    bool force = false,
    bool onlyIfAlreadyPermitted = false,
    void Function(Map<String, DeviceContact>)? onPhonebookRead,
  }) {
    final userId = _session.userId;
    final next = _syncTail.then(
      (_) => _syncPhonebook(
        userId,
        force,
        onlyIfAlreadyPermitted,
        onPhonebookRead,
      ),
    );
    _syncTail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<List<ContactEntity>> _syncPhonebook(
    String? userId,
    bool force,
    bool onlyIfAlreadyPermitted,
    void Function(Map<String, DeviceContact>)? onPhonebookRead,
  ) async {
    if (userId != _session.userId) {
      throw const PrivateDirectoryException('Directory account changed.');
    }
    if (onlyIfAlreadyPermitted) {
      if (userId == null || !_session.isLoggedIn) return const [];
      final last = _lastDiscoveryAt;
      if (last != null &&
          _lastDiscoveryUser == userId &&
          _now().difference(last) < discoveryInterval)
        return const [];
      final status = await const NativeBridge().getPermissionStatus();
      if (status['contacts'] != true) return const [];
    } else if (!await _deviceContacts.requestPermission()) {
      throw StateError('Rehber izni verilmedi');
    }
    final token = _session.accessToken;
    if (token == null || token.isEmpty || userId == null) {
      throw StateError('Contact discovery icin login gerekli');
    }
    final byHash = await _readPhonebook();
    if (_session.userId != userId) {
      throw const PrivateDirectoryException('Directory account changed.');
    }
    onPhonebookRead?.call(Map.unmodifiable(byHash));
    // Bir başka ekrandan ya da uygulama yeniden açıldığında başlayan eşleme de aynı süreye uyar.
    final retryKey = 'directory-sync-retry-until:$userId';
    final retryAt = int.tryParse(_database.cryptoState.getNow(retryKey) ?? '');
    final nowMs = _now().millisecondsSinceEpoch;
    if (retryAt != null && retryAt > nowMs) {
      throw PrivateDirectoryException(
        'Private directory rate limited.',
        statusCode: 429,
        retryAfter: Duration(milliseconds: retryAt - nowMs),
      );
    }
    final hashes = byHash.keys.toSet();
    final last = _lastDiscoveryAt;
    final reuse =
        !force &&
        last != null &&
        _lastDiscoveryUser == userId &&
        _now().difference(last) < discoveryInterval &&
        hashes.length == _lastDiscoveryHashes.length &&
        hashes.containsAll(_lastDiscoveryHashes);
    final List<RegisteredUserMatch> matches;
    if (reuse) {
      final cached = [
        for (final contact in await _database.contacts.getAllOnce())
          if (contact.isRegistered &&
              !contact.addedManually &&
              hashes.contains(contact.phoneHash))
            contact,
      ];
      if (cached.every((c) {
        final current = byHash[c.phoneHash]!;
        return current.displayName == c.displayName &&
            current.avatarUri == c.avatarUri &&
            current.phoneNumber == c.phoneNumber;
      }))
        return cached;
      matches = [
        for (final c in cached)
          RegisteredUserMatch(userId: c.id, phoneHash: c.phoneHash),
      ];
    } else {
      try {
        matches = await _discover(byHash.keys.toList(), token, userId);
      } on PrivateDirectoryException catch (error) {
        final delay = error.retryAfter;
        if (error.statusCode == 429 && delay != null) {
          await _database.cryptoState.put(
            retryKey,
            _now().add(delay).millisecondsSinceEpoch.toString(),
          );
        }
        rethrow;
      }
    }
    final registered = [
      for (final match in matches)
        if (match.userId != userId)
          if (byHash[match.phoneHash] case final contact?)
            contact.registeredContact(match.userId, match.phoneHash),
    ];
    await _database.contacts.reconcilePhonebook(
      registered,
      hashes,
      checkAccount: () {
        if (_session.userId != userId) {
          throw const PrivateDirectoryException('Directory account changed.');
        }
      },
    );
    if (!reuse) _lastDiscoveryAt = _now();
    _lastDiscoveryHashes = hashes;
    _lastDiscoveryUser = userId;
    return registered;
  }

  Future<ContactEntity?> resolvePhone(String input) async {
    final token = _session.accessToken;
    final userId = _session.userId;
    if (token == null || token.isEmpty) throw StateError('Login gerekli');
    final normalized = normalizePhoneDigits(input);
    final hash = await hashPhoneNumber(normalized);
    final match = (await _discover(
      [hash],
      token,
      userId,
    )).where((match) => match.phoneHash == hash).firstOrNull;
    if (match == null) return null;
    if (match.userId == _session.userId) return null;
    final known = await _database.contacts.getById(match.userId);
    if (known != null && !known.addedManually) {
      // Rehber kaydi (adiyla) zaten var; numarayla ezilmez.
      await ensureConversation(known);
      return known;
    }
    final contact = ContactEntity(
      id: match.userId,
      phoneNumber: '+$normalized',
      phoneHash: hash,
      displayName: '+$normalized',
      isRegistered: true,
      addedManually: true,
    );
    await _database.contacts.insert(contact);
    await ensureConversation(contact);
    return contact;
  }

  /// Kurtarmadan sonra yeniden girilen kendi numaranin dizinde bu hesaba
  /// kayitli olup olmadigini okur. Dizine yazmaz: yanlis yazilan bir numara
  /// hesabin dizin kaydini degistirmemeli (QA 2026-10-13 O5).
  Future<OwnPhoneStatus> ownPhoneStatus(String input) async {
    final token = _session.accessToken;
    final userId = _session.userId;
    if (token == null || token.isEmpty || userId == null) {
      throw StateError('Login gerekli');
    }
    final hash = await hashPhoneNumber(input);
    final matches = await _withDirectoryAuthorization(
      token,
      userId,
      (access) => _api.checkUsers([hash], access),
    );
    final owner = matches.where((m) => m.phoneHash == hash).firstOrNull;
    if (owner == null) return OwnPhoneStatus.notRegistered;
    return owner.userId == userId
        ? OwnPhoneStatus.matches
        : OwnPhoneStatus.otherAccount;
  }

  Future<ConversationEntity> ensureConversation(ContactEntity contact) async {
    final existing = await _database.conversations.getByPeerId(contact.id);
    // Yalniz numarayla eklenen kiside karsi tarafin paylastigi "~Ad"
    // numaradan once gelir (QA 2026-10-13 T2).
    final title = ProfileNameSharingService.isUnnamedContact(contact)
        ? await ProfileNameSharingService.storedLabel(_database, contact.id) ??
              contact.displayName
        : contact.displayName;
    if (existing != null) {
      if (!existing.isGroup) {
        await _database.conversations.updatePeerIdentity(
          existing.id,
          title,
          contact.phoneNumber,
        );
        return (await _database.conversations.getById(existing.id))!;
      }
      return existing;
    }
    final conversation = ConversationEntity(
      id: contact.id,
      peerId: contact.id,
      peerName: title,
      peerPhone: contact.phoneNumber,
    );
    await _database.conversations.insert(conversation);
    return conversation;
  }

  Future<List<RegisteredUserMatch>> _discover(
    List<String> hashes,
    String accessToken,
    String? userId,
  ) async {
    final ownPhone = _session.phoneNumber;
    final ownHash = ownPhone == null || ownPhone.isEmpty
        ? null
        : await hashPhoneNumber(ownPhone);
    return _withDirectoryAuthorization(
      accessToken,
      userId,
      (access) => _api.checkUsers(
        hashes,
        access,
        ownPhoneHash: ownHash,
        ownUserId: userId,
      ),
    );
  }

  Future<List<RegisteredUserMatch>> _withDirectoryAuthorization(
    String access,
    String? userId,
    Future<List<RegisteredUserMatch>> Function(String) lookup,
  ) async {
    if (_session.userId != userId) {
      throw const PrivateDirectoryException('Directory account changed.');
    }
    List<RegisteredUserMatch> matches;
    try {
      matches = await lookup(access);
    } on PrivateDirectoryException catch (error) {
      if (error.statusCode != 401 || _session.userId != userId) rethrow;
      final refreshed = _session.accessToken != access
          ? _session.accessToken
          : await _refreshAccessToken?.call();
      if (_session.userId != userId ||
          refreshed == null ||
          refreshed.isEmpty ||
          refreshed == access) {
        rethrow;
      }
      matches = await lookup(refreshed);
    }
    if (_session.userId != userId) {
      throw const PrivateDirectoryException('Directory account changed.');
    }
    return matches;
  }

  /// Grubu kurar ve her uyeye sifreli davet hazirlar.
  ///
  /// Anahtarina ulasilamayan uye (hesabi silinmis, uygulamayi guncel
  /// surumle hic acmamis vb.) artik butun grubu dusurmez: o uye atlanir,
  /// grup kalanlarla kurulur ve atlananlar [onUnreachable] ile bildirilir.
  /// Hicbir uyeye ulasilamazsa [GroupMembersUnreachableException] firlatilir.
  Future<ConversationEntity> createGroup(
    String name,
    List<ContactEntity> members, {
    void Function(List<ContactEntity> skipped)? onUnreachable,
  }) async {
    if (members.isEmpty) throw ArgumentError('En az bir uye secin');
    final senderId = _session.userId;
    final controls = _groupControls;
    final queue = _offlineQueue;
    if (senderId == null || controls == null || queue == null) {
      throw StateError('Authenticated group delivery is unavailable');
    }
    final id = _newPrivateGroupId();
    final groupName = name.trim().isEmpty ? 'Yeni Grup' : name.trim();
    final byId = {for (final member in members) member.id: member}
      ..remove(senderId);
    if (byId.isEmpty || groupName.length > 256) {
      throw ArgumentError('Invalid group name or members');
    }
    final now = DateTime.now();
    final unreachable = <String>{};
    var pending = await _prepareGroupInvites(
      controls: controls,
      senderId: senderId,
      groupId: id,
      groupName: groupName,
      recipients: byId.keys.toList(growable: false),
      now: now,
      onRecipientUnavailable: (recipientId, error) {
        unreachable.add(recipientId);
        debugPrint(
          'GROUP-CREATE member_unreachable '
          'error=${error.runtimeType}: ${_diagnostic(error)}',
        );
      },
    );
    if (unreachable.isNotEmpty) {
      final reachable = byId.keys
          .where((memberId) => !unreachable.contains(memberId))
          .toList(growable: false);
      if (reachable.isEmpty) {
        throw GroupMembersUnreachableException([
          for (final memberId in unreachable) byId[memberId]!,
        ]);
      }
      // Ilk turdaki davetler atlanan uyeyi de listeliyordu; uye listesi
      // kalanlarla yeniden sifrelenir. Bu turda hata yine butun islemi durdurur.
      pending = await _prepareGroupInvites(
        controls: controls,
        senderId: senderId,
        groupId: id,
        groupName: groupName,
        recipients: reachable,
        now: now,
      );
    }
    final group = ConversationEntity(
      id: id,
      peerId: id,
      peerName: groupName,
      peerPhone: '',
      isGroup: true,
      groupMembers: [
        senderId,
        ...byId.keys.where((memberId) => !unreachable.contains(memberId)),
      ].join(','),
      groupAdmins: senderId,
    );
    await _database.conversations.insertWithPendingSignals(group, pending);
    await queue.flushEnqueuedSignals();
    if (unreachable.isNotEmpty) {
      onUnreachable?.call([
        for (final memberId in unreachable) byId[memberId]!,
      ]);
    }
    return group;
  }

  // Prepare every encrypted invitation before committing the group. A failed
  // prekey lookup must not leave a local-only or partially invited group.
  Future<List<PendingSignalEntity>> _prepareGroupInvites({
    required PrivateGroupControlSender controls,
    required String senderId,
    required String groupId,
    required String groupName,
    required List<String> recipients,
    required DateTime now,
    void Function(String recipientId, Object error)? onRecipientUnavailable,
  }) async {
    final pending = <PendingSignalEntity>[];
    await controls.send(
      senderId: senderId,
      groupId: groupId,
      groupName: groupName,
      memberIds: [senderId, ...recipients],
      recipients: recipients,
      action: 'CREATE',
      isInvitation: true,
      timestamp: now,
      onRecipientUnavailable: onRecipientUnavailable,
      sendSignal: (signal) async {
        pending.add(
          PendingSignalEntity(
            id: '$groupId-invite-${pending.length}',
            encodedSignal: signal.encode(),
            createdAt: now.millisecondsSinceEpoch,
          ),
        );
        return true;
      },
    );
    return pending;
  }
}

/// Secilen uyelerin hicbirine sifreli davet hazirlanamadi.
class GroupMembersUnreachableException implements Exception {
  const GroupMembersUnreachableException(this.members);

  final List<ContactEntity> members;

  @override
  String toString() =>
      'GroupMembersUnreachableException(${members.length} member)';
}

/// Hata mesajini loga yazilabilir uzunlukta tutar.
String _diagnostic(Object error) {
  final text = error.toString().replaceAll('\n', ' ');
  return text.length <= 160 ? text : '${text.substring(0, 160)}...';
}

String _newPrivateGroupId() {
  final random = Random.secure();
  final bytes = List<int>.generate(24, (_) => random.nextInt(256));
  return 'group-${base64UrlEncode(bytes).replaceAll('=', '')}';
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
