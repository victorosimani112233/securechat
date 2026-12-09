import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_securechat/src/auth/phone_privacy.dart';
import 'package:flutter_securechat/src/contacts/contact_service.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const nativeChannel = MethodChannel('com.securechat/native');

  Future<({SecureChatDatabase db, ContactService service, _SpyGateway gateway, _SpyApi api})>
      createFixture() async {
    final dir = await Directory.systemTemp.createTemp('reh06_');
    addTearDown(() => dir.delete(recursive: true));
    final db = await SecureChatDatabase.open(
      file: File('${dir.path}/store.db'),
      crypto: LocalAeadCryptoService(SecretKey(List<int>.filled(32, 6))),
    );
    addTearDown(db.close);
    final hash = await hashPhoneNumber('0532 111 22 33');
    final gateway = _SpyGateway(const [
      DeviceContact(displayName: 'Ayşe', phoneNumber: '0532 111 22 33'),
    ]);
    final api = _SpyApi([
      RegisteredUserMatch(userId: 'peer-ayse', phoneHash: hash),
    ]);
    final service = ContactService(
      deviceContacts: gateway,
      api: api,
      database: db,
      session: SessionStore(userId: 'me', accessToken: 'access'),
    );
    return (db: db, service: service, gateway: gateway, api: api);
  }

  test(
    'REH-06: rehber izni yokken arka plan eşlemesi çökmeden boş sonuç verir',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(
        () => messenger.setMockMethodCallHandler(nativeChannel, null),
      );

      // Durum 1: İzin açıkça reddedilmiş ({contacts: false}).
      messenger.setMockMethodCallHandler(nativeChannel, (call) async {
        expect(call.method, 'getPermissionStatus');
        return {'contacts': false};
      });
      final denied = await createFixture();
      await expectLater(denied.service.prepareCallContacts(), completes);
      expect(denied.gateway.permissionPrompts, 0);
      expect(denied.gateway.reads, 0);
      expect(denied.api.calls, 0);
      expect(await denied.db.contacts.getAllOnce(), isEmpty);

      // Durum 2: Arka plan isolate'inde kanal yok (MissingPluginException).
      messenger.setMockMethodCallHandler(nativeChannel, null);
      final missingPlugin = await createFixture();
      await expectLater(missingPlugin.service.prepareCallContacts(), completes);
      expect(missingPlugin.gateway.permissionPrompts, 0);
      expect(missingPlugin.gateway.reads, 0);
      expect(missingPlugin.api.calls, 0);
      expect(await missingPlugin.db.contacts.getAllOnce(), isEmpty);

      // Durum 3: Platform izin sorgusu hata dönüyor (PlatformException).
      messenger.setMockMethodCallHandler(nativeChannel, (call) async {
        throw PlatformException(code: 'UNAVAILABLE', message: 'no activity');
      });
      final platformError = await createFixture();
      await expectLater(platformError.service.prepareCallContacts(), completes);
      expect(platformError.gateway.permissionPrompts, 0);
      expect(platformError.gateway.reads, 0);
      expect(platformError.api.calls, 0);
      expect(await platformError.db.contacts.getAllOnce(), isEmpty);
    },
  );
}

class _SpyGateway implements DeviceContactsGateway {
  _SpyGateway(this._contacts);

  final List<DeviceContact> _contacts;
  int permissionPrompts = 0;
  int reads = 0;

  @override
  Future<List<DeviceContact>> getAllContacts() async {
    reads++;
    return _contacts;
  }

  @override
  Future<bool> openAddContact({required String phone, String name = ''}) async =>
      false;

  @override
  Future<bool> requestPermission() async {
    permissionPrompts++;
    return false;
  }
}

class _SpyApi implements ContactDiscoveryApi {
  _SpyApi(this._matches);

  final List<RegisteredUserMatch> _matches;
  int calls = 0;

  @override
  Future<List<RegisteredUserMatch>> checkUsers(
    List<String> phoneHashes,
    String accessToken, {
    String? ownPhoneHash,
    String? ownUserId,
  }) async {
    calls++;
    return _matches;
  }
}
