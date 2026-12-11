import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_securechat/src/auth/phone_privacy.dart';
import 'package:flutter_securechat/src/contacts/contact_service.dart';
import 'package:flutter_securechat/src/features/contacts/contacts_screen.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/l10n/generated/app_localizations.dart';
import 'package:flutter_securechat/src/network/network_monitor.dart';
import 'package:flutter_securechat/src/network/network_resilience.dart';
import 'package:flutter_securechat/src/network/socket_diagnostics.dart';
import 'package:flutter_securechat/src/services/app_container.dart';
import 'package:flutter_securechat/src/services/app_lifecycle_coordinator.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/theme/secure_chat_theme.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/test_app_container.dart';

void main() {
  testWidgets(
    'AG-01: rehber eslemesi zaman asimina dustukten sonra ekrandan cikilmadan baglanti gelince kendiliginden yeniden denenir',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      final setup = (await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('qa_ag01_');
        final dbFile = File('${dir.path}/store.db');
        final crypto = LocalAeadCryptoService(
          SecretKey(List<int>.generate(32, (i) => i + 3)),
        );
        final database = await SecureChatDatabase.open(
          file: dbFile,
          crypto: crypto,
        );
        final ayseHash = await hashPhoneNumber('+905321234567');
        final gateway = _FakeConnectivityGateway([NetworkTransport.none]);
        final monitor = SystemNetworkMonitor(gateway: gateway);
        final signaling = InMemorySignalingService();
        final session = SessionStore(userId: 'me', accessToken: 'access-token');
        final offlineQueue = OfflineMessageQueue(
          database: database,
          signaling: signaling,
        )..start();
        final incomingMessages = IncomingMessageHandler(
          signaling: signaling,
          crypto: crypto,
          database: database,
          session: session,
        )..start();
        final telemetry = WebSocketTelemetry();
        final diagnostics = _NoopDiagnostics();
        final lifecycle = AppLifecycleCoordinator(
          session: session,
          signaling: signaling,
          signalingUrl: 'ws://127.0.0.1:1',
          foregroundMaintenance: () async {},
          refreshPushRegistration: () async {},
          networkMonitor: monitor,
        );
        await lifecycle.enterForeground();
        return (
          dir: dir,
          crypto: crypto,
          database: database,
          ayseHash: ayseHash,
          gateway: gateway,
          monitor: monitor,
          signaling: signaling,
          session: session,
          offlineQueue: offlineQueue,
          incomingMessages: incomingMessages,
          telemetry: telemetry,
          diagnostics: diagnostics,
          lifecycle: lifecycle,
        );
      }))!;

      final dir = setup.dir;
      final crypto = setup.crypto;
      final database = setup.database;
      final ayseHash = setup.ayseHash;
      final gateway = setup.gateway;
      final monitor = setup.monitor;
      final signaling = setup.signaling;
      final session = setup.session;
      final offlineQueue = setup.offlineQueue;
      final incomingMessages = setup.incomingMessages;
      final telemetry = setup.telemetry;
      final diagnostics = setup.diagnostics;
      final lifecycle = setup.lifecycle;

      addTearDown(() async {
        await lifecycle.dispose();
        await incomingMessages.close();
        await offlineQueue.close();
        await monitor.dispose();
        await telemetry.dispose();
        await signaling.dispose();
        await gateway.dispose();
        await database.close();
        if (dir.existsSync()) await dir.delete(recursive: true);
      });

      final api = _TimeoutThenSuccessDiscoveryApi([
        RegisteredUserMatch(userId: 'ayse-id', phoneHash: ayseHash),
      ]);
      final contactService = ContactService(
        deviceContacts: const _StaticPhonebook([
          DeviceContact(
            displayName: 'Ayşe Yılmaz',
            phoneNumber: '+90 532 123 45 67',
          ),
        ]),
        api: api,
        database: database,
        session: session,
        now: tester.binding.clock.now,
      );

      final base = createWidgetTestContainer();
      addTearDown(base.signaling.dispose);
      // ignore: invalid_use_of_visible_for_testing_member
      final container = AppContainer.testing(
        session: session,
        conversations: base.conversations,
        crypto: crypto,
        signaling: signaling,
        contacts: contactService,
        networkRuntime: AppNetworkRuntime(
          offlineQueue: offlineQueue,
          stuckMessageRecovery: StuckMessageRecovery(database),
          incomingMessages: incomingMessages,
          monitor: monitor,
          telemetry: telemetry,
          diagnostics: diagnostics,
        ),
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

      // Ilk esleme zaman asimina dustu; 1 deneme yapildi, kayitli kisi yok.
      expect(api.calls, 1);
      expect(
        await tester.runAsync(() => database.contacts.getById('ayse-id')),
        isNull,
      );

      // Ekrandan cikilmadan ag ve sinyal baglantisi geri geliyor.
      await tester.runAsync(() async {
        gateway.emit([NetworkTransport.wifi]);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      expect(monitor.current.isAvailable, isTrue);
      expect(signaling.currentStatus.isConnected, isTrue);

      // Ekranda kalinirken olasi zamanlayicilara da firsat tani (30 sn).
      for (var s = 0; s < 30; s++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await _settleAsync(tester);

      expect(
        api.calls,
        greaterThanOrEqualTo(2),
        reason:
            'Baglanti geri geldiginde ContactsScreen eslemeyi kendiliginden yeniden denemeli.',
      );
      expect(
        await tester.runAsync(() => database.contacts.getById('ayse-id')),
        isNotNull,
      );
      expect(find.text('Ayşe Yılmaz'), findsOneWidget);
      // Detach the database listener while widget-test microtasks can run.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(database.close);
    },
  );
}

Future<void> _settleAsync(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

class _NoopDiagnostics extends Fake implements ServerCompatibilityChecker {}

class _FakeConnectivityGateway implements ConnectivityGateway {
  _FakeConnectivityGateway(this._current);

  List<NetworkTransport> _current;
  final _changes = StreamController<List<NetworkTransport>>.broadcast();

  void emit(List<NetworkTransport> next) {
    _current = next;
    _changes.add(next);
  }

  Future<void> dispose() => _changes.close();

  @override
  Future<List<NetworkTransport>> checkConnectivity() async => _current;

  @override
  Stream<List<NetworkTransport>> get connectivityChanges => _changes.stream;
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

class _TimeoutThenSuccessDiscoveryApi implements ContactDiscoveryApi {
  _TimeoutThenSuccessDiscoveryApi(this.matches);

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
      throw TimeoutException('Directory lookup timed out');
    }
    return matches;
  }
}
