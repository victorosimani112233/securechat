import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_securechat/src/auth/phone_privacy.dart';
import 'package:flutter_securechat/src/contacts/contact_service.dart';
import 'package:flutter_securechat/src/contacts/private_contact_discovery.dart';
import 'package:flutter_securechat/src/features/contacts/contacts_screen.dart';
import 'package:flutter_securechat/src/l10n/generated/app_localizations.dart';
import 'package:flutter_securechat/src/services/app_container.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_securechat/src/theme/secure_chat_theme.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/test_app_container.dart';

void main() {
  testWidgets(
    'AG-03: dolu listeyle esleme hataya dustugunde onceki kisiler veritabaninda ve ekranda silinmez',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);

      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('qa_ag03_'),
      ))!;
      final dbFile = File('${dir.path}/store.db');
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 41)),
      );
      final database = (await tester.runAsync(
        () => SecureChatDatabase.open(file: dbFile, crypto: crypto),
      ))!;
      addTearDown(() async {
        await database.close();
        if (dir.existsSync()) await dir.delete(recursive: true);
      });

      final ayseHash = (await tester.runAsync(
        () => hashPhoneNumber('+905321000001'),
      ))!;
      final boraHash = (await tester.runAsync(
        () => hashPhoneNumber('+905321000002'),
      ))!;

      // Elle eklenmis bir kisi de mevcut olsun.
      await tester.runAsync(
        () => database.contacts.insert(
          const ContactEntity(
            id: 'can-manual',
            phoneNumber: '+905321000003',
            phoneHash: 'manual-hash',
            displayName: 'Can Manuel',
            isRegistered: true,
            addedManually: true,
          ),
        ),
      );

      final api = _FailableDiscoveryApi([
        RegisteredUserMatch(userId: 'ayse-id', phoneHash: ayseHash),
        RegisteredUserMatch(userId: 'bora-id', phoneHash: boraHash),
      ]);
      final session = SessionStore(userId: 'me', accessToken: 'access-token');
      final service = ContactService(
        deviceContacts: const _StaticPhonebook([
          DeviceContact(displayName: 'Ayşe Demir', phoneNumber: '+90 532 100 00 01'),
          DeviceContact(displayName: 'Bora Kaya', phoneNumber: '+90 532 100 00 02'),
        ]),
        api: api,
        database: database,
        session: session,
      );

      // Ilk basarili esleme: liste dolu hale gelir.
      await tester.runAsync(() => service.importAndDiscover());
      final initialIds = (await tester.runAsync(
        () => database.contacts.getAllOnce(),
      ))!.map((c) => c.id).toSet();
      expect(initialIds, {'ayse-id', 'bora-id', 'can-manual'});

      // Sonraki esleme hataya dusuyor (sunucu 503 / zaman asimi).
      api.nextError = const PrivateDirectoryException(
        'service unavailable',
        statusCode: 503,
      );

      final base = createWidgetTestContainer();
      addTearDown(base.signaling.dispose);
      // ignore: invalid_use_of_visible_for_testing_member
      final container = AppContainer.testing(
        session: session,
        conversations: base.conversations,
        crypto: crypto,
        signaling: base.signaling,
        contacts: service,
        chatAccessRuntime: base.chatAccessRuntime,
        callReadinessRuntime: base.callReadinessRuntime,
      );

      await tester.pumpWidget(
        AppContainerScope(
          container: container,
          child: MaterialApp(
            theme: SecureChatTheme.light(),
            locale: const Locale('tr'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const ContactsScreen(),
          ),
        ),
      );
      await _settleAsync(tester);

      // Zorla yenileme -> 503 hatasi.
      await tester.tap(find.byIcon(Icons.sync));
      await _settleAsync(tester);

      final after503Ids = (await tester.runAsync(
        () => database.contacts.getAllOnce(),
      ))!.map((c) => c.id).toSet();
      expect(after503Ids, {'ayse-id', 'bora-id', 'can-manual'});
      await _verifyDirectoryRows(tester);

      // Bir kez de TimeoutException ile zorla yenileme.
      api.nextError = TimeoutException('sync timed out');
      await tester.tap(find.byIcon(Icons.sync));
      await _settleAsync(tester);

      final afterTimeoutIds = (await tester.runAsync(
        () => database.contacts.getAllOnce(),
      ))!.map((c) => c.id).toSet();
      expect(afterTimeoutIds, {'ayse-id', 'bora-id', 'can-manual'});
      await _verifyDirectoryRows(tester);
    },
  );
}

Future<void> _verifyDirectoryRows(WidgetTester tester) async {
  expect(
    find.byKey(const Key('contacts-private-directory-status')),
    findsOneWidget,
  );
  for (final (letter, name) in [
    ('A', 'Ayşe Demir'),
    ('B', 'Bora Kaya'),
    ('C', 'Can Manuel'),
  ]) {
    await tester.tap(find.byKey(ValueKey('contacts-index-$letter')));
    await tester.pumpAndSettle();
    expect(find.text(name).hitTestable(), findsOneWidget);
  }
}

Future<void> _settleAsync(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
}

class _StaticPhonebook implements DeviceContactsGateway {
  const _StaticPhonebook(this.contacts);
  final List<DeviceContact> contacts;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<List<DeviceContact>> getAllContacts() async => contacts;

  @override
  Future<bool> openAddContact({required String phone, String name = ''}) async =>
      true;
}

class _FailableDiscoveryApi implements ContactDiscoveryApi {
  _FailableDiscoveryApi(this.matches);

  final List<RegisteredUserMatch> matches;
  Object? nextError;

  @override
  Future<List<RegisteredUserMatch>> checkUsers(
    List<String> phoneHashes,
    String accessToken, {
    String? ownPhoneHash,
    String? ownUserId,
  }) async {
    final error = nextError;
    if (error != null) throw error;
    return matches;
  }
}
