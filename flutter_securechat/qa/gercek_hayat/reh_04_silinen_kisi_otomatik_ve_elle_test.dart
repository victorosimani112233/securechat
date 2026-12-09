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
    'REH-04: eşleşmiş kişi rehberden silinince otomatik eklenen silinir, elle eklenen kalır',
    () async {
      final dir = await Directory.systemTemp.createTemp('reh04_');
      addTearDown(() => dir.delete(recursive: true));
      final db = await SecureChatDatabase.open(
        file: File('${dir.path}/store.db'),
        crypto: LocalAeadCryptoService(SecretKey(List<int>.filled(32, 4))),
      );
      addTearDown(db.close);

      final autoHash = await hashPhoneNumber('0532 100 00 01');
      final keepAutoHash = await hashPhoneNumber('0532 100 00 02');
      final manualHash = await hashPhoneNumber('0532 100 00 99');

      final phonebook = <DeviceContact>[
        const DeviceContact(
          displayName: 'Otomatik Silinecek',
          phoneNumber: '0532 100 00 01',
        ),
        const DeviceContact(
          displayName: 'Otomatik Kalacak',
          phoneNumber: '0532 100 00 02',
        ),
      ];

      final api = _StaticDiscoveryApi([
        RegisteredUserMatch(userId: 'auto-removed', phoneHash: autoHash),
        RegisteredUserMatch(userId: 'auto-kept', phoneHash: keepAutoHash),
        RegisteredUserMatch(userId: 'manual-peer', phoneHash: manualHash),
      ]);

      final service = ContactService(
        deviceContacts: _MutableGateway(() => phonebook),
        api: api,
        database: db,
        session: SessionStore(userId: 'me', accessToken: 'access'),
      );

      // İlk eşleme: rehberdeki iki kişi otomatik olarak eklenir.
      final initial = await service.importAndDiscover(force: true);
      expect(
        initial.map((c) => c.id),
        unorderedEquals(['auto-removed', 'auto-kept']),
      );
      expect((await db.contacts.getById('auto-removed'))?.addedManually, isFalse);

      // Elle numara çözülerek bir kişi eklenir.
      final manual = await service.resolvePhone('+90 532 100 00 99');
      expect(manual, isNotNull);
      expect(manual!.id, 'manual-peer');
      expect(manual.addedManually, isTrue);

      // Eşleşmiş otomatik kişi telefon rehberinden silinir.
      phonebook.removeWhere((c) => c.phoneNumber == '0532 100 00 01');

      // Yeniden eşleme sonrası otomatik eklenen silinir, elle eklenen kalır.
      await service.importAndDiscover(force: true);

      expect(await db.contacts.getById('auto-removed'), isNull);
      expect(await db.contacts.getById('auto-kept'), isNotNull);
      final manualAfter = await db.contacts.getById('manual-peer');
      expect(manualAfter, isNotNull);
      expect(manualAfter!.addedManually, isTrue);
    },
  );
}

class _MutableGateway implements DeviceContactsGateway {
  _MutableGateway(this._read);

  final List<DeviceContact> Function() _read;

  @override
  Future<List<DeviceContact>> getAllContacts() async => List.of(_read());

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
