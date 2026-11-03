import 'dart:async';

import 'package:flutter/material.dart';

import 'features/auth/auth_screen.dart';
import 'features/auth/profile_completion_screen.dart';
import 'l10n/generated/app_localizations.dart';
import 'media/call_models.dart';
import 'features/backup/backup_screen.dart';
import 'features/calls/call_screen.dart';
import 'features/calls/call_readiness_screen.dart';
import 'features/calls/ongoing_call_bar.dart';
import 'features/chat/chat_screen.dart';
import 'features/chat/chat_info_screen.dart';
import 'features/chat/peer_identity_review_screen.dart';
import 'features/contacts/contacts_screen.dart';
import 'features/export/export_history_screen.dart';
import 'features/groups/group_info_screen.dart';
import 'features/onboarding/launch_flow.dart';
import 'features/bulk/bulk_message_screen.dart';
import 'features/settings/about_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/settings/auto_download_screen.dart';
import 'features/settings/storage_usage_screen.dart';
import 'features/scheduled/scheduled_messages_screen.dart';
import 'core/models.dart';
import 'services/app_container.dart';
import 'settings/settings_service.dart';
import 'theme/secure_chat_theme.dart';
import 'widgets/main_shell.dart';

class SecureChatFlutterApp extends StatefulWidget {
  const SecureChatFlutterApp({super.key, required this.container});

  final AppContainer container;

  @override
  State<SecureChatFlutterApp> createState() => _SecureChatFlutterAppState();
}

