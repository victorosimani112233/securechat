import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/auth/phone_privacy.dart';
import 'package:flutter_securechat/src/contacts/contact_service.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'REH-02: aynı numara iki farklı adla kaydedildiğinde tek satır ve sıra bağımsız tutarlı ad üretilir',
    () async {
      final hash = await hashPhoneNumber('0532 123 45 67');
      final api = _StaticDiscoveryApi([
        RegisteredUserMatch(userId: 'peer-dup', phoneHash: hash),
      ]);

      Future<({int count, String displayName})> runWithOrder(
        List<DeviceContact> entries,
      ) async {
        final dir = await Directory.systemTemp.createTemp('reh02_');
        addTearDown(() => dir.delete(recursive: true));
        final db = await SecureChatDatabase.open(
          file: File('${dir.path}/store.db'),
          crypto: LocalAeadCryptoService(SecretKey(List<int>.filled(32, 2))),
        );
        addTearDown(db.close);
        final service = ContactService(
          deviceContacts: _FakeGateway(entries),
          api: api,
          database: db,
          session: SessionStore(userId: 'me', accessToken: 'access'),
        );
        final matched = await service.importAndDiscover(force: true);
        final stored = await db.contacts.getAllOnce();
        expect(matched, hasLength(1), reason: 'Tek satır dönmeli');
        expect(stored, hasLength(1), reason: 'Veritabanında tek satır olmalı');
        return (count: stored.length, displayName: stored.single.displayName);
      }

      const firstEntry = DeviceContact(
        displayName: 'Ahmet Ev',
        phoneNumber: '0532 123 45 67',
      );
      const secondEntry = DeviceContact(
        displayName: 'Mehmet İş',
        phoneNumber: '+90 532 123 4567',
      );

      final orderAB = await runWithOrder([firstEntry, secondEntry]);
      final orderBA = await runWithOrder([secondEntry, firstEntry]);

      expect(orderAB.count, 1);
      expect(orderBA.count, 1);
      expect(
        orderAB.displayName,
        equals(orderBA.displayName),
        reason:
            'Cihaz rehberi aynı numaranın iki farklı adını farklı sırada '
            'döndürdüğünde seçilen ad tutarlı kalmalı.',
      );
    },
  );
}

class _FakeGateway implements DeviceContactsGateway {
  _FakeGateway(this._contacts);

  final List<DeviceContact> _contacts;

  @override
  Future<List<DeviceContact>> getAllContacts() async => _contacts;

  @override
  Future<bool> openAddContact({required String phone, String name = ''}) async =>
      false;

  @override
  Future<bool> requestPermission() async => true;
}

class _StaticDiscoveryApi implements ContactDiscoveryApi {
  _StaticDiscoveryApi(this._matches);

  final List<RegisteredUserMatch> _matches;

  @override
  Future<List<RegisteredUserMatch>> checkUsers(
    List<String> phoneHashes,
    String accessToken, {
    String? ownPhoneHash,
    String? ownUserId,
  }) async {
    final requested = phoneHashes.toSet();
    return [
      for (final match in _matches)
        if (requested.contains(match.phoneHash)) match,
    ];
  }
}
