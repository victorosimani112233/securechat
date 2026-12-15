import 'dart:async';

import 'package:flutter/material.dart';

import '../../calls/call_readiness_service.dart';
import '../../chat/conversation_preview.dart';
import '../../core/models.dart';
import '../../core/relisten_stream.dart';
import '../../l10n/l10n.dart';
import '../../services/app_container.dart';
import '../../services/app_connection_status.dart';
import '../../services/identity_recovery_status.dart';
import '../../services/conversation_repository.dart';
import '../../widgets/avatar.dart';
import '../../widgets/azure_backdrop.dart';
import '../../widgets/haptics.dart';
import '../../widgets/azure_empty_state.dart';
import '../auth/recovery_enrollment_screen.dart';
import '../auth/recovery_login_screen.dart';
import '../contacts/contacts_screen.dart';
import '../contacts/create_group_flow.dart';
import '../chat/starred_messages_screen.dart';

enum ConversationFilter { none, unread, groups, favorites }

enum _ConversationMenuAction {
  notes,
  newChat,
  newGroup,
  bulk,
  scheduled,
  starred,
}

class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  ConversationFilter _filter = ConversationFilter.none;
  final _searchFocus = FocusNode();
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  String _query = '';
  _MessageFilter _messageFilter = const _MessageFilter();
  List<Conversation> _searchConversations = const [];
  int _searchGeneration = 0;
  bool _searchVisible = false;
  bool _showArchived = false;
  final _swipeThresholds = <String>{};
  List<LocalMessage> _globalResults = const [];
  Future<CallReadinessState>? _readiness;
  Future<bool?>? _recoveryBound;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _readiness ??= AppContainerScope.of(
      context,
    ).callReadinessRuntime.service.refresh();
    _recoveryBound ??= _loadRecoveryBound();
  }

  /// Kurtarma e-postasi bagli mi; sorgulanamazsa null (serit gosterilmez).
  Future<bool?> _loadRecoveryBound() async {
    final recovery = AppContainerScope.of(context).auth?.recovery;
    if (recovery == null) return null;
    try {
      return await recovery.getEnrollmentStatus().timeout(
        const Duration(seconds: 8),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// Akislar ekran basina bir kez kurulur; `build` icinde her seferinde
  /// yeni akis vermek her setState'te (arama, filtre) aboneligi yeniliyor ve
  /// sohbet listesini bastan hesaplatiyordu.
  AppContainer? _streamsOwner;
  late Stream<AppConnectionStatus> _statusStream;
  late Stream<List<Conversation>> _conversationStream;
  Stream<Map<String, bool>>? _typingStream;

  void _ensureStreams(AppContainer container) {
    if (identical(_streamsOwner, container)) return;
    _streamsOwner = container;
    _statusStream = relistenable(() => container.connectionStatus.statuses);
    _conversationStream = relistenable(
      container.conversations.watchConversations,
    );
    final typing = container.networkRuntime?.incomingMessages;
    _typingStream = typing == null
        ? null
        : relistenable(() => typing.typingStates);
  }

  @override
  Widget build(BuildContext context) {
    final container = AppContainerScope.of(context);
    final repo = container.conversations;
    final connectionStatus = container.connectionStatus;
    _ensureStreams(container);
    return StreamBuilder<AppConnectionStatus>(
      stream: _statusStream,
      initialData: connectionStatus.current,
      builder: (context, statusSnapshot) {
        final status = statusSnapshot.data ?? connectionStatus.current;
        return AzureBackdrop(
          child: Scaffold(
            appBar: AppBar(
              automaticallyImplyLeading: !widget.embedded,
              title: Semantics(
                label: context.l10n.conversations_title,
                header: true,
                excludeSemantics: true,
                child: const AzureBrandTitle(),
              ),
              actions: [
                if (!status.isConnected)
                  IconButton(
                    key: const ValueKey('conversation-connection-status'),
                    tooltip: context.l10n.cd_connection_status,
                    onPressed: () =>
                        _showConnectionStatus(connectionStatus, status),
                    icon: Icon(
                      _connectionIcon(status.phase),
                      color: _connectionColor(context, status.phase),
                    ),
                  ),
                Semantics(
                  label: context.l10n.cd_search,
                  button: true,
                  excludeSemantics: true,
                  child: IconButton(
                    key: const ValueKey('conversation-search-toggle'),
                    tooltip: context.l10n.cd_search,
                    onPressed: () => _toggleSearch(repo),
                    icon: Icon(_searchVisible ? Icons.close : Icons.search),
                  ),
                ),
                Semantics(
                  label: context.l10n.cd_more,
                  button: true,
                  excludeSemantics: true,
                  child: PopupMenuButton<_ConversationMenuAction>(
                    key: const ValueKey('conversation-more-menu'),
                    tooltip: context.l10n.cd_more,
                    icon: const Icon(Icons.more_vert),
                    onSelected: _handleMenu,
                    itemBuilder: (context) => [
                      if (repo is StorageConversationRepository &&
                          container.session.userId != null)
                        _menuItem(
                          _ConversationMenuAction.notes,
                          Icons.bookmark_add_outlined,
                          context.l10n.personal_notes,
                        ),
                      _menuItem(
                        _ConversationMenuAction.starred,
                        Icons.star_outline,
                        context.l10n.starred_messages,
                      ),
                      _menuItem(
                        _ConversationMenuAction.newChat,
                        Icons.person_add_outlined,
                        context.l10n.conv_new_chat,
                      ),
                      _menuItem(
                        _ConversationMenuAction.newGroup,
                        Icons.group_add_outlined,
                        context.l10n.conv_new_group,
                      ),
                      _menuItem(
                        _ConversationMenuAction.bulk,
                        Icons.forum_outlined,
                        context.l10n.conv_bulk_message,
                      ),
                      _menuItem(
                        _ConversationMenuAction.scheduled,
                        Icons.edit_calendar_outlined,
                        context.l10n.conv_scheduled_messages,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            body: StreamBuilder<List<Conversation>>(
              stream: _conversationStream,
              builder: (context, conversationSnapshot) {
                final all = conversationSnapshot.data ?? const <Conversation>[];
                final active = all
                    .where((conversation) => !conversation.isArchived)
                    .toList(growable: false);
                final archived = all
                    .where((conversation) => conversation.isArchived)
                    .toList(growable: false);
                _searchConversations = all;
                final source = _showArchived ? archived : active;
                final filtered = _applyFilter(source);
                return StreamBuilder<Map<String, bool>>(
                  stream: _typingStream,
                  initialData: const {},
                  builder: (context, typingSnapshot) => _content(
                    container: container,
                    repo: repo,
                    all: all,
                    filtered: filtered,
                    archived: archived,
                    typing: typingSnapshot.data ?? const {},
                    loading:
                        conversationSnapshot.connectionState ==
                            ConnectionState.waiting &&
                        !conversationSnapshot.hasData,
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _content({
    required AppContainer container,
    required ConversationRepository repo,
    required List<Conversation> all,
    required List<Conversation> filtered,
    required List<Conversation> archived,
    required Map<String, bool> typing,
    required bool loading,
  }) {
    final names = {
      for (final conversation in all) conversation.id: conversation,
    };
    // A conversation can be locked or deleted after the asynchronous search.
    final visibleResults = _globalResults
        .where(
          (m) =>
              names[m.conversationId]?.isLocked == false &&
              !m.isViewOnce &&
              !m.isDeleted,
        )
        .toList(growable: false);
    return Column(
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: !_searchVisible
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    key: const ValueKey('conversation-global-search'),
                    controller: _searchController,
                    focusNode: _searchFocus,
                    onChanged: (value) => _updateQuery(repo, value),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      prefixIcon: repo is! StorageConversationRepository
                          ? const Icon(Icons.search)
                          : IconButton(
                              tooltip: context.l10n.search_filters,
                              icon: Badge(
                                isLabelVisible: _messageFilter.used,
                                child: const Icon(Icons.tune),
                              ),
                              onPressed: () async {
                                final result =
                                    await showModalBottomSheet<_MessageFilter>(
                                      context: context,
                                      isScrollControlled: true,
                                      useSafeArea: true,
                                      builder: (_) => _SearchOptions(
                                        _messageFilter,
                                        all,
                                        container.session.userId,
                                      ),
                                    );
                                if (!mounted || result == null) return;
                                _messageFilter = result;
                                _updateQuery(repo, _query);
                              },
                            ),
                      hintText: context.l10n.conversations_search,
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: context.l10n.clear_search,
                              onPressed: () {
                                _searchController.clear();
                                _updateQuery(repo, '');
                              },
                              icon: const Icon(Icons.close),
                            ),
                    ),
                  ),
                ),
        ),
        if (_showArchived) _archivedHeader(archived.length) else _filterBar(),
        Expanded(
          child: loading
              ? const _ConversationShimmerList()
              : ListView(
                  key: ValueKey(
                    _showArchived
                        ? 'archived-conversation-list'
                        : 'active-conversation-list',
                  ),
                  // Alt gezinme cubugu Scaffold tarafindan zaten paylanir
                  // (extendBody kapali) ve ekranda yuzen bir oge yok; 112 px
                  // liste sonunda olu bosluk biraktiriyordu.
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                  children: [
                    if (!_showArchived) _identityRecoveryBanner(),
                    if (!_showArchived) _recoveryBanner(),
                    if (!_showArchived) _readinessBanner(),
                    if (!_showArchived &&
                        archived.isNotEmpty &&
                        _query.isEmpty &&
                        _filter == ConversationFilter.none) ...[
                      _archiveBanner(archived.length),
                      const SizedBox(height: 8),
                    ],
                    if (filtered.isEmpty && visibleResults.isEmpty)
                      _emptyState(
                        firstChat:
                            all.isEmpty &&
                            !_showArchived &&
                            !_searchVisible &&
                            _filter == ConversationFilter.none,
                        searching:
                            _query.isNotEmpty ||
                            _filter != ConversationFilter.none,
                      ),
                    for (final conversation in filtered) ...[
                      _conversationCard(
                        repo,
                        conversation,
                        typing[conversation.peerId] == true,
                      ),
                      const SizedBox(height: 7),
                    ],
                    if (!_showArchived &&
                        (_query.trim().length >= 2 || _messageFilter.used) &&
                        visibleResults.isNotEmpty) ...[
                      _messageSearchHeader(visibleResults.length),
                      for (final message in visibleResults) ...[
                        _messageSearchResult(
                          message,
                          names[message.conversationId],
                        ),
                        const SizedBox(height: 7),
                      ],
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  /// Sunucu bu cihazin kimligini hesaba ait saymiyor: mesajlar gelmez.
  /// Sessiz kalmak yerine kullaniciyi e-postayla kurtarmaya yonlendirir (QA
  /// 2026-10-13 T5 madde 3).
  Widget _identityRecoveryBanner() => ValueListenableBuilder<bool>(
    valueListenable: identityRecoveryNeeded,
    builder: (context, needed, _) {
      if (!needed) return const SizedBox.shrink();
      final scheme = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: AzureGlassPanel(
          padding: EdgeInsets.zero,
          child: ListTile(
            key: const ValueKey('conversation-identity-recovery'),
            leading: Icon(Icons.gpp_maybe_outlined, color: scheme.error),
            title: Text(context.l10n.identity_recovery_banner),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const RecoveryLoginScreen(),
              ),
            ),
          ),
        ),
      );
    },
  );

  /// Kurtarma e-postasi olmayan hesap cikista ya da oturum kaybinda kalici
  /// olarak kaybolur; kullanici bunu hesap kaybolmadan once gormeli (QA
  /// 2026-10-13 R3 madde 5). Serit kapatilamaz, bag kurulunca kaybolur.
  Widget _recoveryBanner() {
    return FutureBuilder<bool?>(
      future: _recoveryBound,
      builder: (context, snapshot) {
        if (snapshot.data != false) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: AzureGlassPanel(
            padding: EdgeInsets.zero,
            child: ListTile(
              key: const ValueKey('conversation-recovery-reminder'),
              leading: Icon(Icons.alternate_email, color: scheme.error),
              title: Text(context.l10n.recovery_reminder_banner),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RecoveryEnrollmentScreen(),
                  ),
                );
                if (!mounted) return;
                setState(() => _recoveryBound = _loadRecoveryBound());
              },
            ),
          ),
        );
      },
    );
  }

  Widget _readinessBanner() {
    return FutureBuilder<CallReadinessState>(
      future: _readiness,
      builder: (context, snapshot) {
        final state = snapshot.data;
        if (state == null || state.allGranted) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: AzureGlassPanel(
            padding: EdgeInsets.zero,
            child: ListTile(
              key: const ValueKey('conversation-call-readiness'),
              leading: Icon(
                Icons.phone_callback_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.l10n.calls_readiness_missing),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/call-readiness'),
            ),
          ),
        );
      },
    );
  }

  Widget _archiveBanner(int count) => AzureGlassPanel(
    padding: EdgeInsets.zero,
    child: ListTile(
      key: const ValueKey('conversation-archive-banner'),
      leading: CircleAvatar(
        backgroundColor: Theme.of(
          context,
        ).colorScheme.primary.withValues(alpha: .12),
        child: Icon(
          Icons.archive_outlined,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
      title: Text(context.l10n.conversations_archived_title),
      trailing: Badge(label: Text('$count')),
      onTap: () => setState(() => _showArchived = true),
    ),
  );

  Widget _archivedHeader(int count) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 4, 16, 4),
    child: Row(
      children: [
        IconButton(
          tooltip: context.l10n.nav_back,
          onPressed: () => setState(() => _showArchived = false),
          icon: const Icon(Icons.arrow_back),
        ),
        Expanded(
          child: Text(
            context.l10n.conversations_archived_title,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        Badge(label: Text('$count')),
      ],
    ),
  );

  Widget _emptyState({required bool searching, required bool firstChat}) =>
      AzureEmptyState(
        icon: searching ? Icons.search_off : Icons.forum_outlined,
        title: searching
            ? context.l10n.conversations_no_results
            : context.l10n.no_chats_yet,
        message: searching
            ? context.l10n.conversations_no_results_body
            : firstChat
            ? null
            : context.l10n.conversations_empty_body,
        action: firstChat
            ? FilledButton.icon(
                key: const ValueKey('start-first-chat'),
                onPressed: () => _handleMenu(_ConversationMenuAction.newChat),
                icon: const Icon(Icons.edit_outlined),
                label: Text(context.l10n.guide_first_chat),
              )
            : null,
        topPadding: 88,
      );

  Widget _conversationCard(
    ConversationRepository repo,
    Conversation conversation,
    bool typing,
  ) {
    // Kilitli sohbetin taslagi da gizli kalir.
    final draft = conversation.isLocked ? null : conversation.draft;
    final subtitle = typing
        ? context.l10n.conversation_typing
        : conversation.isLocked
        ? context.l10n.conversation_locked_preview
        : draft != null
        ? context.l10n.conversation_draft_preview(
            draft.replaceAll(RegExp(r'\s+'), ' ').trim(),
          )
        : conversation.lastMessageType == MessageContentType.poll &&
              conversation.lastMessage != viewOncePreviewLabel
        ? context.l10n.poll
        : _displayLastMessage(conversation.lastMessage ?? '');
    final scheme = Theme.of(context).colorScheme;
    return AzureGlassPanel(
      padding: EdgeInsets.zero,
      radius: 16,
      // Kart zeminden ayrilir. Onceden her sey ayni duzlemdeydi ve sohbetler
      // arka plandan yalnizca 1 px cerceveyle ayirt ediliyordu.
      elevation: conversation.hasUnread ? 3 : 1,
      borderColor: conversation.hasUnread
          ? scheme.primary.withValues(alpha: .45)
          : null,
      child: Dismissible(
        key: ValueKey('conversation-${conversation.id}'),
        dismissThresholds: const {
          DismissDirection.startToEnd: .5,
          DismissDirection.endToStart: .5,
        },
        onUpdate: (details) {
          if (details.reached) {
            if (_swipeThresholds.add(conversation.id)) {
              unawaited(SecureChatHaptics.light());
            }
          } else {
            _swipeThresholds.remove(conversation.id);
          }
        },
        background: _swipeBackground(
          alignment: Alignment.centerLeft,
          icon: conversation.isArchived ? Icons.unarchive : Icons.archive,
          label: conversation.isArchived
              ? context.l10n.archive_remove
              : context.l10n.conv_archive,
          color: Theme.of(context).colorScheme.primary,
        ),
        secondaryBackground: _swipeBackground(
          alignment: Alignment.centerRight,
          icon: Icons.delete_outline,
          label: _keepsGroup(context, conversation)
              ? context.l10n.clear_chat
              : context.l10n.conv_delete,
          color: Theme.of(context).colorScheme.error,
        ),
        confirmDismiss: (direction) async {
          if (direction == DismissDirection.startToEnd) {
            await repo.setArchived(conversation.id, !conversation.isArchived);
          } else if (await _confirmDelete(context, conversation)) {
            await repo.deleteConversation(conversation.id);
          }
          return false;
        },
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onLongPress: () => _showActions(context, repo, conversation),
          onTap: () =>
              Navigator.of(context).pushNamed('/chat', arguments: conversation),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(11, 10, 14, 10),
              child: Row(
                children: [
                  // Aksan rengi yalnizca DURUM icin kullanilir: okunmamis
                  // sohbet. Dekorasyon amaciyla baska yerde gorunmez.
                  Container(
                    width: 3,
                    height: 34,
                    margin: const EdgeInsetsDirectional.only(end: 8),
                    decoration: BoxDecoration(
                      color: conversation.hasUnread
                          ? scheme.primary
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      GeneratedAvatar(
                        name: conversation.peerName,
                        isGroup: conversation.isGroup,
                        photo: conversation.groupPhoto,
                      ),
                      if (conversation.isLocked)
                        const Positioned(
                          right: -3,
                          bottom: -3,
                          child: CircleAvatar(
                            radius: 9,
                            child: Icon(Icons.lock, size: 11),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                context.conversationTitle(conversation),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(
                                      fontWeight: conversation.hasUnread
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      color: scheme.onSurface,
                                    ),
                              ),
                            ),
                            if (conversation.isFavorite)
                              Icon(
                                Icons.star,
                                size: 16,
                                color: Theme.of(context).colorScheme.secondary,
                              ),
                            if (conversation.isPinned)
                              const Padding(
                                padding: EdgeInsetsDirectional.only(start: 4),
                                child: Icon(Icons.push_pin, size: 15),
                              ),
                            if (conversation.isMuted)
                              const Padding(
                                padding: EdgeInsetsDirectional.only(start: 4),
                                child: Icon(
                                  Icons.notifications_off_outlined,
                                  size: 15,
                                ),
                              ),
                          ],
                        ),
                        // Henuz mesajlasilmamis sohbette bos bir satir
                        // birakilmamali: ad dikeyde ortalanir.
                        if (subtitle.isNotEmpty) const SizedBox(height: 3),
                        if (subtitle.isNotEmpty)
                          Row(
                            children: [
                              if (!typing && draft == null)
                                ..._previewLeading(context, conversation),
                              Expanded(
                                child: Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: typing
                                            ? scheme.primary
                                            : scheme.onSurfaceVariant,
                                        fontWeight: typing
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 112),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _formatTimestamp(conversation.lastMessageTimestamp),
                          textAlign: TextAlign.end,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: conversation.hasUnread
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                                fontWeight: conversation.hasUnread
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                        ),
                        if (conversation.hasUnread) ...[
                          const SizedBox(height: 4),
                          Badge(
                            label: Text(
                              conversation.unreadCount > 0
                                  ? conversation.unreadCount.toString()
                                  : ' ',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Onizlemenin onunde duran isaretler: giden mesajda teslim tiki, medya
  /// mesajinda tur ikonu.
  ///
  /// Onceden ikisi de yoktu: "mesajim gitti mi" sorusu icin sohbeti acmak,
  /// ne geldigini anlamak icin de mesaji acmak gerekiyordu.
  List<Widget> _previewLeading(
    BuildContext context,
    Conversation conversation,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final marks = <Widget>[];
    if (conversation.lastMessageOutgoing) {
      final (icon, color) = switch (conversation.lastMessageStatus) {
        MessageStatus.sending => (Icons.schedule, scheme.onSurfaceVariant),
        MessageStatus.sent => (Icons.done, scheme.onSurfaceVariant),
        MessageStatus.delivered => (Icons.done_all, scheme.onSurfaceVariant),
        MessageStatus.read => (
          Icons.done_all,
          AppContainerScope.of(context).session.shareReadReceipts
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
        MessageStatus.failed => (Icons.error_outline, scheme.error),
        null => (Icons.done, scheme.onSurfaceVariant),
      };
      marks.add(Icon(icon, size: 14, color: color));
    }
    final typeIcon = switch (conversation.lastMessageType) {
      MessageContentType.image => Icons.photo_outlined,
      MessageContentType.file => Icons.insert_drive_file_outlined,
      MessageContentType.voiceNote => Icons.mic_none,
      MessageContentType.poll => Icons.bar_chart,
      _ => null,
    };
    if (typeIcon != null) {
      marks.add(Icon(typeIcon, size: 14, color: scheme.onSurfaceVariant));
    }
    if (marks.isEmpty) return const [];
    return [
      for (final mark in marks) ...[mark, const SizedBox(width: 4)],
    ];
  }

  Widget _messageSearchHeader(int count) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
    child: Row(
      children: [
        Icon(
          Icons.forum_outlined,
          size: 18,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(width: 8),
        Text(
          context.l10n.conversations_messages_section,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 6),
        Badge(label: Text('$count')),
      ],
    ),
  );

  Widget _messageSearchResult(
    LocalMessage message,
    Conversation? conversation,
  ) {
    final title = conversation == null
        ? context.l10n.unknown_contact
        : context.conversationTitle(conversation);
    return AzureGlassPanel(
      padding: EdgeInsets.zero,
      radius: 14,
      child: ListTile(
        leading: GeneratedAvatar(name: title),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          message.searchText,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Text(
          _formatTimestamp(message.timestamp),
          style: Theme.of(context).textTheme.labelSmall,
        ),
        onTap: conversation == null
            ? null
            : () => Navigator.pushNamed(
                context,
                '/chat',
                arguments: conversation,
              ),
      ),
    );
  }

  PopupMenuItem<_ConversationMenuAction> _menuItem(
    _ConversationMenuAction value,
    IconData icon,
    String label,
  ) => PopupMenuItem(
    value: value,
    child: Row(
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 12),
        Expanded(child: Text(label)),
      ],
    ),
  );

  Future<void> _handleMenu(_ConversationMenuAction action) async {
    switch (action) {
      case _ConversationMenuAction.notes:
        final container = AppContainerScope.of(context);
        final epoch = container.session.sessionEpoch;
        final repo = container.conversations as StorageConversationRepository;
        final notes = await repo.personalNotes(context.l10n.personal_notes);
        if (mounted && container.session.sessionEpoch == epoch) {
          Navigator.pushNamed(context, '/chat', arguments: notes);
        }
      case _ConversationMenuAction.starred:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const StarredMessagesScreen(),
          ),
        );
      case _ConversationMenuAction.newChat:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const ContactsScreen(newChat: true),
          ),
        );
      case _ConversationMenuAction.newGroup:
        showCreateGroupFlow(context);
      case _ConversationMenuAction.bulk:
        Navigator.pushNamed(context, '/bulk-message');
      case _ConversationMenuAction.scheduled:
        Navigator.pushNamed(context, '/scheduled-messages');
    }
  }

  void _toggleSearch(ConversationRepository repo) {
    final visible = !_searchVisible;
    setState(() => _searchVisible = visible);
    if (!visible) {
      _messageFilter = const _MessageFilter();
      _searchController.clear();
      _updateQuery(repo, '');
      _searchFocus.unfocus();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _updateQuery(ConversationRepository repo, String value) {
    _searchDebounce?.cancel();
    final clean = value.trim();
    final generation = ++_searchGeneration;
    setState(() {
      _query = value;
      _globalResults = const [];
    });
    if (clean.length < 2 && !_messageFilter.used) return;
    _searchDebounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        final allowed = _searchConversations
            .where(
              (c) =>
                  !c.isLocked &&
                  (_messageFilter.group == null ||
                      c.isGroup == _messageFilter.group),
            )
            .map((c) => c.id)
            .toSet();
        final matches =
            repo is StorageConversationRepository && _messageFilter.used
            ? repo.filterMessages(
                conversations: allowed,
                query: clean,
                matches: _messageFilter.matches,
              )
            : (await repo.searchAllMessages(
                clean,
                limit: 50,
              )).where((m) => allowed.contains(m.conversationId)).toList();
        if (!mounted || generation != _searchGeneration) return;
        setState(() => _globalResults = matches);
      } catch (_) {
        if (!mounted || generation != _searchGeneration) return;
        setState(() => _globalResults = const []);
      }
    });
  }

  Widget _filterBar() {
    final filters = [
      (
        context.l10n.conv_filter_all,
        ConversationFilter.none,
        Icons.forum_outlined,
      ),
      (
        context.l10n.conv_filter_unread,
        ConversationFilter.unread,
        Icons.mark_chat_unread_outlined,
      ),
      (
        context.l10n.conv_filter_groups,
        ConversationFilter.groups,
        Icons.groups_outlined,
      ),
      (
        context.l10n.conv_filter_favorites,
        ConversationFilter.favorites,
        Icons.star_outline,
      ),
    ];
    final style = Theme.of(
      context,
    ).textTheme.labelLarge!.copyWith(fontSize: 13, letterSpacing: 0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final widths = filters.map((entry) {
            final painter = TextPainter(
              text: TextSpan(text: entry.$1, style: style),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            // Etiket + ic bosluk + kenar.
            final width = (painter.width + 20).clamp(48.0, double.infinity);
            painter.dispose();
            return width;
          }).toList();
          const gap = 8.0;
          // Keep one row at large accessibility sizes without shrinking text.
          final compact =
              widths.fold<double>(0, (sum, width) => sum + width) +
                  gap * (widths.length - 1) +
                  // Yalniz secili sekmede cikan tik isareti.
                  24 >
              constraints.maxWidth;
          Widget chip(int i) => Tooltip(
            message: filters[i].$1,
            child: FilterChip(
              key: ValueKey('conversation-filter-${filters[i].$2.name}'),
              padding: EdgeInsets.zero,
              labelPadding: const EdgeInsets.symmetric(horizontal: 8),
              label: compact
                  ? Icon(filters[i].$3, size: 20, semanticLabel: filters[i].$1)
                  : Text(
                      filters[i].$1,
                      maxLines: 1,
                      softWrap: false,
                      style: style,
                    ),
              selected: _filter == filters[i].$2,
              // Dar ekranda yalniz simge sigar; tik yalniz etiketle gosterilir.
              showCheckmark: !compact,
              onSelected: (_) => setState(() => _filter = filters[i].$2),
            ),
          );
          if (compact) {
            return Row(
              key: const ValueKey('conversation-filters'),
              children: [
                for (var i = 0; i < filters.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: chip(i),
                    ),
                  ),
              ],
            );
          }
          // Sekmeler dogal genisliginde, aralarinda sabit bosluk ve basa
          // yasli durur; satiri doldurmak icin yayilmaz.
          return Align(
            alignment: AlignmentDirectional.centerStart,
            child: Row(
              key: const ValueKey('conversation-filters'),
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < filters.length; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  chip(i),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  List<Conversation> _applyFilter(List<Conversation> source) {
    if (_messageFilter.used) return const [];
    final cleanQuery = _query.trim().toLowerCase();
    return source
        .where((conversation) {
          final matchesQuery =
              cleanQuery.isEmpty ||
              conversation.peerName.toLowerCase().contains(cleanQuery) ||
              (conversation.lastMessage ?? '').toLowerCase().contains(
                cleanQuery,
              );
          final matchesFilter = switch (_filter) {
            ConversationFilter.none => true,
            ConversationFilter.unread => conversation.hasUnread,
            ConversationFilter.groups => conversation.isGroup,
            ConversationFilter.favorites => conversation.isFavorite,
          };
          return matchesQuery && matchesFilter;
        })
        .toList(growable: false);
  }

  Widget _swipeBackground({
    required Alignment alignment,
    required IconData icon,
    required String label,
    required Color color,
  }) => Container(
    decoration: BoxDecoration(
      color: color.withValues(alpha: .88),
      borderRadius: BorderRadius.circular(16),
    ),
    alignment: alignment,
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (alignment == Alignment.centerRight) Text(label),
        if (alignment == Alignment.centerRight) const SizedBox(width: 8),
        Icon(icon),
        if (alignment == Alignment.centerLeft) const SizedBox(width: 8),
        if (alignment == Alignment.centerLeft) Text(label),
      ],
    ),
  );

  Future<void> _showConnectionStatus(
    AppConnectionStatusSource connectionStatus,
    AppConnectionStatus status,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: AzureGlassPanel(
            strong: true,
            child: Row(
              children: [
                Icon(
                  _connectionIcon(status.phase),
                  color: _connectionColor(context, status.phase),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _connectionText(status.phase),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (status.phase != AppConnectionPhase.connecting)
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(sheetContext);
                      await connectionStatus.retry();
                    },
                    child: Text(context.l10n.action_retry),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  IconData _connectionIcon(AppConnectionPhase state) => switch (state) {
    AppConnectionPhase.connecting => Icons.sync_problem_outlined,
    AppConnectionPhase.connected => Icons.cloud_done_outlined,
    AppConnectionPhase.disconnected => Icons.cloud_off_outlined,
    AppConnectionPhase.error => Icons.wifi_off_outlined,
  };

  Color _connectionColor(BuildContext context, AppConnectionPhase state) =>
      switch (state) {
        AppConnectionPhase.connecting => const Color(0xFFFFA726),
        AppConnectionPhase.connected => const Color(0xFF2E7D32),
        AppConnectionPhase.disconnected ||
        AppConnectionPhase.error => Theme.of(context).colorScheme.error,
      };

  String _connectionText(AppConnectionPhase state) => switch (state) {
    AppConnectionPhase.connecting => context.l10n.connecting,
    AppConnectionPhase.connected => context.l10n.connected,
    AppConnectionPhase.disconnected => context.l10n.signaling_disconnected,
    AppConnectionPhase.error => context.l10n.connection_failed,
  };

  Future<void> _showActions(
    BuildContext context,
    ConversationRepository repo,
    Conversation conversation,
  ) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: AzureGlassPanel(
        strong: true,
        padding: EdgeInsets.zero,
        child: Wrap(
          children: [
            ListTile(
              leading: Icon(
                conversation.isPinned
                    ? Icons.push_pin_outlined
                    : Icons.push_pin,
              ),
              title: Text(
                conversation.isPinned ? context.l10n.unpin : context.l10n.pin,
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                await repo.setPinned(conversation.id, !conversation.isPinned);
              },
            ),
            ListTile(
              leading: Icon(
                conversation.isFavorite ? Icons.star_outline : Icons.star,
              ),
              title: Text(
                conversation.isFavorite
                    ? context.l10n.remove_favorite
                    : context.l10n.add_favorite,
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                await repo.setFavorite(
                  conversation.id,
                  !conversation.isFavorite,
                );
              },
            ),
            ListTile(
              leading: Icon(
                conversation.hasUnread
                    ? Icons.mark_email_read
                    : Icons.mark_email_unread,
              ),
              title: Text(
                conversation.hasUnread
                    ? context.l10n.mark_read
                    : context.l10n.mark_unread,
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                if (conversation.hasUnread) {
                  final container = AppContainerScope.of(context);
                  final receipts = container.readReceiptRuntime?.service;
                  if (receipts != null) {
                    await receipts.markConversationRead(conversation.id);
                  } else {
                    await repo.markConversationRead(conversation.id);
                  }
                  container.notificationRuntime?.coordinator
                      .markConversationRead(conversation.id);
                } else {
                  await repo.setManuallyUnread(conversation.id, true);
                }
              },
            ),
            ListTile(
              leading: Icon(
                conversation.isArchived ? Icons.unarchive : Icons.archive,
              ),
              title: Text(
                conversation.isArchived
                    ? context.l10n.archive_remove
                    : context.l10n.conv_archive,
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                await repo.setArchived(
                  conversation.id,
                  !conversation.isArchived,
                );
              },
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                _keepsGroup(context, conversation)
                    ? context.l10n.clear_chat
                    : context.l10n.conv_delete_chat,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                if (await _confirmDelete(context, conversation)) {
                  await repo.deleteConversation(conversation.id);
                }
              },
            ),
          ],
        ),
      ),
    ),
  );

  bool _keepsGroup(BuildContext context, Conversation conversation) =>
      conversation.isGroup &&
      !conversation.hasLeftGroup(AppContainerScope.of(context).session.userId);

  Future<bool> _confirmDelete(
    BuildContext context,
    Conversation conversation,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            _keepsGroup(context, conversation)
                ? context.l10n.clear_chat_confirm
                : context.l10n.conv_delete_chat,
          ),
          content: Text(
            _keepsGroup(context, conversation)
                ? context.l10n.clear_group_history_body
                : context.l10n.delete_chat_body(
                    context.conversationTitle(conversation),
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(context.l10n.conv_delete),
            ),
          ],
        ),
      ) ??
      false;

  String _formatTimestamp(DateTime? value) {
    if (value == null) return '';
    value = value.toLocal();
    final now = DateTime.now();
    if (value.year == now.year &&
        value.month == now.month &&
        value.day == now.day) {
      return '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
    }
    return '${value.day.toString().padLeft(2, '0')}.${value.month.toString().padLeft(2, '0')}.${value.year.toString().padLeft(4, '0')}';
  }

  String _displayLastMessage(String value) {
    if (!value.startsWith('CALL|')) return value;
    final parts = value.split('|');
    return parts.length > 5 ? parts[5] : value;
  }
}

class _ConversationShimmerList extends StatefulWidget {
  const _ConversationShimmerList();

  @override
  State<_ConversationShimmerList> createState() =>
      _ConversationShimmerListState();
}

class _ConversationShimmerListState extends State<_ConversationShimmerList>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
      lowerBound: .35,
      upperBound: .72,
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _pulse,
    builder: (context, _) => ListView.separated(
      key: const ValueKey('conversation-shimmer'),
      padding: const EdgeInsets.all(12),
      itemCount: 8,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, _) => Opacity(
        opacity: _pulse.value,
        child: AzureGlassPanel(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const CircleAvatar(radius: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 13,
                      width: 140,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 10),
                    Container(
                      height: 10,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _MessageFilter {
  const _MessageFilter({this.sender, this.day, this.group, this.kind});
  final String? sender;
  final DateTime? day;
  final bool? group;
  final MessageContentType? kind;
  bool get used =>
      sender != null || day != null || group != null || kind != null;
  bool matches(LocalMessage m) =>
      (sender == null || m.senderId == sender) &&
      (day == null || DateUtils.isSameDay(m.timestamp.toLocal(), day)) &&
      (kind == null || kind == m.contentType) &&
      !m.isDeleted &&
      !m.isViewOnce;
}

class _SearchOptions extends StatefulWidget {
  const _SearchOptions(this.filter, this.chats, this.userId);
  final _MessageFilter filter;
  final List<Conversation> chats;
  final String? userId;
  @override
  State<_SearchOptions> createState() => _SearchOptionsState();
}

class _SearchOptionsState extends State<_SearchOptions> {
  late var day = widget.filter.day;
  late var sender = widget.filter.sender;
  late var group = widget.filter.group;
  late var kind = widget.filter.kind;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final names = <String, String>{
      for (final c in widget.chats.where((c) => c.isGroup && !c.isLocked))
        for (final id in c.groupMembers) id: id,
      for (final c in widget.chats.where(
        (c) => !c.isGroup && !c.isLocked && !isPersonalNotes(c.id),
      ))
        c.peerId: context.conversationTitle(c),
      if (widget.userId != null) widget.userId!: l.chat_you,
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l.search_filters,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: names.containsKey(sender) ? sender : null,
              decoration: InputDecoration(labelText: l.filter_person),
              items: [
                DropdownMenuItem(value: null, child: Text(l.conv_filter_all)),
                for (final row in names.entries)
                  DropdownMenuItem(
                    value: row.key,
                    child: Text(row.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() => sender = v),
            ),
            ListTile(
              leading: const Icon(Icons.event),
              title: Text(
                day == null
                    ? l.jump_date
                    : MaterialLocalizations.of(context).formatFullDate(day!),
              ),
              trailing: day == null
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () => setState(() => day = null),
                    ),
              onTap: () async {
                final result = await showDatePicker(
                  context: context,
                  firstDate: DateTime(1970),
                  lastDate: DateTime.now(),
                );
                if (mounted && result != null) setState(() => day = result);
              },
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final option in {
                  true: l.conv_filter_groups,
                  false: l.filter_direct,
                }.entries)
                  ChoiceChip(
                    label: Text(option.value),
                    selected: group == option.key,
                    onSelected: (v) =>
                        setState(() => group = v ? option.key : null),
                  ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final option in {
                  MessageContentType.image: l.photos,
                  MessageContentType.file: l.documents,
                  MessageContentType.voiceNote: l.voice_message,
                  MessageContentType.poll: l.poll,
                  MessageContentType.text: l.message_content,
                }.entries)
                  ChoiceChip(
                    label: Text(option.value),
                    selected: kind == option.key,
                    onSelected: (v) =>
                        setState(() => kind = v ? option.key : null),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                _MessageFilter(
                  sender: sender,
                  day: day,
                  kind: kind,
                  group: group,
                ),
              ),
              child: Text(l.cd_search),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, const _MessageFilter()),
              child: Text(l.clear_search),
            ),
          ],
        ),
      ),
    );
  }
}
