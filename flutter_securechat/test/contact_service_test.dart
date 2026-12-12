import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_securechat/src/auth/phone_privacy.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/groups/private_group_control.dart';
import 'package:flutter_securechat/src/network/network_resilience.dart';
import 'package:flutter_securechat/src/platform/native_bridge.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/contacts/contact_service.dart';
import 'package:flutter_securechat/src/contacts/private_contact_discovery.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'large phonebook indexing preserves canonical hashes, duplicate names and self exclusion',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final contacts = [
        for (var i = 0; i < 256; i++)
          DeviceContact(
            displayName: 'Kişi $i',
            phoneNumber: '+90532${i.toString().padLeft(7, '0')}',
          ),
        const DeviceContact(displayName: 'Ada', phoneNumber: '05320000001'),
      ];
      final service = ContactService(
        deviceContacts: _FakeGateway(contacts),
        api: _FakeDiscoveryApi(const []),
        database: fixture.database,
        session: SessionStore(
          userId: 'me',
          accessToken: 'access',
          phoneNumber: '05320000000',
        ),
      );
      Map<String, DeviceContact>? indexed;
      await service.importAndDiscover(
        onPhonebookRead: (value) => indexed = value,
      );
      expect(indexed, hasLength(255));
      expect(
        indexed!.containsKey(await hashPhoneNumber(contacts.first.phoneNumber)),
        isFalse,
      );
      expect(
        indexed![await hashPhoneNumber('+90 532 000 00 01')]?.displayName,
        'Ada',
      );
    },
  );

  test(
    'foreground call contact discovery never prompts and coalesces after a grant',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      var granted = false;
      const channel = MethodChannel('com.securechat/native');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getPermissionStatus');
        return {'contacts': granted};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final hash = await hashPhoneNumber('05551234567');
      final api = _FakeDiscoveryApi([
        RegisteredUserMatch(userId: 'caller', phoneHash: hash),
      ]);
      final service = ContactService(
        deviceContacts: _FakeGateway(const [
          DeviceContact(displayName: 'Osman', phoneNumber: '05551234567'),
        ], permitted: false), // A prompt would deny the request.
        api: api,
        database: fixture.database,
        session: SessionStore(userId: 'me', accessToken: 'access'),
      );
      await service.prepareCallContacts();
      expect(api.receivedTokens, isEmpty);
      granted = true;
      await Future.wait([
        service.prepareCallContacts(),
        service.prepareCallContacts(),
      ]);
      expect(api.receivedTokens, hasLength(1));
      expect(
        (await fixture.database.contacts.getById('caller'))?.displayName,
        'Osman',
      );
    },
  );

  test(
    'phone-only native contacts match locally and prefer a saved name',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final first = await hashPhoneNumber('05551234567');
      final second = await hashPhoneNumber('05320000000');
      final api = _FakeDiscoveryApi([
        RegisteredUserMatch(userId: 'unnamed', phoneHash: first),
        RegisteredUserMatch(userId: 'named', phoneHash: second),
      ]);
      final service = ContactService(
        deviceContacts: NativeDeviceContactsGateway(bridge: _PhonebookBridge()),
        api: api,
        database: fixture.database,
        session: SessionStore(userId: 'me', accessToken: 'access'),
      );

      final matches = await service.importAndDiscover();
      expect(api.receivedHashes, unorderedEquals([first, second]));
      expect(
        {for (final c in matches) c.id: c.displayName},
        {'unnamed': '0555 123 45 67', 'named': 'Ada'},
      );
      expect(await fixture.database.contacts.getRegisteredCount(), 2);
    },
  );

  test(
    'queued and forced syncs respect the account retry deadline but reread the phonebook',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final hash = await hashPhoneNumber('05551234567');
      final api =
          _FakeDiscoveryApi([
              RegisteredUserMatch(userId: 'alice', phoneHash: hash),
            ])
            ..errorOnce = const PrivateDirectoryException(
              'slow down',
              statusCode: 429,
              retryAfter: Duration(seconds: 10),
            );
      var now = DateTime.utc(2026, 1, 1);
      final session = SessionStore(userId: 'me', accessToken: 'access');
      ContactService createService() => ContactService(
        deviceContacts: _FakeGateway(const [
          DeviceContact(displayName: 'Alice', phoneNumber: '05551234567'),
        ]),
        api: api,
        database: fixture.database,
        session: session,
        now: () => now,
      );
      var service = createService();
      var localReads = 0;
      Future<List<ContactEntity>> sync() => service.importAndDiscover(
        force: true,
        onPhonebookRead: (_) => localReads++,
      );
      Matcher limited(int seconds) => throwsA(
        isA<PrivateDirectoryException>()
            .having((e) => e.statusCode, 'status', 429)
            .having(
              (e) => e.retryAfter,
              'remaining',
              Duration(seconds: seconds),
            ),
      );

      await Future.wait([
        expectLater(sync(), limited(10)),
        expectLater(sync(), limited(10)),
      ]);
      session.userId = 'other';
      expect((await sync()).single.id, 'alice');
      session.userId = 'me';
      service = createService();
      now = now.add(const Duration(seconds: 6));
      await expectLater(sync(), limited(4));
      expect(api.receivedTokens, hasLength(2));
      now = now.add(const Duration(seconds: 4));
      expect((await sync()).single.id, 'alice');
      expect(localReads, 5);
      expect(api.receivedTokens, hasLength(3));
    },
  );

  test('local contact boundary persists private-directory matches', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    final aliceHash = await hashPhoneNumber('05551234567');
    final api = _FakeDiscoveryApi([
      RegisteredUserMatch(userId: 'alice-id', phoneHash: aliceHash),
    ]);
    final service = ContactService(
      deviceContacts: _FakeGateway(const [
        DeviceContact(displayName: 'Alice', phoneNumber: '0555 123 45 67'),
        DeviceContact(displayName: 'Bob', phoneNumber: '0532 000 00 00'),
      ]),
      api: api,
      database: fixture.database,
      session: SessionStore(userId: 'me', accessToken: 'access'),
    );

    final result = await service.importAndDiscover();

    expect(result.single.id, 'alice-id');
    expect(api.receivedHashes, hasLength(2));
    expect(api.receivedHashes.join(), isNot(contains('05551234567')));
    expect(await fixture.database.contacts.getRegisteredCount(), 1);
  });

  test('directory retries an unauthorized lookup with a fresh token', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    final hash = await hashPhoneNumber('05551234567');
    final api = _FakeDiscoveryApi([
      RegisteredUserMatch(userId: 'alice-id', phoneHash: hash),
    ], expiredToken: 'expired');
    final session = SessionStore(userId: 'me', accessToken: 'expired');
    final service = ContactService(
      deviceContacts: _FakeGateway(const [
        DeviceContact(displayName: 'Alice', phoneNumber: '0555 123 45 67'),
      ]),
      api: api,
      database: fixture.database,
      session: session,
      refreshAccessToken: () async => session.accessToken = 'fresh',
    );

    expect((await service.importAndDiscover()).single.id, 'alice-id');
    expect(api.receivedTokens, ['expired', 'fresh']);
  });

  // QA 2026-10-13 O5: kurtarmadan sonra girilen numara yalniz okunur;
  // checkUsers ownPhoneHash almadigi icin dizin kaydi degismez.
  test(
    'invite list keeps only device contacts that are not on ELÇİM',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      await fixture.database.contacts.insert(
        ContactEntity(
          id: 'peer-ayse',
          phoneNumber: '+90 532 000 00 01',
          phoneHash: await hashPhoneNumber('+90 532 000 00 01'),
          displayName: 'Ayse',
          isRegistered: true,
        ),
      );
      final service = ContactService(
        deviceContacts: _FakeGateway(const [
          DeviceContact(displayName: 'Ayse', phoneNumber: '0532 000 00 01'),
          DeviceContact(
            displayName: 'zeynep',
            phoneNumber: '+90 533 111 22 33',
          ),
          DeviceContact(displayName: 'Zeynep is', phoneNumber: '+905331112233'),
          DeviceContact(displayName: 'Ben', phoneNumber: '+90 555 000 00 09'),
          DeviceContact(displayName: 'Kisa', phoneNumber: '112'),
          DeviceContact(displayName: 'Ali', phoneNumber: '+90 544 222 33 44'),
        ]),
        api: _FakeDiscoveryApi(const []),
        database: fixture.database,
        session: SessionStore(
          userId: 'me',
          accessToken: 'access',
          phoneNumber: '+90 555 000 00 09',
        ),
      );

      final invitable = await service.loadInvitableContacts();

      // Kayitli kisi, kendi numaram, kisa servis numarasi ve ayni numaranin
      // ikinci kaydi listelenmez; sira ada gore.
      expect(invitable.map((contact) => contact.displayName), [
        'Ali',
        'zeynep',
      ]);
    },
  );

  test('invite list is empty without contacts permission', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    final service = ContactService(
      deviceContacts: _FakeGateway(const [
        DeviceContact(displayName: 'Ali', phoneNumber: '+90 544 222 33 44'),
      ], permitted: false),
      api: _FakeDiscoveryApi(const []),
      database: fixture.database,
      session: SessionStore(userId: 'me', accessToken: 'access'),
    );

    expect(await service.loadInvitableContacts(), isEmpty);
  });

  test('own phone status reads the directory without claiming it', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    final mine = await hashPhoneNumber('+905551234567');
    final theirs = await hashPhoneNumber('+905320000000');
    final api = _FakeDiscoveryApi([
      RegisteredUserMatch(userId: 'me', phoneHash: mine),
      RegisteredUserMatch(userId: 'other', phoneHash: theirs),
    ]);
    final service = ContactService(
      deviceContacts: _FakeGateway(const []),
      api: api,
      database: fixture.database,
      session: SessionStore(userId: 'me', accessToken: 'access'),
    );

    expect(
      await service.ownPhoneStatus('+905551234567'),
      OwnPhoneStatus.matches,
    );
    expect(api.receivedHashes, [mine]);
    expect(api.receivedOwnHash, isNull);
    expect(
      await service.ownPhoneStatus('+905320000000'),
      OwnPhoneStatus.otherAccount,
    );
    expect(
      await service.ownPhoneStatus('+905449999999'),
      OwnPhoneStatus.notRegistered,
    );
  });

  test(
    'contact sync drops a contact whose number left ELÇİM or moved to a new account',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final leftHash = await hashPhoneNumber('+90 533 000 00 01');
      final movedHash = await hashPhoneNumber('+90 533 000 00 02');
      for (final (id, hash) in [
        ('left-old', leftHash),
        ('moved-old', movedHash),
      ]) {
        await fixture.database.contacts.insert(
          ContactEntity(
            id: id,
            phoneNumber: '+90',
            phoneHash: hash,
            displayName: id,
            isRegistered: true,
          ),
        );
      }
      final service = ContactService(
        deviceContacts: _FakeGateway(const [
          DeviceContact(
            displayName: 'Ayrilan',
            phoneNumber: '+90 533 000 00 01',
          ),
          DeviceContact(
            displayName: 'Tasinan',
            phoneNumber: '+90 533 000 00 02',
          ),
        ]),
        api: _FakeDiscoveryApi([
          RegisteredUserMatch(userId: 'moved-new', phoneHash: movedHash),
        ]),
        database: fixture.database,
        session: SessionStore(userId: 'me', accessToken: 'access'),
      );

      final published = <Set<String>>[];
      final subscription = service.watchRegistered().listen(
        (rows) => published.add(rows.map((c) => c.id).toSet()),
      );
      addTearDown(subscription.cancel);
      await service.importAndDiscover();
      await Future<void>.delayed(Duration.zero);
      expect(published.last, {'moved-new'});
      expect(
        published.any(
          (ids) => ids.contains('moved-old') && ids.contains('moved-new'),
        ),
        isFalse,
      );

      expect(await fixture.database.contacts.getById('left-old'), isNull);
      expect(await fixture.database.contacts.getById('moved-old'), isNull);
      expect(
        (await fixture.database.contacts.getById('moved-new'))?.displayName,
        'Tasinan',
      );
      // Ayrilan kisi davet listesine duser.
      expect(
        (await service.loadInvitableContacts()).map((c) => c.displayName),
        ['Ayrilan'],
      );
    },
  );

  test(
    'automatic sync is skipped until the interval or phonebook changes',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final aliceHash = await hashPhoneNumber('05551234567');
      final api = _CountingDiscoveryApi([
        RegisteredUserMatch(userId: 'alice-id', phoneHash: aliceHash),
      ]);
      final phonebook = [
        const DeviceContact(
          displayName: 'Alice',
          phoneNumber: '0555 123 45 67',
        ),
      ];
      var now = DateTime(2026, 10, 22, 12);
      final service = ContactService(
        deviceContacts: _FakeGateway(phonebook),
        api: api,
        database: fixture.database,
        session: SessionStore(userId: 'me', accessToken: 'access'),
        now: () => now,
      );

      final simultaneous = await Future.wait([
        service.importAndDiscover(),
        service.importAndDiscover(),
      ]);
      expect(simultaneous.map((rows) => rows.single.id), [
        'alice-id',
        'alice-id',
      ]);
      expect(api.calls, 1);
      // Rehber ekranini yeniden acmak sunucuya gitmez; sonuc ayni kalir.
      now = now.add(const Duration(minutes: 5));
      expect((await service.importAndDiscover()).single.id, 'alice-id');
      expect(api.calls, 1);
      phonebook[0] = const DeviceContact(
        displayName: 'Yeni ad',
        phoneNumber: '+905551234567',
      );
      expect((await service.importAndDiscover()).single.displayName, 'Yeni ad');
      expect(
        (await fixture.database.contacts.getById('alice-id'))?.displayName,
        'Yeni ad',
      );
      expect(api.calls, 1);
      // Elle yenileme her zaman gider.
      await service.importAndDiscover(force: true);
      expect(api.calls, 2);
      // Rehbere kisi eklendiyse aralik beklenmez.
      phonebook.add(
        const DeviceContact(displayName: 'Bob', phoneNumber: '0532 000 00 00'),
      );
      await service.importAndDiscover();
      expect(api.calls, 3);
      // Aralik dolunca yeniden eslenir.
      now = now.add(ContactService.discoveryInterval);
      await service.importAndDiscover();
      expect(api.calls, 4);
    },
  );

  test('contact sync removes entries no longer present on device', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    await fixture.database.contacts.insert(
      const ContactEntity(
        id: 'stale',
        phoneNumber: '+90111',
        phoneHash: 'stale-hash',
        displayName: 'Stale',
        isRegistered: true,
      ),
    );
    final service = ContactService(
      deviceContacts: _FakeGateway(const []),
      api: _FakeDiscoveryApi(const []),
      database: fixture.database,
      session: SessionStore(userId: 'me', accessToken: 'access'),
    );

    await service.importAndDiscover();
    expect(await fixture.database.contacts.getById('stale'), isNull);
  });

  group('QA 2026-10-12 Bulgu 6', () {
    test('a contact added by number survives the phonebook sync', () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final betaHash = await hashPhoneNumber('905321000413');
      final service = ContactService(
        deviceContacts: _FakeGateway(const []),
        api: _FakeDiscoveryApi([
          RegisteredUserMatch(userId: 'beta-id', phoneHash: betaHash),
        ]),
        database: fixture.database,
        session: SessionStore(userId: 'me', accessToken: 'access'),
      );

      final manual = await service.resolvePhone('+90 532 100 04 13');
      expect(manual!.addedManually, isTrue);
      await service.importAndDiscover();

      expect(await fixture.database.contacts.getById('beta-id'), isNotNull);
    });

    test(
      'a phonebook contact with an open chat is kept as manual on removal',
      () async {
        final fixture = await _openFixture();
        addTearDown(fixture.close);
        await fixture.database.contacts.insert(
          const ContactEntity(
            id: 'friend',
            phoneNumber: '+90222',
            phoneHash: 'friend-hash',
            displayName: 'Friend',
            isRegistered: true,
          ),
        );
        await fixture.database.conversations.insert(
          const ConversationEntity(
            id: 'friend',
            peerId: 'friend',
            peerName: 'Friend',
            peerPhone: '+90222',
          ),
        );
        final service = ContactService(
          deviceContacts: _FakeGateway(const []),
          api: _FakeDiscoveryApi(const []),
          database: fixture.database,
          session: SessionStore(userId: 'me', accessToken: 'access'),
        );

        await service.importAndDiscover();

        final kept = await fixture.database.contacts.getById('friend');
        expect(kept?.displayName, 'Friend');
        expect(kept?.addedManually, isTrue);
      },
    );

    test('adding a known phonebook contact by number keeps its name', () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final hash = await hashPhoneNumber('905321000413');
      await fixture.database.contacts.insert(
        ContactEntity(
          id: 'beta-id',
          phoneNumber: '+90 532 100 04 13',
          phoneHash: hash,
          displayName: 'QaBeta',
          isRegistered: true,
        ),
      );
      final service = ContactService(
        deviceContacts: _FakeGateway(const []),
        api: _FakeDiscoveryApi([
          RegisteredUserMatch(userId: 'beta-id', phoneHash: hash),
        ]),
        database: fixture.database,
        session: SessionStore(userId: 'me', accessToken: 'access'),
      );

      final contact = await service.resolvePhone('5321000413');

      expect(contact?.displayName, 'QaBeta');
      expect(
        (await fixture.database.contacts.getById('beta-id'))?.displayName,
        'QaBeta',
      );
    });

    test(
      'group candidates include direct chat peers outside the phonebook',
      () async {
        final fixture = await _openFixture();
        addTearDown(fixture.close);
        await fixture.database.contacts.insert(
          const ContactEntity(
            id: 'alice',
            phoneNumber: '+901',
            phoneHash: 'a',
            displayName: 'Alice',
            isRegistered: true,
          ),
        );
        for (final conversation in const [
          ConversationEntity(
            id: 'alice',
            peerId: 'alice',
            peerName: 'Alice (chat)',
            peerPhone: '+901',
          ),
          ConversationEntity(
            id: 'beta',
            peerId: 'beta',
            peerName: 'QaBeta',
            peerPhone: '+905321000413',
          ),
          ConversationEntity(
            id: 'group',
            peerId: 'group',
            peerName: 'Group',
            peerPhone: '',
            isGroup: true,
          ),
        ]) {
          await fixture.database.conversations.insert(conversation);
        }
        final service = ContactService(
          deviceContacts: _FakeGateway(const []),
          api: _FakeDiscoveryApi(const []),
          database: fixture.database,
          session: SessionStore(userId: 'me', accessToken: 'access'),
        );

        final candidates = await service.watchGroupCandidates().first;

        expect(candidates.map((c) => (c.id, c.displayName)), [
          ('alice', 'Alice'),
          ('beta', 'QaBeta'),
        ]);
      },
    );
  });

  // Kullanici istegi 2026-10-14: rehberde olmayan kisi rehbere eklenebilir.
  test(
    'add to device contacts offers the shared name without the tilde',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final gateway = _FakeGateway(const []);
      final service = ContactService(
        deviceContacts: gateway,
        api: _FakeDiscoveryApi(const []),
        database: fixture.database,
        session: SessionStore(userId: 'me', accessToken: 'access'),
      );

      expect(
        await service.openAddToDeviceContacts(
          phone: ' +905551112233 ',
          sharedName: '~Ayse',
        ),
        isTrue,
      );
      expect(
        await service.openAddToDeviceContacts(
          phone: '+905551112244',
          sharedName: '+905551112244',
        ),
        isTrue,
      );
      // Numara yoksa eklenecek bir sey yok; sistem ekrani acilmaz.
      expect(await service.openAddToDeviceContacts(phone: ' '), isFalse);
      expect(gateway.added, [('+905551112233', 'Ayse'), ('+905551112244', '')]);
    },
  );

  test('permission denial stops discovery before API call', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    final api = _FakeDiscoveryApi(const []);
    final service = ContactService(
      deviceContacts: _FakeGateway(const [], permitted: false),
      api: api,
      database: fixture.database,
      session: SessionStore(userId: 'me', accessToken: 'access'),
    );

    expect(service.importAndDiscover, throwsStateError);
    expect(api.receivedHashes, isEmpty);
  });

  test(
    'private-directory outage preserves cached device-only matches',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      await fixture.database.contacts.insert(
        const ContactEntity(
          id: 'cached-user',
          phoneNumber: '+905551234567',
          phoneHash: 'cached-hash',
          displayName: 'Cached contact',
          isRegistered: true,
        ),
      );
      final service = ContactService(
        deviceContacts: _FakeGateway(const [
          DeviceContact(
            displayName: 'Cached contact',
            phoneNumber: '+905551234567',
          ),
        ]),
        api: const _UnavailableDiscoveryApi(),
        database: fixture.database,
        session: SessionStore(userId: 'me', accessToken: 'access'),
      );

      await expectLater(
        service.importAndDiscover(),
        throwsA(isA<DirectoryServiceUnavailableException>()),
      );
      expect(await fixture.database.contacts.getById('cached-user'), isNotNull);
      expect(await fixture.database.contacts.getRegisteredCount(), 1);
    },
  );

  test('group creation persists membership and local admin', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    final signaling = InMemorySignalingService();
    await signaling.connect(
      userId: 'me',
      url: 'ws://local',
      accessToken: 'token',
    );
    final crypto = LocalAeadCryptoService(SecretKey(List.filled(32, 7)));
    final queue = OfflineMessageQueue(
      database: fixture.database,
      signaling: signaling,
    );
    addTearDown(() async {
      await queue.close();
      await signaling.dispose();
    });
    final service = ContactService(
      deviceContacts: _FakeGateway(const []),
      api: _FakeDiscoveryApi(const []),
      database: fixture.database,
      session: SessionStore(userId: 'me', accessToken: 'access'),
      groupControls: PrivateGroupControlSender(
        crypto: crypto,
        signaling: signaling,
      ),
      offlineQueue: queue,
    );
    const contact = ContactEntity(
      id: 'alice',
      phoneNumber: '+90',
      phoneHash: 'hash',
      displayName: 'Alice',
      isRegistered: true,
    );

    final group = await service.createGroup('Team', [contact]);

    expect(group.isGroup, isTrue);
    expect(group.groupMembers, 'me,alice');
    expect(group.groupAdmins, 'me');
    expect(await fixture.database.conversations.getById(group.id), isNotNull);
    final invite = signaling.sentMessages
        .whereType<EncryptedSignalMessage>()
        .single;
    final decoded = await decodePrivateGroupControl(
      plaintext: await crypto.decryptDirect(
        senderId: 'alice',
        envelope: invite.envelope,
      ),
      authenticatedSenderId: 'me',
      localRecipientId: 'alice',
    );
    expect(decoded.action, 'CREATE');
    expect(decoded.groupId, group.id);
    expect(decoded.groupMembers, ['me', 'alice']);
    expect(invite.encode(), isNot(contains('Team')));
    expect(await queue.getPendingCount(), 0);

    signaling.setConnected(false);
    final offline = await service.createGroup('Offline', [contact]);
    expect(await fixture.database.conversations.getById(offline.id), isNotNull);
    expect(await queue.getPendingCount(), 1);
    signaling.setConnected(true);
    await queue.flushEnqueuedSignals();
    expect(await queue.getPendingCount(), 0);
    expect(
      signaling.sentMessages.whereType<EncryptedSignalMessage>(),
      hasLength(2),
    );
  });

  test(
    'group creation skips members without keys and keeps the rest',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final signaling = InMemorySignalingService();
      await signaling.connect(
        userId: 'me',
        url: 'ws://local',
        accessToken: 'token',
      );
      final local = LocalAeadCryptoService(SecretKey(List.filled(32, 7)));
      final crypto = _UnreachableCrypto(local, {'stale'});
      final queue = OfflineMessageQueue(
        database: fixture.database,
        signaling: signaling,
      );
      addTearDown(() async {
        await queue.close();
        await signaling.dispose();
      });
      final service = ContactService(
        deviceContacts: _FakeGateway(const []),
        api: _FakeDiscoveryApi(const []),
        database: fixture.database,
        session: SessionStore(userId: 'me', accessToken: 'access'),
        groupControls: PrivateGroupControlSender(
          crypto: crypto,
          signaling: signaling,
        ),
        offlineQueue: queue,
      );
      const alice = ContactEntity(
        id: 'alice',
        phoneNumber: '+90',
        phoneHash: 'hash',
        displayName: 'Alice',
        isRegistered: true,
      );
      const stale = ContactEntity(
        id: 'stale',
        phoneNumber: '+91',
        phoneHash: 'hash-2',
        displayName: 'Eski',
        isRegistered: true,
      );

      List<ContactEntity>? skipped;
      final group = await service.createGroup('Team', [
        alice,
        stale,
      ], onUnreachable: (members) => skipped = members);

      expect(skipped?.map((member) => member.id), ['stale']);
      expect(group.groupMembers, 'me,alice');
      final invite = signaling.sentMessages
          .whereType<EncryptedSignalMessage>()
          .single;
      expect(invite.recipientId, 'alice');
      final decoded = await decodePrivateGroupControl(
        plaintext: await local.decryptDirect(
          senderId: 'alice',
          envelope: invite.envelope,
        ),
        authenticatedSenderId: 'me',
        localRecipientId: 'alice',
      );
      // Davet edilen uye, atlanan kisiyi uye listesinde gormemeli.
      expect(decoded.groupMembers, ['me', 'alice']);

      await expectLater(
        service.createGroup('Solo', [stale]),
        throwsA(isA<GroupMembersUnreachableException>()),
      );
      expect(
        (await fixture.database.conversations.getAllImmediate()).where(
          (conversation) => conversation.peerName == 'Solo',
        ),
        isEmpty,
      );
    },
  );

  test('opening a contact preserves the existing chat lock', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    await fixture.database.conversations.insert(
      const ConversationEntity(
        id: 'alice',
        peerId: 'alice',
        peerName: 'Alice',
        peerPhone: '+90',
        isLocked: true,
      ),
    );
    final service = ContactService(
      deviceContacts: _FakeGateway(const []),
      api: _FakeDiscoveryApi(const []),
      database: fixture.database,
      session: SessionStore(userId: 'me', accessToken: 'access'),
    );

    final conversation = await service.ensureConversation(
      const ContactEntity(
        id: 'alice',
        phoneNumber: '+90',
        phoneHash: 'hash',
        displayName: 'Alice',
        isRegistered: true,
      ),
    );

    expect(conversation.isLocked, isTrue);
  });
}