class _SecureChatFlutterAppState extends State<SecureChatFlutterApp>
    with WidgetsBindingObserver {
  StreamSubscription<AppSettingsState>? _settingsSubscription;
  StreamSubscription<String>? _notificationTapSubscription;
  StreamSubscription<void>? _callOpenSubscription;
  StreamSubscription<CallSession?>? _callSessionSubscription;
  StreamSubscription<void>? _credentialsExpiredSubscription;
  late ThemeMode _themeMode;
  Locale? _locale;
  final _navigatorKey = GlobalKey<NavigatorState>();
  late final _AppNavigatorObserver _navigatorObserver;
  String? _activeRoute;
  String? _pendingNotificationConversationId;
  bool _pendingCallOpen = false;
  String? _pendingIncomingCallId;
  bool _isForeground = true;

  @override
  void initState() {
    super.initState();
    _themeMode = _themeModeFor(
      widget.container.settingsRuntime?.service.current.theme ??
          AppThemePreference.system,
    );
    _locale = _localeFor(
      widget.container.settingsRuntime?.service.current.language ??
          _languagePreferenceFor(widget.container.session.languagePreference),
    );
    _navigatorObserver = _AppNavigatorObserver(_onRouteChanged);
    _settingsSubscription = widget.container.settingsRuntime?.service.states
        .listen((settings) {
          if (!mounted) return;
          setState(() {
            _themeMode = _themeModeFor(settings.theme);
            _locale = _localeFor(settings.language);
          });
        });
    final notifications = widget.container.notificationRuntime?.coordinator;
    notifications?.setAppForeground(true);
    _notificationTapSubscription = notifications?.taps.listen(
      _openNotificationConversation,
    );
    _callOpenSubscription = widget.container.mediaRuntime?.calls.openRequests
        .listen((_) => _openCallScreen());
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    _isForeground =
        lifecycleState == null || lifecycleState == AppLifecycleState.resumed;
    _callSessionSubscription = widget.container.mediaRuntime?.calls.sessions
        .listen(_onCallSessionChanged);
    _credentialsExpiredSubscription = widget.container.auth?.credentialsExpired
        .listen((_) => _showSessionExpired());
    WidgetsBinding.instance.addObserver(this);
    _requestNotificationPermissionOnce();
    final lifecycle = widget.container.lifecycleRuntime;
    if (lifecycle != null) {
      _runLifecycle(lifecycle.enterForeground());
    } else {
      _runLifecycle(
        widget.container.backgroundRuntime?.runForegroundMaintenance() ??
            Future.value(),
      );
    }
  }

  /// Bildirim iznini bir kez ister.
  ///
  /// `AppPermission.notifications` tanimliydi ama hicbir yerden
  /// cagrilmiyordu; sonucta iOS'ta izin HIC istenmiyordu. Izin olmayinca
  /// APNs jetonu olusmuyor, `FirebaseMessaging.getToken()`
  /// `FirebaseException` atiyor ve sunucuda FCM kaydi ile push ipucu
  /// anahtari hic yaratilmiyordu: iOS'ta mesaj bildirimi gelmiyor, arama
  /// push'unun ipucu bos (`hint=false`) geliyor ve arayan kimligi
  /// cozulemiyor. VoIP aramasinin calmasi bunu gizliyordu -- PushKit
  /// bildirim izni gerektirmiyor.
  ///
  /// Sistem istemi yalniz bir kez cikar; reddedilirse tekrar sorulmaz ve
  /// bu cagri sessizce false doner.
  void _requestNotificationPermissionOnce() {
    final coordinator = widget.container.pushRuntime?.coordinator;
    if (coordinator == null) return;
    if (widget.container.session.userId == null) return;
    unawaited(
      coordinator.requestPermissionAndRegister().catchError(
        (Object _, StackTrace __) => false,
      ),
    );
  }

  @override
  void dispose() {
    _settingsSubscription?.cancel();
    _notificationTapSubscription?.cancel();
    _callOpenSubscription?.cancel();
    _callSessionSubscription?.cancel();
    _credentialsExpiredSubscription?.cancel();
    _navigatorObserver.dispose();
    _runLifecycle(widget.container.dispose());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      _onCallSessionChanged(
        widget.container.mediaRuntime?.calls.currentSession,
      );
      widget.container.notificationRuntime?.coordinator.setAppForeground(true);
      _runLifecycle(
        widget.container.lifecycleRuntime?.enterForeground() ?? Future.value(),
      );
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isForeground = false;
      widget.container.notificationRuntime?.coordinator.setAppForeground(false);
      _runLifecycle(
        widget.container.lifecycleRuntime?.enterBackground() ?? Future.value(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppContainerScope(
      container: widget.container,
      child: MaterialApp(
        navigatorKey: _navigatorKey,
        navigatorObservers: [_navigatorObserver],
        title: 'Elcim',
        locale: _locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        debugShowCheckedModeBanner: false,
        theme: SecureChatTheme.light(),
        darkTheme: SecureChatTheme.dark(),
        themeMode: _themeMode,
        builder: (context, child) {
          final calls = widget.container.mediaRuntime?.calls;
          return OngoingCallAppFrame(
            activeRoute: _navigatorObserver.activeRoute,
            initialSession: calls?.currentSession,
            sessions: calls?.sessions,
            onReturnToCall: _openCallScreen,
            child: child ?? const SizedBox.shrink(),
          );
        },
        routes: {
          '/launch': (_) => const LaunchScreen(),
          '/onboarding': (_) => const OnboardingScreen(),
          '/permissions': (_) => const PermissionWalkthroughScreen(),
          '/auth': (_) => const AuthScreen(),
          '/': (_) => const MainShell(),
          '/profile': (_) => const ProfileCompletionScreen(),
          '/chat': (_) => const ChatScreen(),
          '/contacts': (_) => const ContactsScreen(),
          '/calls': (_) => const CallScreen(),
          '/call-readiness': (_) => const CallReadinessScreen(),
          '/settings': (_) => const SettingsScreen(),
          '/scheduled-messages': (_) => const ScheduledMessagesScreen(),
          '/backup': (_) => const BackupScreen(),
          '/export-history': (_) => const ExportHistoryScreen(),
          '/auto-download': (_) => const AutoDownloadScreen(),
          '/bulk-message': (_) => const BulkMessageScreen(),
          '/storage-usage': (_) => const StorageUsageScreen(),
          '/about': (_) => const AboutScreen(),
        },
        // The routes map creates Route<dynamic>; these callers await typed results.
        onGenerateRoute: (settings) => switch (settings.name) {
          '/chat-info' => MaterialPageRoute<ChatInfoResult>(
            settings: settings,
            builder: (context) => ChatInfoScreen(
              identityReviewStrings: PeerIdentityReviewStrings.localized(
                context,
              ),
            ),
          ),
          '/group-info' => MaterialPageRoute<Object?>(
            settings: settings,
            builder: (_) => const GroupInfoScreen(),
          ),
          _ => null,
        },
        initialRoute: '/launch',
        onGenerateInitialRoutes: (_) => [
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: '/launch'),
            builder: (_) => const LaunchScreen(),
          ),
        ],
      ),
    );
  }

  Future<void> _openNotificationConversation(String conversationId) async {
    if (conversationId.isEmpty) return;
    if (_activeRoute == null || _activeRoute == '/launch') {
      _pendingNotificationConversationId = conversationId;
      return;
    }
    final conversations = await widget.container.conversations
        .watchConversations()
        .first;
    final conversation = conversations.where(
      (item) => item.id == conversationId || item.peerId == conversationId,
    );
    final selected = conversation.isEmpty
        ? Conversation(
            id: conversationId,
            peerId: conversationId,
            peerName: conversationId,
            peerPhone: '',
          )
        : conversation.first;
    if (!mounted) return;
    _navigatorKey.currentState?.pushNamed('/chat', arguments: selected);
  }

  void _openCallScreen() {
    if (!mounted || _activeRoute == '/calls') return;
    if (_activeRoute == null || _activeRoute == '/launch') {
      _pendingCallOpen = true;
      return;
    }
    _navigatorKey.currentState?.pushNamed('/calls');
  }

  void _onCallSessionChanged(CallSession? session) {
    _pendingIncomingCallId = _isIncomingRinging(session)
        ? session!.callId
        : null;
    _scheduleIncomingCallOpen();
  }

  void _scheduleIncomingCallOpen() {
    final callId = _pendingIncomingCallId;
    if (callId == null || !_isForeground || _blocksIncomingCallRoute) return;
    // Launch routing and native notification actions can complete in the same
    // frame. Recheck the live session before navigating, never auto-answer.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_isForeground ||
          _blocksIncomingCallRoute ||
          _pendingIncomingCallId != callId)
        return;
      final session = widget.container.mediaRuntime?.calls.currentSession;
      if (!_isIncomingRinging(session) || session!.callId != callId) return;
      _pendingIncomingCallId = null;
      _openCallScreen();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Sunucu oturumu kalici olarak reddetti (QA 2026-10-12 R1): giris
  /// ekranina don. Yerel veri silinmez; ayni hesapla giris onu korur.
  void _showSessionExpired() {
    if (!mounted || const {'/auth', '/launch'}.contains(_activeRoute)) return;
    _navigatorKey.currentState?.pushNamedAndRemoveUntil('/auth', (_) => false);
  }

  bool get _blocksIncomingCallRoute => const <String?>{
    null,
    '/launch',
    '/onboarding',
    '/permissions',
    '/auth',
  }.contains(_activeRoute);

  bool _isIncomingRinging(CallSession? session) =>
      session?.direction == CallDirection.incoming &&
      session?.state == CallState.ringing;

  void _onRouteChanged(String? routeName) {
    _activeRoute = routeName;
    _scheduleIncomingCallOpen();
    if (routeName == null || routeName == '/launch') return;
    final pending = _pendingNotificationConversationId;
    final openCall = _pendingCallOpen;
    _pendingCallOpen = false;
    if (pending != null) _pendingNotificationConversationId = null;
    if (pending == null && !openCall) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (openCall) {
        _openCallScreen();
      } else if (pending != null) {
        unawaited(_openNotificationConversation(pending));
      }
    });
  }
}

