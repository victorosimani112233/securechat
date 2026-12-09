import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/auth/phone_privacy.dart';
import 'package:flutter_securechat/src/contacts/contact_service.dart';
import 'package:flutter_securechat/src/contacts/private_contact_discovery.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'REH-07: rehber okunurken oturum değişirse eşleme iptal edilir ve sunucuya gidilmez',
    () async {
      final dir = await Directory.systemTemp.createTemp('reh07_read_');
      addTearDown(() => dir.delete(recursive: true));
      final db = await SecureChatDatabase.open(
        file: File('${dir.path}/store.db'),
        crypto: LocalAeadCryptoService(SecretKey(List<int>.filled(32, 7))),
      );
      addTearDown(db.close);

      final readStarted = Completer<void>();
      final finishRead = Completer<List<DeviceContact>>();
      final session = SessionStore(userId: 'user-a', accessToken: 'token-a');
      final api = _GatedDiscoveryApi(const []);
      final service = ContactService(
        deviceContacts: _AsyncGateway(() {
          readStarted.complete();
          return finishRead.future;
        }),
        api: api,
        database: db,
        session: session,
      );

      final syncFuture = service.importAndDiscover(force: true);
      await readStarted.future;

      // Oturum rehber okunurken başka hesaba geçiyor.
      session.userId = 'user-b';
      session.accessToken = 'token-b';

      finishRead.complete(const [
        DeviceContact(displayName: 'Ali', phoneNumber: '0532 123 45 67'),
      ]);

      await expectLater(
        syncFuture,
        throwsA(
          isA<PrivateDirectoryException>().having(
            (e) => e.message,
            'message',
            contains('account changed'),
          ),
        ),
      );
      expect(api.calls, 0);
      expect(await db.contacts.getAllOnce(), isEmpty);
    },
  );

  test(
    'REH-07: dizin sorgusu sürerken oturum değişirse dönen sonuç atılır ve yeni hesabın verisi korunur',
    () async {
      final dir = await Directory.systemTemp.createTemp('reh07_api_');
      addTearDown(() => dir.delete(recursive: true));
      final db = await SecureChatDatabase.open(
        file: File('${dir.path}/store.db'),
        crypto: LocalAeadCryptoService(SecretKey(List<int>.filled(32, 8))),
      );
      addTearDown(db.close);

      final userBExisting = const ContactEntity(
        id: 'peer-of-b',
        phoneNumber: '+905550000099',
        phoneHash: 'hash-of-b',
        displayName: 'B Hesabının Kişisi',
        isRegistered: true,
        addedManually: true,
      );
      await db.contacts.insert(userBExisting);

      final aliceHash = await hashPhoneNumber('0532 123 45 67');
      final apiStarted = Completer<void>();
      final apiGate = Completer<void>();
      final session = SessionStore(userId: 'user-a', accessToken: 'token-a');
      final api = _GatedDiscoveryApi(
        [RegisteredUserMatch(userId: 'peer-of-a', phoneHash: aliceHash)],
        onStart: () => apiStarted.complete(),
        gate: apiGate.future,
      );

      final service = ContactService(
        deviceContacts: _AsyncGateway(
          () async => const [
            DeviceContact(displayName: 'Alice', phoneNumber: '0532 123 45 67'),
          ],
        ),
        api: api,
        database: db,
        session: session,
      );

      final syncFuture = service.importAndDiscover(force: true);
      await apiStarted.future;

      // Sorgu uçuş halindeyken oturum user-b'ye değişiyor.
      session.userId = 'user-b';
      session.accessToken = 'token-b';
      apiGate.complete();

      await expectLater(
        syncFuture,
        throwsA(
          isA<PrivateDirectoryException>().having(
            (e) => e.message,
            'message',
            contains('account changed'),
          ),
        ),
      );

      // user-a'nın sonucu yazılmamalı; user-b'nin mevcut verisi korunmalı.
      expect(await db.contacts.getById('peer-of-a'), isNull);
      expect(await db.contacts.getById('peer-of-b'), isNotNull);
    },
  );
}

class _AsyncGateway implements DeviceContactsGateway {
  _AsyncGateway(this._read);

  final Future<List<DeviceContact>> Function() _read;

  @override
  Future<List<DeviceContact>> getAllContacts() => _read();

  @override
  Future<bool> openAddContact({required String phone, String name = ''}) async =>
      false;

  @override
  Future<bool> requestPermission() async => true;
}

class _GatedDiscoveryApi implements ContactDiscoveryApi {
  _GatedDiscoveryApi(this._matches, {this.onStart, this.gate});

  final List<RegisteredUserMatch> _matches;
  final void Function()? onStart;
  final Future<void>? gate;
  int calls = 0;

  @override
  Future<List<RegisteredUserMatch>> checkUsers(
    List<String> phoneHashes,
    String accessToken, {
    String? ownPhoneHash,
    String? ownUserId,
  }) async {
    calls++;
    onStart?.call();
    if (gate != null) await gate;
    return _matches;
  }
}