class _UnreachableCrypto implements CryptoService {
  _UnreachableCrypto(this._inner, this._unreachable);

  final CryptoService _inner;
  final Set<String> _unreachable;

  @override
  Future<String> encryptDirect({
    required String recipientId,
    required String plaintext,
  }) {
    if (_unreachable.contains(recipientId)) {
      throw StateError('prekey bundle unavailable');
    }
    return _inner.encryptDirect(recipientId: recipientId, plaintext: plaintext);
  }

  @override
  Future<String> decryptDirect({
    required String senderId,
    required String envelope,
  }) => _inner.decryptDirect(senderId: senderId, envelope: envelope);

  @override
  Future<String> encryptGroup({
    required String senderId,
    required String groupId,
    required String plaintext,
  }) => _inner.encryptGroup(
    senderId: senderId,
    groupId: groupId,
    plaintext: plaintext,
  );

  @override
  Future<String> decryptGroup({
    required String senderId,
    required String groupId,
    required String envelope,
  }) => _inner.decryptGroup(
    senderId: senderId,
    groupId: groupId,
    envelope: envelope,
  );
}

class _PhonebookBridge extends NativeBridge {
  @override
  Future<bool> requestContactsPermission() async => true;

  @override
  Future<List<Map<String, Object?>>> readContacts() async => [
    {'displayName': '', 'phoneNumber': '0555 123 45 67'},
    {'displayName': '  ', 'phoneNumber': '0555 123 45 67'},
    {'phoneNumber': '0532 000 00 00'},
    {'displayName': 'Ada', 'phoneNumber': '+90 532 000 00 00'},
    {'displayName': 'No number'},
  ];
}

