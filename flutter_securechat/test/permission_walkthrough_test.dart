import 'package:flutter/material.dart';
import 'package:flutter_securechat/src/app.dart';
import 'package:flutter_securechat/src/features/auth/auth_screen.dart';
import 'package:flutter_securechat/src/features/onboarding/launch_flow.dart';
import 'package:flutter_securechat/src/l10n/generated/app_localizations.dart';
import 'package:flutter_securechat/src/onboarding/onboarding_service.dart';
import 'package:flutter_securechat/src/onboarding/permission_service.dart';
import 'package:flutter_securechat/src/push/push_service.dart';
import 'package:flutter_securechat/src/services/app_container.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/widgets/main_shell.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app_container.dart';

/// QA 2026-10-13 T8: izin ekrani sistemde verilmis izinler icin de
/// "Izin ver" gosteriyordu.
void main() {
  testWidgets('notification permission is offered after the first sign-in', (
    tester,
  ) async {
    final base = createWidgetTestContainer();
    final session = SessionStore();
    final transport = _PermissionPushTransport();
    final coordinator = PushCoordinator(
      transport: transport,
      api: PushTokenApi(baseUrl: 'https://test.invalid'),
      session: session,
      signaling: base.signaling,
    );
    addTearDown(coordinator.close);
    final container = AppContainer.testing(
      session: session,
      conversations: base.conversations,
      crypto: base.crypto,
      signaling: base.signaling,
      chatAccessRuntime: base.chatAccessRuntime,
      callReadinessRuntime: base.callReadinessRuntime,
      pushRuntime: AppPushRuntime(coordinator: coordinator),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpWidget(SecureChatFlutterApp(container: container));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(transport.requests, 0);
    final navigator = Navigator.of(tester.element(find.byType(AuthScreen)));

    session.login(
      userId: 'me',
      displayName: 'Tester',
      phoneNumber: '+905000000000',
      accessToken: 'access',
      refreshToken: 'refresh',
    );
    navigator.pushReplacementNamed('/');
    await tester.pumpAndSettle();
    expect(find.byType(MainShell), findsOneWidget);
    expect(transport.requests, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(transport.requests, 1);
  });

  Future<_MemoryOnboarding> pump(
    WidgetTester tester,
    Set<AppPermission> granted,
  ) async {
    final onboarding = _MemoryOnboarding();
    final container = createWidgetTestContainer(
      onboardingRuntime: AppOnboardingRuntime(
        service: onboarding,
        permissions: AppPermissionService(_FixedPermissions(granted)),
      ),
    );
    await tester.pumpWidget(
      AppContainerScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('tr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          initialRoute: '/permissions',
          routes: {
            '/': (_) => const Text('next-route'),
            '/permissions': (_) => const PermissionWalkthroughScreen(),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return onboarding;
  }

  testWidgets('already granted permissions show a check, not a button', (
    tester,
  ) async {
    final onboarding = await pump(tester, {
      AppPermission.microphone,
      AppPermission.camera,
    });
    final l10n = lookupAppLocalizations(const Locale('tr'));
    expect(find.text(l10n.grant_permission), findsNWidgets(2));
    expect(find.byIcon(Icons.check_circle), findsNWidgets(2));
    // Ekran okuyucu da verilmis izni duyurur.
    expect(
      find.bySemanticsLabel(RegExp(RegExp.escape(l10n.permission_granted))),
      findsNWidgets(2),
    );
    expect(onboarding.walkthroughSeen, isFalse);
  });

  testWidgets('the walkthrough is skipped when everything is granted', (
    tester,
  ) async {
    final onboarding = await pump(tester, AppPermission.values.toSet());
    expect(find.byType(PermissionWalkthroughScreen), findsNothing);
    expect(find.text('next-route'), findsOneWidget);
    expect(onboarding.walkthroughSeen, isTrue);
  });
}

class _MemoryOnboarding implements OnboardingService {
  var walkthroughSeen = false;
  @override
  bool hasSeenReleaseNotes = false;
  @override
  Future<void> markReleaseNotesSeen() async => hasSeenReleaseNotes = true;
  @override
  bool hasSeenPhoneSharingTip = false;
  @override
  Future<void> markPhoneSharingTipSeen() async => hasSeenPhoneSharingTip = true;

  @override
  Future<bool> isIntroSeen() async => true;

  @override
  Future<bool> isPermissionWalkthroughSeen() async => walkthroughSeen;

  @override
  Future<void> markIntroSeen() async {}

  @override
  Future<void> markPermissionWalkthroughSeen() async => walkthroughSeen = true;
}

class _FixedPermissions implements AppPermissionPlatform {
  _FixedPermissions(this._granted);

  final Set<AppPermission> _granted;

  @override
  Future<Set<AppPermission>> granted() async => _granted;

  @override
  Future<bool> request(AppPermission permission) async => true;
}

class _PermissionPushTransport implements PushTransport {
  var requests = 0;

  @override
  Future<bool> requestPermission() async {
    requests++;
    return false;
  }

  @override
  Stream<String> get tokenRefreshes => const Stream.empty();

  @override
  Stream<PushWakeEvent> get foregroundMessages => const Stream.empty();

  @override
  Future<String?> getToken() async => null;

  @override
  Future<void> deleteToken() async {}
}
