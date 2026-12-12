import 'package:flutter/material.dart';

import '../calls/call_history_service.dart';
import '../features/calls/call_history_screen.dart';
import '../features/contacts/contacts_screen.dart';
import '../features/conversations/conversations_screen.dart';
import '../features/settings/settings_screen.dart';
import '../l10n/l10n.dart';
import '../services/app_container.dart';
import '../services/conversation_repository.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;
  int _settledIndex = 0;
  late final PageController _pages;
  ConversationRepository? _repository;
  Stream<int>? _unreadCounts;
  CallHistoryService? _history;
  Stream<int>? _missedCounts;
  int? _swipePointer;
  Offset? _swipeOrigin;
  int _swipeOriginPage = 0;

  List<Widget> get _screens => [
    const ConversationsScreen(embedded: true),
    CallHistoryScreen(embedded: true, active: _settledIndex == 1),
    ContactsScreen(embedded: true, active: _settledIndex == 2),
    const SettingsScreen(embedded: true),
  ];

  @override
  void initState() {
    super.initState();
    _pages = PageController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final container = AppContainerScope.of(context);
    final history = container.mediaRuntime?.callHistory;
    if (!identical(_history, history)) {
      _history = history;
      _missedCounts = history?.watchUnseenMissedCount();
    }
    final repository = container.conversations;
    if (identical(repository, _repository)) return;
    _repository = repository;
    _unreadCounts = repository.watchConversations().map((conversations) {
      return conversations.fold<int>(
        0,
        (total, conversation) => total + conversation.unreadCount,
      );
    }).distinct();
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _select(int value) async {
    if (!_pages.hasClients) return;
    if (value == _index && !_pages.position.isScrollingNotifier.value) return;
    FocusScope.of(context).unfocus();
    // Intermediate tabs have visibility effects (discovery and missed calls).
    if ((value - _pages.page!).abs() > 1) {
      _pages.jumpToPage(value);
      return;
    }
    await _pages.animateToPage(
      value,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  bool _onPageSettled(ScrollEndNotification notification) {
    final metrics = notification.metrics;
    if (notification.depth == 0 && metrics is PageMetrics) {
      final page = metrics.page?.round();
      if (page != null && page != _settledIndex) {
        setState(() => _settledIndex = page);
      }
    }
    return false;
  }

  void _rememberSwipe(PointerDownEvent event) {
    if (_swipePointer != null) return;
    _swipePointer = event.pointer;
    _swipeOrigin = event.position;
    _swipeOriginPage = _index;
  }

  void _completeSwipe(PointerUpEvent event) {
    if (_swipePointer != event.pointer || _swipeOrigin == null) return;
    final delta = event.position - _swipeOrigin!;
    final origin = _swipeOrigin!;
    final originPage = _swipeOriginPage;
    _clearSwipe();
    if (delta.dx.abs() < 72 || delta.dx.abs() <= delta.dy.abs() * 1.25) {
      return;
    }
    // PageView normally owns horizontal gestures. This raw-pointer path is
    // only an edge fallback for children such as a horizontal Dismissible;
    // limiting it to the edge prevents a chat archive/delete swipe from also
    // changing the selected tab.
    final width = MediaQuery.sizeOf(context).width;
    final direction = Directionality.of(context);
    final forward = direction == TextDirection.ltr
        ? delta.dx < 0
        : delta.dx > 0;
    final fromForwardEdge = direction == TextDirection.ltr
        ? origin.dx >= width - 72
        : origin.dx <= 72;
    final fromBackEdge = direction == TextDirection.ltr
        ? origin.dx <= 72
        : origin.dx >= width - 72;
    if ((forward && !fromForwardEdge) || (!forward && !fromBackEdge)) return;
    final target = (originPage + (forward ? 1 : -1)).clamp(
      0,
      _screens.length - 1,
    );
    if (target != originPage) _select(target);
  }

  void _cancelSwipe(PointerCancelEvent event) {
    if (_swipePointer == event.pointer) _clearSwipe();
  }

  void _clearSwipe() {
    _swipePointer = null;
    _swipeOrigin = null;
  }

  @override
  Widget build(BuildContext context) {
    final screens = _screens;
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _index != 0) _select(0);
      },
      child: Scaffold(
        body: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _rememberSwipe,
          onPointerUp: _completeSwipe,
          onPointerCancel: _cancelSwipe,
          child: NotificationListener<ScrollEndNotification>(
            onNotification: _onPageSettled,
            child: PageView.builder(
              key: const ValueKey('main-horizontal-pager'),
              controller: _pages,
              itemCount: screens.length,
              allowImplicitScrolling: true,
              physics: const PageScrollPhysics(),
              onPageChanged: (value) {
                // Swipes also leave kept-alive inputs behind on the previous tab.
                FocusScope.of(context).unfocus();
                setState(() => _index = value);
              },
              itemBuilder: (_, index) => _KeepAlivePage(
                child: ExcludeFocus(
                  // Dialog dismissal must not restore focus to an offscreen input.
                  excluding: index != _index,
                  child: screens[index],
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: StreamBuilder<int>(
          stream: _unreadCounts,
          builder: (context, snapshot) {
            final unreadCount = snapshot.data ?? 0;
            Widget chatsIcon(IconData icon) => Badge(
              label: Text('$unreadCount'),
              isLabelVisible: unreadCount > 0,
              child: Icon(icon),
            );
            return NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: _select,
              destinations: [
                NavigationDestination(
                  icon: chatsIcon(Icons.chat_bubble_outline),
                  selectedIcon: chatsIcon(Icons.chat_bubble),
                  label: context.l10n.nav_chats,
                ),
                NavigationDestination(
                  icon: _missedCallIcon(),
                  label: context.l10n.nav_calls,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.contacts_outlined),
                  selectedIcon: const Icon(Icons.contacts),
                  label: context.l10n.nav_contacts,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.settings_outlined),
                  selectedIcon: const Icon(Icons.settings),
                  label: context.l10n.settings_title,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _missedCallIcon() => StreamBuilder<int>(
    key: ObjectKey(_missedCounts),
    stream: _missedCounts,
    builder: (_, snapshot) {
      final count = snapshot.data ?? 0;
      return Badge.count(
        count: count,
        isLabelVisible: count > 0,
        child: Icon(_index == 1 ? Icons.call : Icons.call_outlined),
      );
    },
  );
}

class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
