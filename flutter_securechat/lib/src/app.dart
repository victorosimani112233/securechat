import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'sharing/incoming_share.dart';

import 'package:flutter/material.dart';

import 'features/auth/auth_screen.dart';
import 'features/auth/profile_completion_screen.dart';
import 'l10n/generated/app_localizations.dart';
import 'media/call_models.dart';
import 'notifications/message_notification_service.dart';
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
  OverlayEntry? _messageBubble;
  String? _messageBubbleConversationId;
  Timer? _bubbleTimer;
  final _navigatorKey = GlobalKey<NavigatorState>();
  late final _AppNavigatorObserver _navigatorObserver;
  String? _activeRoute;
  String? _pendingNotificationConversationId;
  bool _pendingCallOpen = false;
  final _fastLaunchForCall = ValueNotifier<bool>(false);
  String? _pendingIncomingCallId;
  bool _isForeground = true;
  String? _notificationPermissionAccount;

  static const _shareChannel = MethodChannel('com.elcim/share');
  int? _shareHomeEpoch;
  bool _checkingShares = false;
  bool _shareCheckRequested = false;

  bool get _canOfferShare =>
      mounted &&
      _isForeground &&
      widget.container.session.isLoggedIn &&
      (!_blocksIncomingCallRoute ||
          (_activeRoute == null &&
              _navigatorObserver.isPage &&
              _shareHomeEpoch == widget.container.session.sessionEpoch)) &&
      _activeRoute != '/profile' &&
      _activeRoute != '/calls';

  void _scheduleShareCheck() {
    if (!_canOfferShare) return;
    _shareCheckRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkShares());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _checkShares() async {
    if (_checkingShares || !_shareCheckRequested || !_canOfferShare) return;
    _checkingShares = true;
    try {
      do {
        _shareCheckRequested = false;
        final epoch = widget.container.session.sessionEpoch;
        final path = await _shareChannel.invokeMethod<String>('directory');
        if (path == null || !_canOfferShare) break;
        final batch = await IncomingShare.next(Directory(path));
        if (batch == null) continue;
        if (!_canOfferShare || widget.container.session.sessionEpoch != epoch)
          break;
        final nav = _navigatorKey.currentState!;
        final target = await pickShareConversation(
          nav.overlay!.context,
          widget.container.conversations.watchConversations(),
        );
        if (target == null ||
            !mounted ||
            widget.container.session.sessionEpoch != epoch) {
          await batch.finish();
        } else {
          unawaited(
            nav.push<void>(
              MaterialPageRoute(
                settings: RouteSettings(name: '/chat', arguments: target),
                builder: (_) =>
                    ChatScreen(sharedFiles: batch, shareSessionEpoch: epoch),
              ),
            ),
          );
          await batch.finished;
        }
        _shareCheckRequested = true;
      } while (_canOfferShare && _shareCheckRequested);
    } on MissingPluginException {
      // Desktop and widget tests don't have a system share receiver.
    } on FileSystemException {
      // The OS may evict share caches; recheck on the next resume.
    } finally {
      _checkingShares = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'ready') _scheduleShareCheck();
    });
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

    _notificationTapSubscription = notifications?.taps.listen(
      _openNotificationConversation,
    );
    _callOpenSubscription = widget.container.mediaRuntime?.calls.openRequests
        .listen((_) => _openCallScreen(immediate: true));
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    _isForeground = lifecycleState == AppLifecycleState.resumed;
    notifications?.setAppForeground(_isForeground);
    notifications?.presentInApp = _showMessageBubble;
    notifications?.dismissInApp = _dismissMessageBubbleForConversation;
    _callSessionSubscription = widget.container.mediaRuntime?.calls.sessions
        .listen(_onCallSessionChanged);
    _credentialsExpiredSubscription = widget.container.auth?.credentialsExpired
        .listen((_) => _showSessionExpired());
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = widget.container.lifecycleRuntime;
    if (!_isForeground) return;
    if (lifecycle != null) {
      _runLifecycle(lifecycle.enterForeground());
    } else {
      _runLifecycle(
        widget.container.backgroundRuntime?.runForegroundMaintenance() ??
            Future.value(),
      );
    }
  }

  /// Request permission when a signed-in user reaches the foreground home.
  /// At widget startup a newly installed app may still be awaiting sign-in.
  void _requestNotificationPermissionOnce() {
    final push = widget.container.pushRuntime;
    final session = widget.container.session;
    if (!_isForeground || push == null || !session.isLoggedIn) return;
    final userId = session.userId;
    if (userId == null || _notificationPermissionAccount == userId) return;
    _notificationPermissionAccount = userId;
    final voip = push.voip;
    if (voip != null)
      unawaited(voip.refreshRegistration().catchError((_) => false));
    final messages = push.coordinator;
    if (messages != null)
      unawaited(
        messages.requestPermissionAndRegister().catchError((_) => false),
      );
  }

  bool _showMessageBubble(LocalMessageNotification message) {
    if (!mounted ||
        !_isForeground ||
        _blocksIncomingCallRoute ||
        !widget.container.session.isLoggedIn)
      return false;
    final overlay = _navigatorKey.currentState?.overlay;
    if (overlay == null) return false;
    _dismissMessageBubble();
    final id = message.payload;
    final entry = OverlayEntry(
      builder: (context) => Positioned(
        top: MediaQuery.paddingOf(context).top + 8,
        left: 12,
        right: 12,
        child: Material(
          elevation: 5,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            key: const ValueKey('foreground-message-bubble'),
            leading: const Icon(Icons.chat_bubble_outline),
            title: Text(
              message.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              message.body,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () {
              _dismissMessageBubble();
              if (id != null) unawaited(_openNotificationConversation(id));
            },
          ),
        ),
      ),
    );
    _messageBubble = entry;
    _messageBubbleConversationId = message.payload ?? message.conversationId;
    overlay.insert(entry);
    _bubbleTimer = Timer(const Duration(seconds: 4), _dismissMessageBubble);
    return true;
  }

  void _dismissMessageBubbleForConversation(String conversationId) {
    if (_messageBubbleConversationId == conversationId) {
      _dismissMessageBubble();
    }
  }

  void _dismissMessageBubble() {
    _bubbleTimer?.cancel();
    _messageBubble?.remove();
    _messageBubble?.dispose();
    _messageBubble = null;
    _messageBubbleConversationId = null;
  }

  @override
  void dispose() {
    _shareChannel.setMethodCallHandler(null);
    _dismissMessageBubble();
    widget.container.notificationRuntime?.coordinator.presentInApp = null;
    widget.container.notificationRuntime?.coordinator.dismissInApp = null;
    _settingsSubscription?.cancel();
    _notificationTapSubscription?.cancel();
    _callOpenSubscription?.cancel();
    _callSessionSubscription?.cancel();
    _credentialsExpiredSubscription?.cancel();
    _fastLaunchForCall.dispose();
    _navigatorObserver.dispose();
    _runLifecycle(widget.container.dispose());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      _scheduleShareCheck();
      if (_activeRoute == '/') _requestNotificationPermissionOnce();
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
      _dismissMessageBubble();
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
          '/launch': (_) => LaunchScreen(
            skipSplash: _fastLaunchForCall,
            onImmediateCallOpen: () => _openCallScreen(immediate: true),
          ),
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
            builder: (_) => LaunchScreen(
              skipSplash: _fastLaunchForCall,
              onImmediateCallOpen: () => _openCallScreen(immediate: true),
            ),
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

  void _openCallScreen({bool immediate = false}) {
    if (!mounted || _activeRoute == '/calls') return;
    if (_blocksIncomingCallRoute) {
      _pendingCallOpen = true;
      if (immediate) _fastLaunchForCall.value = true;
      return;
    }
    _pendingCallOpen = false;
    _fastLaunchForCall.value = false;
    if (immediate) {
      _navigatorKey.currentState?.push<void>(
        PageRouteBuilder<void>(
          settings: const RouteSettings(name: '/calls'),
          transitionDuration: Duration.zero,
          reverseTransitionDuration: const Duration(milliseconds: 200),
          pageBuilder: (_, _, _) => const CallScreen(),
        ),
      );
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
    if (routeName == '/')
      _shareHomeEpoch = widget.container.session.sessionEpoch;
    _scheduleShareCheck();
    _dismissMessageBubble();
    if (routeName == '/') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _activeRoute == '/')
          _requestNotificationPermissionOnce();
      });
    }
    _scheduleIncomingCallOpen();
    if (_blocksIncomingCallRoute) return;
    final pending = _pendingNotificationConversationId;
    final openCall = _pendingCallOpen;
    _pendingCallOpen = false;
    if (pending != null) _pendingNotificationConversationId = null;
    if (pending == null && !openCall) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (openCall) {
        _openCallScreen(immediate: true);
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
  bool isPage = false;

  void _setActiveRoute(Route<dynamic>? route) {
    isPage = route is PageRoute;
    final routeName = route?.settings.name;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      activeRoute.value = routeName;
    });
    onRouteChanged(routeName);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _setActiveRoute(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _setActiveRoute(previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _setActiveRoute(newRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _setActiveRoute(previousRoute);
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