class _FakeGateway implements DeviceContactsGateway {
  _FakeGateway(this.contacts, {this.permitted = true});

  final List<DeviceContact> contacts;
  final bool permitted;
  final added = <(String, String)>[];

  @override
  Future<bool> openAddContact({required String phone, String name = ''}) async {
    added.add((phone, name));
    return true;
  }

  @override
  Future<List<DeviceContact>> getAllContacts() async => contacts;

  @override
  Future<bool> requestPermission() async => permitted;
}

class _FakeDiscoveryApi implements ContactDiscoveryApi {
  _FakeDiscoveryApi(this.matches, {this.expiredToken});

  final List<RegisteredUserMatch> matches;
  final String? expiredToken;
  PrivateDirectoryException? errorOnce;
  final receivedTokens = <String>[];
  List<String> receivedHashes = const [];
  String? receivedOwnHash;

  @override
  Future<List<RegisteredUserMatch>> checkUsers(
    List<String> hashes,
    String accessToken, {
    String? ownPhoneHash,
    String? ownUserId,
  }) async {
    receivedTokens.add(accessToken);
    final error = errorOnce;
    errorOnce = null;
    if (error != null) throw error;
    if (accessToken == expiredToken) {
      throw const PrivateDirectoryException('Unauthorized.', statusCode: 401);
    }
    receivedHashes = List.of(hashes);
    receivedOwnHash = ownPhoneHash;
    return matches.where((m) => hashes.contains(m.phoneHash)).toList();
  }
}