class _AppNavigatorObserver extends NavigatorObserver {
  _AppNavigatorObserver(this.onRouteChanged);

  final ValueChanged<String?> onRouteChanged;
  final activeRoute = ValueNotifier<String?>(null);
  bool _disposed = false;

  /// Navigator gozlemci callback'leri `_flushHistoryUpdates` icinde senkron
  /// calisir; bu da route geri yukleme sirasinda build fazina denk gelebilir.
  /// Bildirimi kare sonuna erteleyerek `ValueListenableBuilder` dinleyicisinin
  /// build sirasinda `setState` cagirmasi engellenir.
  void _setActiveRoute(String? routeName) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      activeRoute.value = routeName;
    });
    onRouteChanged(routeName);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _setActiveRoute(route.settings.name);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _setActiveRoute(previousRoute?.settings.name);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _setActiveRoute(newRoute?.settings.name);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _setActiveRoute(previousRoute?.settings.name);
  }

  void dispose() {
    _disposed = true;
    activeRoute.dispose();
  }
}

ThemeMode _themeModeFor(AppThemePreference preference) => switch (preference) {
  AppThemePreference.light => ThemeMode.light,
  AppThemePreference.dark => ThemeMode.dark,
  AppThemePreference.system => ThemeMode.system,
};

Locale? _localeFor(AppLanguagePreference preference) => switch (preference) {
  AppLanguagePreference.tr => const Locale('tr'),
  AppLanguagePreference.en => const Locale('en'),
  AppLanguagePreference.de => const Locale('de'),
  AppLanguagePreference.ar => const Locale('ar'),
  AppLanguagePreference.system => null,
};

AppLanguagePreference _languagePreferenceFor(String value) => switch (value) {
  'tr' => AppLanguagePreference.tr,
  'en' => AppLanguagePreference.en,
  'de' => AppLanguagePreference.de,
  'ar' => AppLanguagePreference.ar,
  _ => AppLanguagePreference.system,
};

void _runLifecycle(Future<void> operation) {
  unawaited(operation.catchError((_) {}));
}
