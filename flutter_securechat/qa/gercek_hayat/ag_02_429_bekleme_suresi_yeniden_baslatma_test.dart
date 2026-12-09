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
import 'package:flutter_securechat/src/theme/secure_chat_theme.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/test_app_container.dart';

void main() {
  test(
    'AG-02 (HTTP + disk): sunucu 429 + Retry-After veritabani yeniden acildiginda sure dolmadan istek atilmasini engeller',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final dir = await Directory.systemTemp.createTemp('qa_ag02_http_');
      addTearDown(() => dir.delete(recursive: true));
      final dbFile = File('${dir.path}/store.db');
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 17)),
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var serverHits = 0;
      server.listen((request) async {
        serverHits++;
        request.response.statusCode = HttpStatus.tooManyRequests;
        request.response.headers.set(HttpHeaders.retryAfterHeader, '10');
        request.response.write('{"error":"rate_limited"}');
        await request.response.close();
      });

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final baseUrl = 'http://127.0.0.1:${server.port}';
      var now = DateTime.utc(2026, 12, 8, 12, 0, 0);
      const userId = '11111111-1111-4111-8111-111111111111';
      final session = SessionStore(userId: userId, accessToken: 'access-token');

      // Oturum 1: sunucudan gercek HTTP 429 + Retry-After: 10 alinir.
      final db1 = await SecureChatDatabase.open(file: dbFile, crypto: crypto);
      final service1 = ContactService(
        deviceContacts: const _StaticPhonebook([
          DeviceContact(displayName: 'Alice', phoneNumber: '+90 532 111 22 33'),
        ]),
        api: PrivateContactDiscoveryApi(baseUrl: baseUrl, client: client),
        database: db1,
        session: session,
        now: () => now,
      );
      await expectLater(
        service1.importAndDiscover(),
        throwsA(
          isA<PrivateDirectoryException>()
              .having((e) => e.statusCode, 'statusCode', 429)
              .having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 10)),
        ),
      );
      expect(serverHits, 1);
      await db1.close();

      // Uygulama yeniden basliyor: 4 saniye sonra ayni veritabani aciliyor.
      now = now.add(const Duration(seconds: 4));
      final db2 = await SecureChatDatabase.open(file: dbFile, crypto: crypto);
      addTearDown(db2.close);
      final service2 = ContactService(
        deviceContacts: const _StaticPhonebook([
          DeviceContact(displayName: 'Alice', phoneNumber: '+90 532 111 22 33'),
        ]),
        api: PrivateContactDiscoveryApi(baseUrl: baseUrl, client: client),
        database: db2,
        session: session,
        now: () => now,
      );

      // Sure dolmadan istek atilmaz (kalan 6 sn doner).
      await expectLater(
        service2.importAndDiscover(force: true),
        throwsA(
          isA<PrivateDirectoryException>()
              .having((e) => e.statusCode, 'statusCode', 429)
              .having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 6)),
        ),
      );
      expect(serverHits, 1);
    }, _DirectHttpOverrides()),
  );

  testWidgets(
    'AG-02: 429 bekleme suresi uygulama yeniden baslatildiginda korunur, sure dolmadan istek yok, dolunca kendiliginden denenir',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('qa_ag02_widget_'),
      ))!;
      final dbFile = File('${dir.path}/store.db');
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 29)),
      );
      final aliceHash = (await tester.runAsync(
        () => hashPhoneNumber('+905321112233'),
      ))!;

      SecureChatDatabase? activeDb;
      addTearDown(() async {
        await activeDb?.close();
        if (dir.existsSync()) await dir.delete(recursive: true);
      });

      final api = _RateLimitedOnceDiscoveryApi(
        retryAfter: const Duration(seconds: 6),
        matches: [RegisteredUserMatch(userId: 'alice-id', phoneHash: aliceHash)],
      );

      Widget buildApp(ContactService contactService, SessionStore session) {
        final base = createWidgetTestContainer();
        addTearDown(base.signaling.dispose);
        // ignore: invalid_use_of_visible_for_testing_member
        final container = AppContainer.testing(
          session: session,
          conversations: base.conversations,
          crypto: crypto,
          signaling: base.signaling,
          contacts: contactService,
          chatAccessRuntime: base.chatAccessRuntime,
          callReadinessRuntime: base.callReadinessRuntime,
        );
        return AppContainerScope(
          container: container,
          child: MaterialApp(
            theme: SecureChatTheme.light(),
            locale: const Locale('tr'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const ContactsScreen(),
          ),
        );
      }

      // 1. Oturum: 429 + 6 sn bekleme suresi alinir ve diske yazilir.
      activeDb = (await tester.runAsync(
        () => SecureChatDatabase.open(file: dbFile, crypto: crypto),
      ))!;
      final session1 = SessionStore(userId: 'me', accessToken: 'access-token');
      final service1 = ContactService(
        deviceContacts: const _StaticPhonebook([
          DeviceContact(displayName: 'Alice', phoneNumber: '+90 532 111 22 33'),
        ]),
        api: api,
        database: activeDb,
        session: session1,
        now: tester.binding.clock.now,
      );
      await tester.pumpWidget(buildApp(service1, session1));
      await tester.pump();
      await tester.pump();
      expect(api.calls, 1);

      // 2. Uygulama yeniden basliyor: agac sokulur, veritabani kapatilip tekrar acilir.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => activeDb!.close());
      activeDb = null;

      // 2 saniye gecti (kalan bekleme suresi: 4 sn).
      await tester.pump(const Duration(seconds: 2));

      activeDb = (await tester.runAsync(
        () => SecureChatDatabase.open(file: dbFile, crypto: crypto),
      ))!;
      final session2 = SessionStore(userId: 'me', accessToken: 'access-token');
      final service2 = ContactService(
        deviceContacts: const _StaticPhonebook([
          DeviceContact(displayName: 'Alice', phoneNumber: '+90 532 111 22 33'),
        ]),
        api: api,
        database: activeDb,
        session: session2,
        now: tester.binding.clock.now,
      );
      await tester.pumpWidget(buildApp(service2, session2));
      await tester.pump();
      await tester.pump();

      // Yeniden acilista sure dolmadigi icin sunucuya istek gitmemeli.
      expect(api.calls, 1);

      // 3 saniye daha gecer (toplam 5 sn < 6 sn): hala istek yok.
      await tester.pump(const Duration(seconds: 3));
      expect(api.calls, 1);

      // Kalan 1 saniye dolunca kullanici dokunmadan kendiliginden denenir.
      await tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }

      expect(api.calls, 2);
      expect(
        await tester.runAsync(() => activeDb!.contacts.getById('alice-id')),
        isNotNull,
      );
      expect(find.text('Alice'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() => activeDb!.close());
      activeDb = null;
    },
  );
}

class _DirectHttpOverrides extends HttpOverrides {}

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

class _RateLimitedOnceDiscoveryApi implements ContactDiscoveryApi {
  _RateLimitedOnceDiscoveryApi({
    required this.retryAfter,
    required this.matches,
  });

  final Duration retryAfter;
  final List<RegisteredUserMatch> matches;
  int calls = 0;

  @override
  Future<List<RegisteredUserMatch>> checkUsers(
    List<String> phoneHashes,
    String accessToken, {
    String? ownPhoneHash,
    String? ownUserId,
  }) async {
    calls++;
    if (calls == 1) {
      throw PrivateDirectoryException(
        'Private directory rate limited.',
        statusCode: 429,
        retryAfter: retryAfter,
      );
    }
    return matches;
  }
}