class _CountingDiscoveryApi extends _FakeDiscoveryApi {
  _CountingDiscoveryApi(super.matches);

  var calls = 0;

  @override
  Future<List<RegisteredUserMatch>> checkUsers(
    List<String> hashes,
    String accessToken, {
    String? ownPhoneHash,
    String? ownUserId,
  }) {
    calls++;
    return super.checkUsers(
      hashes,
      accessToken,
      ownPhoneHash: ownPhoneHash,
      ownUserId: ownUserId,
    );
  }
}

class _UnavailableDiscoveryApi implements ContactDiscoveryApi {
  const _UnavailableDiscoveryApi();

  @override
  Future<List<RegisteredUserMatch>> checkUsers(
    List<String> phoneHashes,
    String accessToken, {
    String? ownPhoneHash,
    String? ownUserId,
  }) => throw const DirectoryServiceUnavailableException(statusCode: 404);
}

Future<_Fixture> _openFixture() async {
  final directory = await Directory.systemTemp.createTemp(
    'securechat_contacts_',
  );
  final database = await SecureChatDatabase.open(
    file: File('${directory.path}/storage.securejson'),
    crypto: LocalAeadCryptoService(
      SecretKey(List<int>.generate(32, (index) => index + 1)),
    ),
  );
  return _Fixture(directory, database);
}

class _Fixture {
  const _Fixture(this.directory, this.database);

  final Directory directory;
  final SecureChatDatabase database;

  Future<void> close() async {
    await database.close();
    await directory.delete(recursive: true);
  }
}
