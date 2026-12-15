import 'dart:async';
import 'shared_content_browser.dart';
import 'photo_editor.dart';
import '../groups/invite_dialog.dart';
import '../../groups/group_invite.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:crypto/crypto.dart' as hashes;
import '../calls/group_call_banner.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/models.dart';
import '../../core/relisten_stream.dart';
import '../../contacts/contact_service.dart';
import '../../l10n/l10n.dart';
import '../../widgets/text_controller_scope.dart';
import '../../chat/disappearing_timer_notice.dart';
import '../../chat/mention_composer.dart';
import '../../chat/poll_service.dart';
import '../../chat/message_forwarding_service.dart';
import '../../chat/message_interaction_service.dart';
import '../../calls/call_history_service.dart';
import '../../domain/send_message_use_case.dart';
import '../../media/call_models.dart';
import '../../media/file_transfer_manager.dart';
import '../../media/media_attachment.dart';
import '../../sharing/incoming_share.dart';
import '../../media/media_message_service.dart';
import '../../media/voice_note_service.dart';
import '../../services/app_container.dart';
import '../../services/conversation_repository.dart';
import '../../services/peer_activity_source.dart';
import '../../widgets/avatar.dart';
import '../../widgets/local_image_view.dart';
import '../../widgets/local_video_thumbnail.dart';
import '../../widgets/ios_chat_capture_protection.dart';
import '../../widgets/view_once_screen_protection.dart';
import '../../widgets/azure_backdrop.dart';
import '../../widgets/azure_surface.dart';
import '../../widgets/azure_options.dart';
import '../../theme/secure_chat_theme.dart';
import '../../widgets/haptics.dart';
import '../../widgets/chat_lock_dialog.dart';
import '../calls/call_screen.dart';
import '../safety/safety_ui.dart';
import 'chat_info_screen.dart';
import 'phone_sharing_tip.dart';
import 'media_preview_screen.dart';
import 'media_viewer_screen.dart';

part "chat_message_bubble.part.dart";
part "chat_voice_widgets.part.dart";
part "chat_message_details.part.dart";
part "chat_chrome.part.dart";

class ChatScreen extends StatelessWidget {
  const ChatScreen({
    super.key,
    this.initialMessageId,
    this.openStarred = false,
    this.sharedFiles,
    this.shareSessionEpoch,
  });
  final String? initialMessageId;
  final bool openStarred;
  final IncomingShare? sharedFiles;
  final int? shareSessionEpoch;

  @override
  Widget build(BuildContext context) => IosChatCaptureProtection(
    child: _ChatContent(
      initialMessageId: initialMessageId,
      openStarred: openStarred,
      sharedFiles: sharedFiles,
      shareSessionEpoch: shareSessionEpoch,
    ),
  );
}

class _ChatContent extends StatefulWidget {
  const _ChatContent({
    required this.initialMessageId,
    required this.openStarred,
    required this.sharedFiles,
    required this.shareSessionEpoch,
  });
  final String? initialMessageId;
  final bool openStarred;
  final IncomingShare? sharedFiles;
  final int? shareSessionEpoch;

  @override
  State<_ChatContent> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<_ChatContent> with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _search = TextEditingController();
  final _messageScroll = ScrollController();
  final _timelineEndKey = GlobalKey();
  int _scrollToEndRequest = 0;
  var _lostSelectionChecked = false;
  var _shareStarted = false;
  var _showSearch = false;
  var _showAttachments = false;
  var _nearBottom = true;
  var _unseenCount = 0;

  /// Son cizilen zaman cizelgesindeki mesaj kimlikleri; null = ilk cizim.
  Set<String>? _knownMessageIds;
  Set<String> _knownCallIds = const {};
  bool _initialNavigationDone = false;
  var _searchIndex = 0;
  String? _highlightedMessageId;
  List<LocalMessage> _latestMessages = const [];
  final Map<String, GlobalKey> _messageKeys = {};

  /// Ekranda cizili olmayan bir mesaja gidebilmek icin son cizilen siralama.
  /// `ListView` gorunur araligin disindaki ogeleri olusturmadigi icin
  /// `GlobalKey.currentContext` uzaktaki mesajlarda null doner.
  List<String> _messageOrder = const [];

  /// Akislar sohbet basina bir kez kurulur. `build` icinde her seferinde
  /// yeni akis vermek her setState'te aboneligi yenileyip veritabanindaki
  /// tum mesajlari yeniden suzup siraliyordu.
  String? _streamsConversationId;
  int? _streamsLimit;
  Stream<List<LocalMessage>>? _messagesStream;
  Stream<List<CallHistoryEntry>>? _callsStream;
  Stream<LocalMessage?>? _pinnedStream;

  /// Gecmis sayfa sayfa acilir: once en yeni [_pageSize] mesaj, en uste
  /// yaklasildikca bir sayfa daha. Butun gecmisi okumak uzun sohbette her
  /// degisiklikte diskten binlerce mesaj cozmek demekti.
  static const _pageSize = 100;
  int _messageLimit = _pageSize;

  /// Ekrandaki listenin hangi sayfa siniri icin geldigi. [_messageLimit]
  /// ile ayni degilse yeni sayfa henuz gelmedi.
  int? _loadedLimit;

  bool get _pageLoading => _loadedLimit != _messageLimit;

  /// Yuklu sayfa sohbetin en eski mesajina ulasti.
  bool get _reachedStart =>
      !_pageLoading && _latestMessages.length < _messageLimit;

  /// Sohbet acildiginda yuklenen sayfanin en eski mesajinin zamani. Liste bu
  /// cizgide ikiye ayrilir: eski sayfalar cizginin ustune YUKARI dogru,
  /// yeni mesajlar altina ASAGI dogru eklenir; hicbiri gorunen icerigi
  /// kaydirmaz.
  DateTime? _anchorTime;

  /// Yuklu sayfanin disinda kalan yanit hedefleri (alinti icin).
  final Map<String, LocalMessage?> _replyTargets = {};
  final Set<String> _replyTargetsLoading = {};
  Timer? _highlightTimer;
  Timer? _composerScrollTimer;
  Timer? _messageExpiryTimer;
  int? _scheduledExpiryAt;
  LocalMessage? _replying;
  AppNotificationRuntime? _notificationRuntime;
  Conversation? _conversation;

  /// Direkt sohbette karsi taraf engelli mi. Engelliyken yazma alani ve
  /// arama kapanir; gelen icerik zaten alicida atilir.
  bool _peerBlocked = false;

  /// Giris cubugundaki tek gosterim anahtari (ek tepsisi de okur).
  final _composerViewOnce = ValueNotifier<bool>(false);

  /// Karsi taraf kisi kayitlarinda yok (rehberde degil, elle eklenmedi).
  bool _peerUnknown = false;
  bool _unknownBannerDismissed = false;

  /// Sistem kisi ekranindan donuste rehber yeniden eslenmeli mi.
  bool _awaitingContactAdd = false;
  StreamSubscription<List<Conversation>>? _conversationSubscription;
  StreamSubscription<Map<String, ContactIdentity>>? _groupIdentitySubscription;
  Map<String, ContactIdentity> _groupIdentities = const {};
  MentionQuery? _mentionQuery;

  /// Taslak, ekran kapanirken (context artik kullanilamazken) de yazilir.
  ConversationRepository? _draftRepository;

  /// Taslagi okunmus sohbet. Okuma bitmeden cikilirsa bos kutu kayitli
  /// taslagin uzerine yazilmamali.
  String? _draftLoadedFor;

  /// Secilen bahsetmeler: kullanici kimligi -> metne yazilan ad.
  final Map<String, String> _pickedMentions = {};
  bool _accessGranted = false;
  bool _accessChecking = false;
  bool _markedRead = false;
  Set<String> _readMessageIds = const {};
  final Set<String> _forwardSelection = {};
  bool _forwarding = false;
  Stream<AppPeerActivity>? _peerActivityStream;
  Future<void> Function()? _stopTyping;

  @override
  void initState() {
    super.initState();
    _messageScroll.addListener(_onMessageScroll);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    if (!_shareStarted) unawaited(widget.sharedFiles?.finish());
    _conversationSubscription?.cancel();
    _groupIdentitySubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _notificationRuntime?.coordinator.clearActiveConversation(this);
    final stopTyping = _stopTyping;
    if (stopTyping != null) unawaited(stopTyping());
    final open = _conversation;
    if (open != null) _persistDraft(open.id);
    _highlightTimer?.cancel();
    _composerScrollTimer?.cancel();
    _messageExpiryTimer?.cancel();
    _composerViewOnce.dispose();
    _messageScroll
      ..removeListener(_onMessageScroll)
      ..dispose();
    _input.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final routeConversation =
        ModalRoute.of(context)?.settings.arguments as Conversation? ??
        const Conversation(
          id: 'peer-ayse',
          peerId: 'peer-ayse',
          peerName: 'Ayse Demir',
          peerPhone: '',
        );
    if (_conversation?.id != routeConversation.id) {
      final container = AppContainerScope.of(context);
      // Onceki sohbetin yarim metni o sohbete taslak olarak kalir.
      final previous = _conversation;
      if (previous != null) {
        _persistDraft(previous.id);
        _input.clear();
      }
      _draftRepository = container.conversations;
      unawaited(_restoreDraft(container.conversations, routeConversation.id));
      _conversation = routeConversation;
      _messageLimit = _pageSize;
      _loadedLimit = null;
      _anchorTime = null;
      _replyTargets.clear();
      _replyTargetsLoading.clear();
      _pinnedStream = null;
      _peerBlocked = false;
      _peerUnknown = false;
      _unknownBannerDismissed = false;
      _composerViewOnce.value = false;
      _mentionQuery = null;
      _pickedMentions.clear();
      if (!routeConversation.isGroup &&
          !isPersonalNotes(routeConversation.id)) {
        unawaited(_refreshBlocked(container));
        unawaited(_refreshKnownContact(container));
      }
      _groupIdentitySubscription?.cancel();
      _groupIdentities = const {};
      _groupIdentitySubscription = routeConversation.isGroup
          ? container.groupRuntime?.service
                .watchMemberIdentities(routeConversation.id)
                .listen((identities) {
                  if (!mounted || _conversation?.id != routeConversation.id) {
                    return;
                  }
                  setState(() => _groupIdentities = identities);
                })
          : null;
      _conversationSubscription?.cancel();
      _conversationSubscription = container.conversations
          .watchConversations()
          .listen((items) {
            if (!mounted || _conversation?.id != routeConversation.id) return;
            final updated = items
                .where((item) => item.id == routeConversation.id)
                .firstOrNull;
            final current = _conversation!;
            if (updated == null ||
                (updated.peerName == current.peerName &&
                    updated.peerPhone == current.peerPhone &&
                    listEquals(updated.groupMembers, current.groupMembers) &&
                    listEquals(updated.groupAdmins, current.groupAdmins) &&
                    updated.isReadOnly == current.isReadOnly &&
                    updated.isExportEnabled == current.isExportEnabled &&
                    updated.groupPhoto == current.groupPhoto))
              return;
            setState(() {
              // Refresh membership/policy too, but preserve the independently
              // authorized lock state for this open route.
              _conversation = current.copyWith(
                peerName: updated.peerName,
                peerPhone: updated.peerPhone,
                groupMembers: updated.groupMembers,
                groupAdmins: updated.groupAdmins,
                isReadOnly: updated.isReadOnly,
                isExportEnabled: updated.isExportEnabled,
                groupDescription: updated.groupDescription,
                groupPhoto: updated.groupPhoto,
              );
            });
          });
      _peerActivityStream =
          routeConversation.isGroup || isPersonalNotes(routeConversation.id)
          ? null
          : container.peerActivity?.watch(routeConversation.peerId);
      _stopTyping = container.chatInfoRuntime?.activity.stopTyping;
      _accessGranted = !routeConversation.isLocked;
      _accessChecking = false;
      _markedRead = false;
      _scrollToEndRequest++;
      _initialNavigationDone = false;
      _nearBottom = true;
      _knownMessageIds = null;
      _knownCallIds = const {};
      _messageExpiryTimer?.cancel();
      _scheduledExpiryAt = null;
      _unseenCount = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (routeConversation.isLocked) {
          _authorizeConversation(routeConversation);
        } else {
          _markRead(routeConversation.id);
          unawaited(_offerSharedFiles(routeConversation));
        }
      });
    }
    _syncNotificationVisibility();
    if (_lostSelectionChecked || widget.sharedFiles != null) return;
    _lostSelectionChecked = true;
    final selection = AppContainerScope.of(
      context,
    ).mediaRuntime?.mediaSelection;
    if (selection != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          final recovered = await selection.recoverLostSelection();
          if (mounted && recovered.isNotEmpty) await _previewAndSend(recovered);
        } catch (error) {
          if (mounted) _notice(context, '$error');
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final conversation = _conversation!;
    final container = AppContainerScope.of(context);
    _syncNotificationVisibility();
    if (!_accessGranted) {
      return Scaffold(
        appBar: AppBar(title: Text(context.l10n.locked_chat)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 48),
                const SizedBox(height: 16),
                Text(
                  context.conversationTitle(conversation),
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(context.l10n.chat_lock_desc, textAlign: TextAlign.center),
                const SizedBox(height: 20),
                FilledButton.icon(
                  key: const ValueKey('chat-unlock-action'),
                  onPressed: _accessChecking
                      ? null
                      : () => _authorizeConversation(conversation),
                  icon: _accessChecking
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.lock_open_outlined),
                  label: Text(context.l10n.chat_lock_unlock_action),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final repo = container.conversations;
    final canCall = _canCall(conversation);
    return AzureBackdrop(
      child: Scaffold(
        appBar: AppBar(
          leading: const BackButton(),
          titleSpacing: 4,
          title: StreamBuilder<AppPeerActivity>(
            stream: _peerActivityStream,
            initialData: const AppPeerActivity(),
            builder: (context, snapshot) => InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => conversation.isGroup
                  ? _openGroupInfo(conversation)
                  : _openChatInfo(conversation),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
                      if (constraints.maxWidth >= 120) ...[
                        GeneratedAvatar(
                          name: conversation.peerName,
                          size: 38,
                          isGroup: conversation.isGroup,
                          photo: conversation.groupPhoto,
                        ),
                        const SizedBox(width: 11),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.conversationTitle(conversation),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 180),
                              child: Text(
                                _peerSubtitle(
                                  conversation,
                                  snapshot.data ?? const AppPeerActivity(),
                                ),
                                key: ValueKey(
                                  '${snapshot.data?.isTyping}-'
                                  '${snapshot.data?.isOnline}-'
                                  '${snapshot.data?.lastSeen}',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: snapshot.data?.isTyping == true
                                          ? Theme.of(
                                              context,
                                            ).colorScheme.primary
                                          : snapshot.data?.isOnline == true
                                          ? const Color(0xFF2EAD5B)
                                          : Theme.of(
                                              context,
                                            ).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          actions: [
            if (Theme.of(context).platform == TargetPlatform.iOS &&
                MediaQuery.viewInsetsOf(context).bottom > 0)
              IconButton(
                key: const ValueKey('chat-dismiss-keyboard'),
                tooltip: context.l10n.hide_keyboard,
                onPressed: () => FocusManager.instance.primaryFocus?.unfocus(),
                icon: const Icon(Icons.keyboard_hide_outlined),
              ),
            IconButton(
              tooltip: context.l10n.voice_call,
              icon: const Icon(Icons.call_outlined),
              onPressed: canCall
                  ? () => _startCall(context, conversation, CallType.voice)
                  : null,
            ),
            IconButton(
              tooltip: context.l10n.video_call,
              icon: const Icon(Icons.videocam_outlined),
              onPressed: canCall
                  ? () => _startCall(context, conversation, CallType.video)
                  : null,
            ),
            PopupMenuButton<String>(
              tooltip: context.l10n.cd_more,
              icon: const Icon(Icons.more_vert),
              onSelected: (value) => _handleMenu(context, conversation, value),
              itemBuilder: (context) {
                final userId = AppContainerScope.of(context).session.userId;
                final isAdmin =
                    conversation.isGroup &&
                    !conversation.hasLeftGroup(userId) &&
                    conversation.groupAdmins.contains(userId);
                return [
                  PopupMenuItem(
                    value: 'search',
                    child: Text(context.l10n.chat_search_in_chat),
                  ),
                  PopupMenuItem(
                    value: 'date',
                    child: Text(context.l10n.jump_date),
                  ),
                  if (!isPersonalNotes(conversation.id))
                    PopupMenuItem(
                      value: 'timer',
                      child: Text(context.l10n.disappearing_messages),
                    ),
                  if (conversation.isGroup &&
                      !_readOnlyForLocalUser(
                        AppContainerScope.of(context),
                        conversation,
                      ))
                    PopupMenuItem(
                      value: 'event',
                      child: Text(context.l10n.group_event),
                    ),
                  if (conversation.isGroup)
                    PopupMenuItem(
                      value: 'group_info',
                      child: Text(context.l10n.group_info),
                    ),
                  if (!conversation.isGroup)
                    PopupMenuItem(
                      value: 'chat_info',
                      child: Text(context.l10n.view_info),
                    ),
                  PopupMenuItem(value: 'mute', child: Text(context.l10n.mute)),
                  if (!conversation.isGroup || conversation.isExportEnabled)
                    PopupMenuItem(
                      value: 'export',
                      child: Text(context.l10n.chat_export),
                    ),
                  if (isAdmin)
                    PopupMenuItem(
                      value: 'toggle_export',
                      child: Text(
                        conversation.isExportEnabled
                            ? context.l10n.disable_export
                            : context.l10n.enable_export,
                      ),
                    ),
                  if (isAdmin)
                    PopupMenuItem(
                      value: 'export_history',
                      child: Text(context.l10n.export_history),
                    ),
                  PopupMenuItem(
                    value: 'clear',
                    child: Text(context.l10n.clear_chat),
                  ),
                  if (!conversation.isGroup)
                    PopupMenuItem(
                      value: 'block',
                      child: Text(
                        _peerBlocked
                            ? context.l10n.safety_unblock
                            : context.l10n.safety_block,
                      ),
                    ),
                  PopupMenuItem(
                    value: 'report',
                    child: Text(
                      conversation.isGroup
                          ? context.l10n.safety_report_group
                          : context.l10n.safety_report,
                    ),
                  ),
                ];
              },
            ),
          ],
        ),
        body: Column(
          children: [
            if (conversation.isGroup &&
                !conversation.hasLeftGroup(container.session.userId))
              if (container.mediaRuntime case final media?)
                GroupCallBanner(
                  key: ValueKey('group-call-${conversation.id}'),
                  groupId: conversation.id,
                  calls: media.calls,
                ),
            if (conversation.hasLeftGroup(container.session.userId))
              MaterialBanner(
                content: Text(context.l10n.group_not_member),
                actions: const [SizedBox.shrink()],
              )
            else if (_peerBlocked)
              MaterialBanner(
                key: const ValueKey('chat-blocked-banner'),
                content: Text(context.l10n.safety_blocked_banner),
                actions: [
                  TextButton(
                    onPressed: () =>
                        _handleMenu(context, conversation, 'block'),
                    child: Text(context.l10n.safety_unblock),
                  ),
                ],
              )
            else if (conversation.isReadOnly)
              MaterialBanner(
                content: Text(context.l10n.read_only_announcement),
                actions: const [SizedBox.shrink()],
              )
            else if (!conversation.isGroup &&
                _peerUnknown &&
                !_unknownBannerDismissed)
              // WhatsApp'taki gibi: rehberde olmayan birinden gelen sohbet.
              _UnknownContactCard(
                identity: _unknownPeerIdentity(context, conversation),
                canAdd: conversation.peerPhone.trim().isNotEmpty,
                onAdd: () => unawaited(_addPeerToContacts(conversation)),
                onBlock: () => _handleMenu(context, conversation, 'block'),
                onDismiss: () => setState(() => _unknownBannerDismissed = true),
              ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              child: _showSearch
                  ? _ChatSearchBar(
                      controller: _search,
                      resultCount: _searchMatches.length,
                      currentIndex: _searchIndex,
                      onChanged: _updateSearch,
                      onPrevious: () => _moveSearch(-1),
                      onNext: () => _moveSearch(1),
                      onClose: _closeSearch,
                    )
                  : const SizedBox(width: double.infinity),
            ),
            Expanded(
              child: StreamBuilder<List<LocalMessage>>(
                stream: _messagesFor(repo, container, conversation),
                builder: (context, snapshot) {
                  final allMessages =
                      (snapshot.data ?? const <LocalMessage>[]).toList(
                        growable: false,
                      )..sort((a, b) => a.timestamp.compareTo(b.timestamp));
                  _latestMessages = allMessages;
                  if (snapshot.connectionState == ConnectionState.active) {
                    _loadedLimit = _streamsLimit;
                  }
                  // Cizgi yalniz ilk sayfa doluysa (daha eski mesaj olabilir)
                  // konur. Sohbetin tamami tek sayfaya sigiyorsa liste
                  // bolunmez; sifreleme notu ve gun ayiricisi en ustte gorunur.
                  if (snapshot.hasData && allMessages.length >= _messageLimit) {
                    _anchorTime ??= allMessages.first.timestamp;
                  }
                  _scheduleMessageExpiry(allMessages);
                  if (snapshot.hasData && allMessages.isNotEmpty) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && _accessGranted) {
                        unawaited(_markReadSafely(conversation.id));
                      }
                    });
                  }
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData) {
                    return const _ChatShimmerList();
                  }
                  final history = container.mediaRuntime?.callHistory;
                  if (history == null) {
                    return _buildChatTimeline(
                      conversation: conversation,
                      container: container,
                      messages: allMessages,
                      calls: const [],
                    );
                  }
                  return StreamBuilder<List<CallHistoryEntry>>(
                    stream: _callsStream ??= relistenable(
                      () => history.watchPeer(conversation.peerId),
                    ),
                    builder: (context, callSnapshot) {
                      // A deep link must land on its message after both streams
                      // settle. Ordinary chats can already show loaded messages.
                      if (callSnapshot.connectionState ==
                              ConnectionState.waiting &&
                          !callSnapshot.hasData &&
                          (allMessages.isEmpty ||
                              widget.initialMessageId != null ||
                              widget.openStarred)) {
                        return const _ChatShimmerList();
                      }
                      return _buildChatTimeline(
                        conversation: conversation,
                        container: container,
                        messages: allMessages,
                        calls: callSnapshot.data ?? const [],
                      );
                    },
                  );
                },
              ),
            ),
            if (container.mediaRuntime?.fileTransfers case final transfers?)
              _ChatFileTransfers(
                manager: transfers,
                conversationId: conversation.id,
              ),
            if (_forwardSelection.isNotEmpty)
              SafeArea(
                top: false,
                child: Material(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: context.l10n.cancel_selection,
                          onPressed: () => setState(_forwardSelection.clear),
                          icon: const Icon(Icons.close),
                        ),
                        Expanded(
                          child: Text(
                            context.l10n.messages_selected(
                              _forwardSelection.length,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        IconButton(
                          tooltip: context.l10n.forward_selected,
                          onPressed: _forwarding
                              ? null
                              : _forwardSelectedMessages,
                          icon: const Icon(Icons.send_outlined),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (_replying != null)
              _ReplyComposerPreview(
                message: _replying!,
                sender: _senderLabel(_replying!),
                onClose: () => setState(() => _replying = null),
              ),
            if (_forwardSelection.isEmpty &&
                _showAttachments &&
                !_readOnlyForLocalUser(container, conversation))
              ValueListenableBuilder<bool>(
                valueListenable: _composerViewOnce,
                builder: (context, pollBlocked, _) => _ChatAttachmentTray(
                  onCamera: () => _selectAttachment(
                    (selection) => selection is PluginMediaSelectionService
                        ? selection.pickForEditing(camera: true)
                        : selection.takePhoto(),
                  ),
                  onGallery: () => _selectAttachment(
                    (selection) => selection is PluginMediaSelectionService
                        ? selection.pickForEditing(camera: false)
                        : selection.pickGallery(),
                  ),
                  onFile: () => _selectAttachment(
                    (selection) => selection.pickDocuments(),
                  ),
                  pollBlocked: pollBlocked || isPersonalNotes(conversation.id),
                  onPoll: () {
                    // Anketler tek gosterimlik gonderilemez; anahtar sessizce
                    // yok sayiliyor ve sonraki metne kaliyordu (QA Bulgu 15).
                    if (_composerViewOnce.value) {
                      _notice(context, context.l10n.poll_view_once_unsupported);
                      return;
                    }
                    setState(() => _showAttachments = false);
                    unawaited(_showPollDialog(conversation));
                  },
                ),
              ),
            if (!conversation.isGroup &&
                !isPersonalNotes(conversation.id) &&
                conversation.peerId != container.session.userId &&
                container.session.phoneNumber?.trim().isNotEmpty == true &&
                !_readOnlyForLocalUser(container, conversation) &&
                _forwardSelection.isEmpty &&
                ModalRoute.isCurrentOf(context) == true)
              if (container.settingsRuntime?.service case final settings?)
                if (container.onboardingRuntime?.service case final onboarding?)
                  PhoneSharingTip(
                    key: ObjectKey(onboarding),
                    settings: settings,
                    onboarding: onboarding,
                  ),
            if (_forwardSelection.isEmpty &&
                !_peerBlocked &&
                !conversation.hasLeftGroup(container.session.userId))
              if (_mentionSuggestions(container, conversation)
                  case final suggestions when suggestions.isNotEmpty)
                _MentionSuggestions(
                  candidates: suggestions,
                  onSelected: _pickMention,
                ),
            if (_forwardSelection.isEmpty &&
                !_peerBlocked &&
                !conversation.hasLeftGroup(container.session.userId))
              _ChatComposer(
                controller: _input,
                onTap: _onComposerTap,
                onChanged: (value) => _onComposerChanged(conversation, value),
                onAttach: () =>
                    setState(() => _showAttachments = !_showAttachments),
                onRecord: () => _recordVoiceNote(conversation),
                onSend: (isViewOnce) =>
                    _sendComposerText(repo, conversation, isViewOnce),
                readOnly: _readOnlyForLocalUser(container, conversation),
                viewOnce: _composerViewOnce,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildChatTimeline({
    required Conversation conversation,
    required AppContainer container,
    required List<LocalMessage> messages,
    required List<CallHistoryEntry> calls,
  }) {
    _handleTimelineSnapshot(messages, calls);
    if (messages.isEmpty && calls.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: _EncryptionInfoPill(empty: true),
        ),
      );
    }
    final canUnpin =
        !conversation.isGroup ||
        conversation.groupAdmins.contains(container.session.userId);
    // Sabitlenmis mesaj yuklu sayfanin disinda (eski) olabilir; bant ayri
    // izlenir.
    final pinnedStream = _pinnedStream ??= relistenable(
      () => container.conversations.watchPinnedMessage(conversation.id),
    );
    return Column(
      children: [
        StreamBuilder<LocalMessage?>(
          stream: pinnedStream,
          builder: (context, snapshot) {
            final pinned = snapshot.data;
            if (pinned == null) return const SizedBox.shrink();
            return _PinnedMessageBanner(
              message: pinned,
              canUnpin: canUnpin,
              onTap: () => _scrollToMessage(pinned.id),
              onUnpin: () => _unpinMessage(pinned),
            );
          },
        ),
        Expanded(
          child: Stack(
            children: [
              NotificationListener<ScrollStartNotification>(
                onNotification: (event) {
                  if (event.depth == 0 && event.dragDetails != null) {
                    _scrollToEndRequest++;
                  }
                  return false;
                },
                child: _buildMessageList(
                  messages,
                  calls,
                  onCallBack: _canCall(conversation)
                      ? (type) => _startCall(context, conversation, type)
                      : null,
                ),
              ),
              PositionedDirectional(
                end: 16,
                bottom: 16,
                child: AnimatedScale(
                  duration: const Duration(milliseconds: 180),
                  scale: _nearBottom ? 0 : 1,
                  child: IgnorePointer(
                    ignoring: _nearBottom,
                    // Gizliyken ekran okuyucu da gormesin (QA 2026-10-13 T1).
                    child: ExcludeSemantics(
                      excluding: _nearBottom,
                      child: _ScrollToBottomAction(
                        unseenCount: _unseenCount,
                        onPressed: _scrollToBottom,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _peerSubtitle(Conversation conversation, AppPeerActivity activity) {
    if (activity.isTyping) return context.l10n.conversation_typing;
    if (conversation.isGroup) {
      return context.l10n.members_count(conversation.groupMembers.length);
    }
    if (activity.isOnline) return context.l10n.chat_online;
    final lastSeen = activity.lastSeen;
    // Savunma: 2000 oncesi bir "son gorulme" gercek olamaz (epoch 0).
    if (lastSeen != null && lastSeen.year >= 2000) {
      final local = lastSeen.toLocal();
      final now = DateTime.now();
      final material = MaterialLocalizations.of(context);
      final formatted = _sameCalendarDay(local, now)
          ? material.formatTimeOfDay(TimeOfDay.fromDateTime(local))
          : material.formatShortDate(local);
      return context.l10n.chat_last_seen(formatted);
    }
    return context.l10n.chat_e2ee;
  }

  void _onMessageScroll() {
    if (!_messageScroll.hasClients) return;
    final position = _messageScroll.position;
    // En uste yaklasinca bir sayfa daha; liste yukari buyudugu icin
    // gorunen icerik yerinde kalir.
    if (position.pixels - position.minScrollExtent < 800) _loadOlderPage();
    final distance =
        _messageScroll.position.maxScrollExtent - _messageScroll.offset;
    final nearBottom = distance <= 72;
    if (nearBottom == _nearBottom && (!nearBottom || _unseenCount == 0)) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _nearBottom = nearBottom;
      if (nearBottom) _unseenCount = 0;
    });
  }

  Stream<List<LocalMessage>> _messagesFor(
    ConversationRepository repo,
    AppContainer container,
    Conversation conversation,
  ) {
    if (_streamsConversationId != conversation.id) _callsStream = null;
    if (_streamsConversationId != conversation.id ||
        _streamsLimit != _messageLimit ||
        _messagesStream == null) {
      _streamsConversationId = conversation.id;
      _streamsLimit = _messageLimit;
      final limit = _messageLimit;
      _messagesStream = relistenable(
        () => repo.watchMessages(conversation.id, limit: limit),
      );
    }
    return _messagesStream!;
  }

  void _handleTimelineSnapshot(
    List<LocalMessage> messages,
    List<CallHistoryEntry> calls,
  ) {
    final callIds = {for (final call in calls) call.id};
    final ids = {for (final message in messages) message.id};
    final previous = _knownMessageIds;
    final previousCalls = _knownCallIds;
    if (previous != null &&
        setEquals(callIds, previousCalls) &&
        setEquals(previous, ids)) {
      return;
    }
    _knownMessageIds = ids;
    _knownCallIds = callIds;
    final fresh = previous == null
        ? const <LocalMessage>[]
        : messages.where((message) => !previous.contains(message.id)).toList();
    // Kullanici kendi gonderdigini gormek ister: yukaridayken dosya/anket
    // gonderince ekran yerinde kaliyor, "en yeni" rozeti kendi mesajlarini
    // sayiyordu (QA 2026-10-12 Bulgu 10). Rozet yalniz gelenleri sayar.
    final sentByMe = fresh.any((message) => message.isOutgoing);
    final added = previous == null
        ? 0
        : fresh.where((message) => !message.isOutgoing).length +
              callIds.difference(previousCalls).length;
    final shouldFollow = previous == null || _nearBottom || sentByMe;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_messageScroll.hasClients) return;
      if (!_initialNavigationDone &&
          _accessGranted &&
          (widget.initialMessageId != null || widget.openStarred)) {
        _initialNavigationDone = true;
        _openInitialTarget();
        return;
      }
      if (shouldFollow) {
        unawaited(_alignToTimelineEnd());
        if (!_nearBottom || _unseenCount != 0) {
          setState(() {
            _nearBottom = true;
            _unseenCount = 0;
          });
        }
      } else if (added > 0) {
        setState(() => _unseenCount += added);
      }
    });
  }

  Future<void> _openInitialTarget() async {
    if (widget.initialMessageId != null) {
      _scrollToMessage(widget.initialMessageId!);
      return;
    }
    final service = AppContainerScope.of(context).chatInfoRuntime?.service;
    if (service == null) return;
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => SharedContentBrowser(
          service: service,
          conversationId: _conversation!.id,
          section: SharedContentSection.starred,
          closeOnBackground: _conversation!.isLocked,
        ),
      ),
    );
    if (mounted && id != null) _scrollToMessage(id);
  }

  List<LocalMessage> get _searchMatches {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    return _latestMessages
        .where((message) => message.searchText.toLowerCase().contains(query))
        .toList(growable: false);
  }

  void _updateSearch(String _) {
    final matches = _searchMatches;
    setState(() {
      _searchIndex = 0;
      _highlightedMessageId = matches.firstOrNull?.id;
    });
    if (matches.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToMessage(matches.first.id, transient: false),
      );
    }
  }

  void _moveSearch(int delta) {
    final matches = _searchMatches;
    if (matches.isEmpty) return;
    setState(() {
      _searchIndex = (_searchIndex + delta) % matches.length;
      if (_searchIndex < 0) _searchIndex += matches.length;
      _highlightedMessageId = matches[_searchIndex].id;
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToMessage(matches[_searchIndex].id, transient: false),
    );
  }

  void _closeSearch() {
    _search.clear();
    setState(() {
      _showSearch = false;
      _searchIndex = 0;
      _highlightedMessageId = null;
    });
  }

  /// Yalniz ekrandaki ogeler kurulur. Onceden her cizimde tum gecmis icin
  /// balon nesneleri olusturuluyordu; uzun sohbette her setState gecmisin
  /// boyuyla buyuyordu.
  ///
  /// Liste [_anchorTime] cizgisinde iki parcadir. Cizginin ustu (eski
  /// sayfalar ve sifreleme notu) `center` sliver'inin oncesinde oldugu icin
  /// YUKARI dogru buyur: eski sayfa eklenince gorunen icerik yerinde kalir.
  /// Alti asagi dogru buyur: yeni mesaj eklenince de icerik kaymaz.
  Widget _buildMessageList(
    List<LocalMessage> messages,
    List<CallHistoryEntry> calls, {
    required ValueChanged<CallType>? onCallBack,
  }) {
    final items = _timelineItems(messages, calls, onCallBack: onCallBack);
    final anchor = _anchorTime;
    final older = <_TimelineItem>[];
    final newer = <_TimelineItem>[];
    for (final item in items) {
      final at = item.at;
      if (anchor != null && (at == null || at.isBefore(anchor))) {
        older.add(item);
      } else {
        newer.add(item);
      }
    }
    // Cizginin ustundeki parca asagidan yukari kurulur: ilk oge cizgiye en
    // yakin (en yeni) olandir.
    final olderUpward = older.reversed.toList(growable: false);
    // Keep the bottom padding in the same lazy list as the final event.
    newer.add(
      _TimelineItem(
        _timelineEndKey,
        null,
        () => SizedBox(key: _timelineEndKey, height: 24),
      ),
    );
    Map<Key, int> indexOf(List<_TimelineItem> list) => {
      for (var index = 0; index < list.length; index++) list[index].key: index,
    };
    final olderIndex = indexOf(olderUpward);
    final newerIndex = indexOf(newer);
    const newerKey = ValueKey('chat-message-list-newer');
    return CustomScrollView(
      key: const ValueKey('chat-message-list'),
      controller: _messageScroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      center: newerKey,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) => olderUpward[index].build(),
              childCount: olderUpward.length,
              // Yeni sayfa eklenince kurulu ogeler (ses oynatici, acilmis
              // uzun metin) yerini kaybetmez.
              findChildIndexCallback: (key) => olderIndex[key],
            ),
          ),
        ),
        SliverPadding(
          key: newerKey,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) => newer[index].build(),
              childCount: newer.length,
              findChildIndexCallback: (key) => newerIndex[key],
            ),
          ),
        ),
      ],
    );
  }

  /// Yuklu sayfa en eski mesaja ulasmadiysa bir sayfa daha ister.
  void _loadOlderPage() {
    if (_pageLoading || _reachedStart) return;
    setState(() {
      // Sohbet acikken bir sayfayi asacak kadar buyuduyse cizgi simdi konur.
      if (_latestMessages.isNotEmpty) {
        _anchorTime ??= _latestMessages.first.timestamp;
      }
      _messageLimit += _pageSize;
    });
  }

  /// Yuklu sayfada olmayan bir yanit hedefini bir kez getirir.
  LocalMessage? _replyTarget(String id) {
    if (_replyTargets.containsKey(id)) return _replyTargets[id];
    if (_replyTargetsLoading.add(id)) {
      final repo = AppContainerScope.of(context).conversations;
      unawaited(
        repo.getMessage(id).then((message) {
          if (!mounted) return;
          setState(() => _replyTargets[id] = message);
        }, onError: (Object _) => _replyTargets[id] = null),
      );
    }
    return null;
  }

  List<_TimelineItem> _timelineItems(
    List<LocalMessage> messages,
    List<CallHistoryEntry> calls, {
    required ValueChanged<CallType>? onCallBack,
  }) {
    final replyById = {for (final message in messages) message.id: message};
    _messageOrder = [for (final message in messages) message.id];
    final timeline =
        <({DateTime timestamp, LocalMessage? message, CallHistoryEntry? call})>[
          for (final message in messages)
            (timestamp: message.timestamp, message: message, call: null),
          for (final call in calls)
            (timestamp: call.timestamp, message: null, call: call),
        ]..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final items = <_TimelineItem>[
      _TimelineItem(
        const ValueKey('chat-encryption-pill'),
        null,
        () => const Padding(
          key: ValueKey('chat-encryption-pill'),
          padding: EdgeInsets.symmetric(horizontal: 32, vertical: 8),
          child: Center(child: _EncryptionInfoPill()),
        ),
      ),
    ];
    DateTime? previousDay;
    final albums = <String, List<LocalMessage>>{};
    final albumByMessage = <String, String>{};
    if (!_showSearch && _forwardSelection.isEmpty) {
      String? lastGroup;
      String? run;
      for (final entry in timeline) {
        final m = entry.message;
        final previous = lastGroup;
        lastGroup = null;
        if (m == null ||
            m.replyToId != null ||
            m.isDeleted ||
            m.id == _highlightedMessageId ||
            m.contentType != MessageContentType.image ||
            m.isViewOnce ||
            m.isMediaPreviewDeferred ||
            m.filePath == null ||
            m.status == MessageStatus.failed ||
            m.status == MessageStatus.sending ||
            m.reactions != null ||
            m.isPinned ||
            m.isStarred ||
            m.id == widget.initialMessageId)
          continue;
        final match = RegExp(
          r'^(album-\d+-[a-f0-9]{24})_\d+$',
        ).firstMatch(m.id);
        if (match == null) continue;
        final day = DateUtils.dateOnly(m.timestamp.toLocal());
        final group = '${m.senderId}/$day/${match[1]}';
        if (previous != group ||
            run == null ||
            albums[run]!.length >= 10 ||
            (m.caption?.isNotEmpty ?? false)) {
          run = m.id;
        }
        lastGroup = group;
        albumByMessage[m.id] = run;
        (albums[run] ??= []).add(m);
      }
    }
    for (final entry in timeline) {
      final local = entry.timestamp.toLocal();
      if (previousDay == null || !_sameCalendarDay(previousDay, local)) {
        final label = _dateLabel(local);
        final key = ValueKey(
          'chat-date-${local.year}-${local.month}-${local.day}',
        );
        items.add(
          _TimelineItem(
            key,
            // Gun ayiricisi gece yarisina baglanir: o gunun eski mesajlari
            // sonradan yuklense de ayirici cizginin ayni tarafinda kalir.
            DateTime(local.year, local.month, local.day),
            () => KeyedSubtree(key: key, child: _ChatDateSeparator(label)),
          ),
        );
        previousDay = local;
      }
      final call = entry.call;
      if (call != null) {
        final key = ValueKey('chat-call-${call.id}');
        items.add(
          _TimelineItem(
            key,
            call.timestamp,
            () => KeyedSubtree(
              key: key,
              child: _CallActivityCard(call, onCallBack: onCallBack),
            ),
          ),
        );
        continue;
      }
      final message = entry.message!;
      final key = _messageKeys.putIfAbsent(message.id, GlobalKey.new);
      final album = albums[albumByMessage[message.id]];
      if (album != null && album.length >= 2) {
        if (message != album.first) continue;
        items.add(
          _TimelineItem(
            key,
            message.timestamp,
            () => Align(
              key: key,
              alignment: message.isOutgoing
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              child: Card(
                child: SizedBox(
                  width: 264,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_conversation!.isGroup && !message.isOutgoing)
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(_senderLabel(message)),
                        ),
                      GridView.builder(
                        physics: const NeverScrollableScrollPhysics(),
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(4),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 3,
                              mainAxisSpacing: 3,
                            ),
                        itemCount: album.length,
                        itemBuilder: (context, index) {
                          final photo = album[index];
                          return _AlbumTile(
                            key: index == 0
                                ? null
                                : _messageKeys.putIfAbsent(
                                    photo.id,
                                    GlobalKey.new,
                                  ),
                            photo: photo,
                            onOpen: () => _openMessage(context, photo),
                            onActions: () => _showMessageActions(photo),
                            onReply: _canReply(photo)
                                ? () => _replyTo(photo)
                                : null,
                          );
                        },
                      ),
                      if (message.caption?.isNotEmpty == true)
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(message.caption!),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(6),
                        child: Text(
                          TimeOfDay.fromDateTime(
                            message.timestamp.toLocal(),
                          ).format(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        continue;
      }
      items.add(
        _TimelineItem(
          key,
          message.timestamp,
          () => KeyedSubtree(
            key: key,
            child: message.contentType == MessageContentType.system
                ? _SystemMessageBanner(message)
                : _messageRow(
                    message,
                    message.replyToId == null
                        ? null
                        : replyById[message.replyToId] ??
                              _replyTarget(message.replyToId!),
                  ),
          ),
        ),
      );
    }
    return items;
  }

  Widget _messageRow(LocalMessage message, LocalMessage? replyMessage) {
    final selecting = _forwardSelection.isNotEmpty;
    final canForward = _canForward(message);
    final bubble = _MessageBubble(
      memberLabel: _memberLabel,
      message: message,
      showReactionCounts: _conversation!.isGroup,
      mentionLabels: _conversation!.isGroup ? _mentionHighlightLabels() : null,
      senderLabel: _conversation!.isGroup && !message.isOutgoing
          ? _senderLabel(message)
          : null,
      replyMessage: replyMessage,
      onReplyTap: replyMessage == null
          ? null
          : () => _scrollToMessage(replyMessage.id),
      replySenderLabel: replyMessage == null
          ? null
          : _senderLabel(replyMessage),
      highlighted: _highlightedMessageId == message.id,
      searchQuery: _showSearch ? _search.text.trim() : '',
      onTap: selecting
          ? () => _toggleForwardSelection(message)
          : () => _openMessage(context, message),
      onVote: selecting
          ? (_) => _toggleForwardSelection(message)
          : (option) => _votePoll(message, option),
      onLongPress: selecting
          ? () => _toggleForwardSelection(message)
          : () {
              unawaited(SecureChatHaptics.longPress());
              _showMessageActions(message);
            },
    );
    final selectable = selecting
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: canForward ? () => _toggleForwardSelection(message) : null,
            child: Row(
              children: [
                if (canForward)
                  Checkbox(
                    value: _forwardSelection.contains(message.id),
                    onChanged: canForward
                        ? (_) => _toggleForwardSelection(message)
                        : null,
                  ),
                Expanded(child: IgnorePointer(child: bubble)),
              ],
            ),
          )
        : bubble;
    if (selecting || !_canReply(message)) return selectable;
    return _SwipeToReply(
      key: ValueKey('chat-reply-${message.id}'),
      onReply: () => _replyTo(message),
      child: selectable,
    );
  }

  void _replyTo(LocalMessage message) => setState(() {
    _replying = message;
    _showAttachments = false;
  });

  String _senderLabel(LocalMessage message) {
    if (message.isOutgoing) return context.l10n.chat_you;
    if (_conversation?.isGroup != true) {
      return context.conversationTitle(_conversation!);
    }
    return _memberLabel(message.senderId);
  }

  String _memberLabel(String id) {
    final identity = _groupIdentities[id];
    final name = identity?.displayName.trim() ?? '';
    if (name.isNotEmpty && name != id) return name;
    final phone = identity?.phoneNumber.trim() ?? '';
    return phone.isNotEmpty ? phone : context.l10n.group_unknown_member;
  }

  bool _canReply(LocalMessage message) =>
      !message.isViewOnce &&
      !message.isDeleted &&
      message.contentType != MessageContentType.system;

  String _dateLabel(DateTime date) {
    final now = DateTime.now();
    if (_sameCalendarDay(date, now)) return context.l10n.chat_today;
    if (_sameCalendarDay(date, now.subtract(const Duration(days: 1)))) {
      return context.l10n.chat_yesterday;
    }
    return MaterialLocalizations.of(context).formatFullDate(date);
  }

  bool _sameCalendarDay(DateTime first, DateTime second) =>
      first.year == second.year &&
      first.month == second.month &&
      first.day == second.day;

  Future<void> _scrollToBottom() async {
    if (!_messageScroll.hasClients) return;
    setState(() {
      _nearBottom = true;
      _unseenCount = 0;
    });
    await _alignToTimelineEnd(animate: true);
  }

  /// Lazy slivers estimate the extent until the last row has been laid out.
  /// Follow the marker below all messages and calls as that estimate settles.
  Future<void> _alignToTimelineEnd({bool animate = false}) async {
    final request = ++_scrollToEndRequest;
    for (var step = 0; step < 24; step++) {
      if (!mounted ||
          !_messageScroll.hasClients ||
          request != _scrollToEndRequest)
        return;
      final position = _messageScroll.position;
      final end = _timelineEndKey.currentContext?.findRenderObject();
      if (end != null && end.attached) {
        await position.ensureVisible(
          end,
          alignment: 1,
          duration: animate && step == 0
              ? const Duration(milliseconds: 260)
              : Duration.zero,
          curve: Curves.easeOutCubic,
        );
        if (!mounted ||
            request != _scrollToEndRequest ||
            !_messageScroll.hasClients ||
            position.extentAfter <= .5)
          return;
      } else {
        position.jumpTo(position.maxScrollExtent);
      }
      SchedulerBinding.instance.scheduleFrame();
      await SchedulerBinding.instance.endOfFrame;
    }
  }

  void _onComposerTap() {
    unawaited(_scrollToBottom());
    _composerScrollTimer?.cancel();
    _composerScrollTimer = Timer(const Duration(milliseconds: 380), () {
      if (mounted) unawaited(_scrollToBottom());
    });
  }

  void _scheduleMessageExpiry(List<LocalMessage> messages) {
    final now = DateTime.now();
    DateTime? next;
    for (final message in messages) {
      final expiry = message.expiresAt;
      if (expiry == null) continue;
      if (next == null || expiry.isBefore(next)) next = expiry;
    }
    final nextMs = next?.millisecondsSinceEpoch;
    if (_scheduledExpiryAt == nextMs) return;
    _messageExpiryTimer?.cancel();
    _scheduledExpiryAt = nextMs;
    if (next == null) return;
    final delay = next.isAfter(now)
        ? next.difference(now) + const Duration(milliseconds: 50)
        : Duration.zero;
    _messageExpiryTimer = Timer(delay, () async {
      _scheduledExpiryAt = null;
      final runtime = mounted
          ? AppContainerScope.of(context).backgroundRuntime
          : null;
      await runtime?.expireMessages();
    });
  }

  void _scrollToMessage(
    String messageId, {
    bool transient = true,
    int attempt = 0,
  }) {
    final target = _messageKeys[messageId]?.currentContext;
    if (target == null) {
      // Hedef henuz cizilmemis. Sirasindan kaba bir konum tahmin edip oraya
      // atliyoruz; bir sonraki karede oge olusunca kesin hizalama yapilir.
      // Tahmin tutmazsa birkac kez daha yaklasilir, sonra sessizce birakilir.
      if (!_messageScroll.hasClients) return;
      final index = _messageOrder.indexOf(messageId);
      if (index < 0) {
        // Hedef yuklu sayfada degil: daha eski sayfalar acilir. Sohbetin
        // basina ulasildiysa (sayfa dolmadi) mesaj bu sohbette yok.
        if (attempt >= 200 || _reachedStart) return;
        if (!_pageLoading) setState(() => _messageLimit += _pageSize);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _scrollToMessage(
            messageId,
            transient: transient,
            attempt: attempt + 1,
          );
        });
        return;
      }
      if (attempt >= 204 || _messageOrder.length < 2) return;
      final position = _messageScroll.position;
      final span = position.maxScrollExtent - position.minScrollExtent;
      final estimate =
          position.minScrollExtent +
          span * (index / (_messageOrder.length - 1));
      _messageScroll.jumpTo(
        estimate.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scrollToMessage(messageId, transient: transient, attempt: attempt + 1);
      });
      return;
    }
    Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      alignment: 0.45,
    );
    if (!transient) return;
    _highlightTimer?.cancel();
    setState(() => _highlightedMessageId = messageId);
    _highlightTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted && !_showSearch) {
        setState(() => _highlightedMessageId = null);
      }
    });
  }

  Future<void> _unpinMessage(LocalMessage message) async {
    final interactions = AppContainerScope.of(
      context,
    ).chatInfoRuntime?.interactions;
    if (interactions == null) return;
    if (!await interactions.setPinned(message.id, false) && mounted) {
      _notice(context, context.l10n.pin_failed);
    }
  }

  bool _readOnlyForLocalUser(
    AppContainer container,
    Conversation conversation,
  ) =>
      conversation.isReadOnlyFor(container.session.userId) ||
      (!conversation.isGroup && _peerBlocked);

  void _onComposerChanged(Conversation conversation, String value) {
    final clean = value
        .replaceAll(RegExp(r'[\x00-\x09\x0B\x0C\x0E-\x1F\x7F]'), '')
        .characters
        .take(10000)
        .join();
    if (clean != value) {
      _input.value = TextEditingValue(
        text: clean,
        selection: TextSelection.collapsed(offset: clean.length),
      );
    }
    _updateMentionQuery(conversation);
    if (isPersonalNotes(conversation.id)) return;
    final activity = AppContainerScope.of(context).chatInfoRuntime?.activity;
    if (activity != null) {
      unawaited(activity.updateTyping(conversation, clean.trim().isNotEmpty));
    }
  }

  void _persistDraft(String conversationId) {
    final repo = _draftRepository;
    if (repo == null || _draftLoadedFor != conversationId) return;
    // Cikis sirasinda veritabani kapanmis olabilir; taslak kaybi uygulamayi
    // dusurmemeli.
    unawaited(repo.saveDraft(conversationId, _input.text).onError((_, _) {}));
  }

  Future<void> _restoreDraft(
    ConversationRepository repo,
    String conversationId,
  ) async {
    final String? draft;
    try {
      draft = await repo.loadDraft(conversationId);
    } catch (_) {
      return;
    }
    if (!mounted || _conversation?.id != conversationId) return;
    _draftLoadedFor = conversationId;
    if (draft == null || _input.text.isNotEmpty) return;
    setState(() {
      _input.value = TextEditingValue(
        text: draft!,
        selection: TextSelection.collapsed(offset: draft.length),
      );
    });
  }

  void _updateMentionQuery(Conversation conversation) {
    final query = conversation.isGroup
        ? activeMentionQuery(_input.value)
        : null;
    if (query?.start == _mentionQuery?.start &&
        query?.text == _mentionQuery?.text) {
      return;
    }
    setState(() => _mentionQuery = query);
  }

  List<MentionCandidate> _mentionSuggestions(
    AppContainer container,
    Conversation conversation,
  ) {
    final query = _mentionQuery;
    if (query == null || !conversation.isGroup) return const [];
    final unknown = context.l10n.group_unknown_member;
    final candidates = [
      for (final id in conversation.groupMembers)
        if (id != container.session.userId && _memberLabel(id) != unknown)
          MentionCandidate(userId: id, label: _memberLabel(id)),
    ];
    return filterMentionCandidates(candidates, query.text);
  }

  /// Grup mesajlarinda vurgulanacak adlar: uyelerin bu cihazdaki adlari ve
  /// numaralari ile kendi adim ve numaram.
  List<String> _mentionHighlightLabels() {
    final session = AppContainerScope.of(context).session;
    return [
      for (final identity in _groupIdentities.values) ...[
        identity.displayName,
        identity.phoneNumber,
      ],
      ?session.displayName,
      ?session.phoneNumber,
    ];
  }

  void _pickMention(MentionCandidate candidate) {
    final query = _mentionQuery;
    if (query == null) return;
    _input.value = insertMention(_input.value, query, candidate);
    setState(() {
      _pickedMentions[candidate.userId] = candidate.label;
      _mentionQuery = null;
    });
  }

  Future<void> _sendComposerText(
    ConversationRepository repo,
    Conversation conversation,
    bool isViewOnce,
  ) async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    unawaited(SecureChatHaptics.light());
    final replyToId = _replying?.id;
    final mentionedUserIds = conversation.isGroup
        ? resolveMentionedUserIds(text, _pickedMentions)
        : const <String>[];
    _input.clear();
    // Uygulama gonderimden hemen sonra kapanirsa eski taslak geri gelmemeli.
    unawaited(repo.saveDraft(conversation.id, null).onError((_, _) {}));
    setState(() {
      _replying = null;
      _showAttachments = false;
      _mentionQuery = null;
      _pickedMentions.clear();
    });
    await AppContainerScope.of(context).chatInfoRuntime?.activity.stopTyping();
    await repo.sendText(
      conversation.id,
      text,
      replyToId: replyToId,
      isViewOnce: isViewOnce,
      mentionedUserIds: mentionedUserIds,
    );
  }

  Future<void> _selectAttachment(
    Future<List<MediaAttachment>> Function(MediaSelectionService) select,
  ) async {
    final selection = AppContainerScope.of(
      context,
    ).mediaRuntime?.mediaSelection;
    if (selection == null) {
      _notice(context, context.l10n.file_transfer_unavailable);
      return;
    }
    setState(() => _showAttachments = false);
    await _selectMedia(context, () => select(selection));
  }

  Future<void> _authorizeConversation(Conversation conversation) async {
    if (_accessChecking) return;
    setState(() => _accessChecking = true);
    final runtime = AppContainerScope.of(context).chatAccessRuntime;
    final credentials = runtime.credentials;
    final hasPassword =
        credentials != null && await credentials.hasCredential(conversation.id);
    if (!mounted) return;
    final allowed = hasPassword
        ? await showVerifyChatPasswordDialog(
            context,
            chatName: conversation.peerName,
            verify: (password) =>
                credentials.verifyPassword(conversation.id, password),
          )
        : await runtime.service.authorize(conversation);
    if (!mounted) return;
    if (!allowed) {
      setState(() => _accessChecking = false);
      return;
    }
    setState(() {
      _accessGranted = true;
      _accessChecking = false;
    });
    unawaited(_offerSharedFiles(conversation));
    await _markRead(conversation.id);
  }

  Future<void> _markRead(String conversationId) async {
    if (!_isConversationVisible) return;
    final messageIds = _latestMessages
        .where((message) => !message.isOutgoing)
        .map((message) => message.id)
        .toSet();
    // Delayed messages can sort before the newest item in the conversation.
    if (_markedRead &&
        messageIds.length == _readMessageIds.length &&
        _readMessageIds.containsAll(messageIds))
      return;
    _markedRead = true;
    _readMessageIds = messageIds;
    final container = AppContainerScope.of(context);
    final receipts = container.readReceiptRuntime?.service;
    try {
      if (receipts != null) {
        await receipts.markConversationRead(conversationId);
      } else {
        await container.conversations.markConversationRead(conversationId);
      }
      if (mounted) {
        container.notificationRuntime?.coordinator.markConversationRead(
          conversationId,
        );
      }
    } catch (_) {
      _markedRead = false;
      rethrow;
    }
  }

  bool get _isConversationVisible {
    if (!mounted ||
        !_accessGranted ||
        ModalRoute.of(context)?.isCurrent == false)
      return false;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  void _syncNotificationVisibility() {
    _notificationRuntime = AppContainerScope.of(context).notificationRuntime;
    final coordinator = _notificationRuntime?.coordinator;
    if (_isConversationVisible) {
      coordinator?.setActiveConversation(_conversation?.id, owner: this);
    } else {
      coordinator?.clearActiveConversation(this);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    _syncNotificationVisibility();
    // Uygulama arka planda kapatilabilir; taslak o ana kadar yazilmis olmali.
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        _conversation != null) {
      _persistDraft(_conversation!.id);
    }
    if (state == AppLifecycleState.resumed && _conversation != null) {
      unawaited(_markReadSafely(_conversation!.id));
      if (_awaitingContactAdd) {
        _awaitingContactAdd = false;
        unawaited(_syncAfterContactAdd(AppContainerScope.of(context)));
      }
    }
  }

  /// Kartta kisinin kim oldugu: paylasilan ad ve numara.
  String _unknownPeerIdentity(BuildContext context, Conversation conversation) {
    var title = context.conversationTitle(conversation).trim();
    // Ad bilinmiyorsa basliktaki "Bilinmeyen kisi" kartta tekrarlanmaz.
    if (title == context.l10n.unknown_contact) title = '';
    final phone = conversation.peerPhone.trim();
    if (title.isEmpty || phone.isEmpty || title == phone) {
      return title.isEmpty ? phone : title;
    }
    return '$title · $phone';
  }

  /// Sistemin kisi ekleme ekranini paylasilan ad ve numarayla acar.
  Future<void> _addPeerToContacts(Conversation conversation) async {
    final contacts = AppContainerScope.of(context).contacts;
    final sharedName = conversation.peerName == conversation.peerId
        ? ''
        : conversation.peerName;
    final opened =
        await contacts?.openAddToDeviceContacts(
          phone: conversation.peerPhone,
          sharedName: sharedName,
        ) ??
        false;
    if (!mounted) return;
    if (opened) {
      _awaitingContactAdd = true;
    } else {
      _notice(context, context.l10n.add_to_contacts_failed);
    }
  }

  /// Kullanici kaydettiyse kisi rehber eslemesiyle bilinir hale gelir ve
  /// kart kendiliginden kalkar; vazgectiyse kart yerinde kalir.
  Future<void> _syncAfterContactAdd(AppContainer container) async {
    try {
      // Kisi az once eklendi; aralik beklenmeden eslenmeli.
      await container.contacts?.importAndDiscover(force: true);
    } catch (_) {
      // Izin verilmedi ya da ag yok; kart yerinde kalir, yeniden denenebilir.
    }
    if (mounted) await _refreshKnownContact(container);
  }

  Future<void> _markReadSafely(String conversationId) async {
    try {
      await _markRead(conversationId);
    } catch (_) {
      // A later frame/reconnect retries the receipt. Rendering must not create
      // an uncaught asynchronous failure.
    }
  }

  Future<void> _recordVoiceNote(Conversation conversation) async {
    final runtime = AppContainerScope.of(context).mediaRuntime;
    if (runtime == null) {
      _notice(context, context.l10n.voice_service_unavailable);
      return;
    }
    final draft = await showModalBottomSheet<VoiceNoteDraft>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: true,
      builder: (_) => _VoiceRecorderSheet(recorder: runtime.voiceNotes),
    );
    if (!mounted || draft == null) return;
    try {
      final outcome = await runtime.mediaMessages.sendVoiceNote(
        conversationId: conversation.id,
        recipientId: conversation.peerId,
        draft: draft,
        isGroup: conversation.isGroup,
        groupMembers: conversation.groupMembers,
      );
      if (!mounted) return;
      if (outcome.result is FileTransferFailure) {
        final failure = outcome.result as FileTransferFailure;
        if (!failure.retryable) {
          _notice(context, context.l10n.voice_send_failed(failure.message));
        }
      }
    } catch (error) {
      if (mounted) {
        _notice(context, context.l10n.voice_send_failed('$error'));
      }
    }
  }

  Future<void> _selectMedia(
    BuildContext context,
    Future<List<MediaAttachment>> Function() select,
  ) async {
    if (AppContainerScope.of(context).mediaRuntime == null) {
      _notice(context, context.l10n.file_transfer_unavailable);
      return;
    }
    try {
      final selected = await select();
      if (mounted && selected.isNotEmpty) await _previewAndSend(selected);
    } catch (error) {
      if (mounted) _notice(context, context.l10n.media_pick_failed('$error'));
    }
  }

  Future<bool> _shareTargetAvailable(Conversation target) async {
    final container = AppContainerScope.of(context);
    bool sameSession() =>
        container.session.isLoggedIn &&
        container.session.sessionEpoch == widget.shareSessionEpoch;
    if (!sameSession() || !_accessGranted) return false;
    final conversations = await container.conversations
        .watchConversations()
        .first;
    final current = conversations.where((c) => c.id == target.id).firstOrNull;
    if (current == null ||
        current.peerId != target.peerId ||
        current.isGroup != target.isGroup ||
        current.isLocked && !target.isLocked ||
        _readOnlyForLocalUser(container, current))
      return false;
    final blocked =
        !current.isGroup &&
        (await container.safety?.blockList.isBlocked(current.peerId) ?? false);
    return mounted &&
        sameSession() &&
        !blocked &&
        ModalRoute.of(context)?.isCurrent == true;
  }

  Future<void> _offerSharedFiles(Conversation target) async {
    final share = widget.sharedFiles;
    if (share == null || _shareStarted) return;
    _shareStarted = true;
    try {
      if (!await _shareTargetAvailable(target)) {
        if (mounted) _notice(context, context.l10n.read_only_chat);
        return;
      }
      if (mounted) await _previewAndSend(share.attachments, share: share);
    } catch (error) {
      if (mounted) _notice(context, context.l10n.media_send_failed('$error'));
    } finally {
      await share.finish();
    }
  }

  Future<void> _previewAndSend(
    List<MediaAttachment> attachments, {
    IncomingShare? share,
  }) async {
    final conversation =
        ModalRoute.of(context)?.settings.arguments as Conversation? ??
        const Conversation(
          id: 'peer-ayse',
          peerId: 'peer-ayse',
          peerName: 'Ayse Demir',
          peerPhone: '',
        );
    final request = await Navigator.push<MediaSendRequest>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MediaPreviewScreen(
          attachments: attachments,
          recipient: share == null
              ? null
              : context.conversationTitle(conversation),
          initialViewOnce: _composerViewOnce.value,
        ),
      ),
    );
    if (!mounted || request == null) return;
    final runtime = AppContainerScope.of(context).mediaRuntime;
    if (runtime == null) {
      _notice(context, context.l10n.file_transfer_unavailable);
      return;
    }
    if (share != null) {
      if (!await _shareTargetAvailable(conversation)) {
        if (mounted) _notice(context, context.l10n.read_only_chat);
        return;
      }
      await share.markSubmitted();
      if (!mounted ||
          AppContainerScope.of(context).session.sessionEpoch !=
              widget.shareSessionEpoch)
        return;
    }
    // Anahtar bu gonderimde kullanildi; sonraki metne tasinmaz.
    _composerViewOnce.value = false;
    late final List<MediaSendOutcome> outcomes;
    Directory? staging;
    final session = AppContainerScope.of(context).session;
    final epoch = session.sessionEpoch;
    try {
      final prepared = <MediaAttachment>[];
      for (final (index, source) in request.attachments.indexed) {
        if (!source.isImage) {
          prepared.add(source);
          continue;
        }
        staging ??= await Directory.systemTemp.createTemp('elcim-photo-');
        prepared.add(
          await preparePhoto(
            source,
            staging,
            index,
            request.quality,
            request.edits[index],
          ),
        );
      }
      if (!mounted || session.sessionEpoch != epoch || !_accessGranted) return;
      outcomes = await runtime.mediaMessages.send(
        conversationId: conversation.id,
        recipientId: conversation.peerId,
        attachments: prepared,
        isGroup: conversation.isGroup,
        groupMembers: conversation.groupMembers,
        caption: request.caption,
        isViewOnce: request.isViewOnce,
      );
    } catch (error) {
      if (mounted) _notice(context, context.l10n.media_send_failed('$error'));
      return;
    } finally {
      if (staging != null && await staging.exists())
        await staging.delete(recursive: true);
    }
    if (!mounted) return;
    final failures = outcomes
        .where(
          (outcome) =>
              outcome.result is FileTransferFailure &&
              !(outcome.result as FileTransferFailure).retryable,
        )
        .toList();
    if (failures.isNotEmpty) {
      final first = failures.first.result as FileTransferFailure;
      _notice(
        context,
        context.l10n.media_failed(failures.length, first.message),
      );
    }
  }

  Future<void> _openMessage(BuildContext context, LocalMessage message) async {
    if (!_accessGranted) return;
    if (message.isViewOnce && message.contentType == MessageContentType.text) {
      if (message.isOutgoing || message.isViewed || message.content.isEmpty) {
        return;
      }
      final runtime = AppContainerScope.of(context).mediaRuntime;
      if (runtime == null) return;
      final snapshot = message.content;
      if (!await runtime.mediaMessages.markViewOnceViewed(message)) return;
      if (!context.mounted) {
        runtime.mediaMessages.finishViewOnce(message.id);
        return;
      }
      try {
        await Navigator.push<void>(
          context,
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (viewerContext) => ViewOnceScreenProtection(
              child: Scaffold(
                backgroundColor: Colors.black,
                appBar: AppBar(
                  backgroundColor: Colors.black,
                  foregroundColor: Colors.white,
                  leading: IconButton(
                    tooltip: viewerContext.l10n.action_close,
                    onPressed: () => Navigator.pop(viewerContext),
                    icon: const Icon(Icons.close),
                  ),
                  title: Text(viewerContext.l10n.view_once_protected),
                ),
                body: SafeArea(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        snapshot,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      } finally {
        runtime.mediaMessages.finishViewOnce(message.id);
      }
      return;
    }
    if (!message.isFileMessage) return;
    if (message.isViewOnce && (message.isOutgoing || message.isViewed)) return;
    final runtime = AppContainerScope.of(context).mediaRuntime;
    if (runtime == null) {
      _notice(context, context.l10n.media_not_found);
      return;
    }
    try {
      final refreshed = await runtime.mediaMessages.activateMediaPreview(
        message,
      );
      if (!context.mounted || !_accessGranted) return;
      if (refreshed == null) {
        _notice(context, context.l10n.media_not_found);
        return;
      }
      message = refreshed;
    } catch (_) {
      if (context.mounted && _accessGranted) {
        _notice(context, context.l10n.media_not_found);
      }
      return;
    }
    if (message.isViewOnce) {
      if (!await runtime.mediaMessages.markViewOnceViewed(message)) return;
    }
    if (!context.mounted || !_accessGranted) {
      if (message.isViewOnce) runtime.mediaMessages.finishViewOnce(message.id);
      return;
    }
    try {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => MediaViewerScreen(
            message: message,
            fileActions: runtime.localFiles,
            onViewOnceClosed: () =>
                runtime.mediaMessages.finishViewOnce(message.id),
          ),
        ),
      );
    } finally {
      if (message.isViewOnce) runtime.mediaMessages.finishViewOnce(message.id);
    }
  }

  /// Ekranin kendi context'ini kullanir. Ek paneli anket secilince kapanir;
  /// onun context'i pencere kapandiktan sonra gecersizdir ve servis aramasi
  /// hata verip anketi dusururdu (QA 2026-10-13 T15).
  Future<void> _showPollDialog(
    Conversation conversation, {
    bool event = false,
  }) async {
    final poll = await showDialog<PollData>(
      context: context,
      builder: (_) => _CreatePollDialog(event: event),
    );
    if (!mounted || poll == null) return;
    final service = AppContainerScope.of(context).chatInfoRuntime?.polls;
    if (service == null) return _notice(context, context.l10n.poll_unavailable);
    final outcome = await service.create(conversation.id, poll);
    if (mounted && outcome != SendMessageOutcome.sent) {
      _notice(context, context.l10n.poll_send_failed);
    }
  }

  Future<void> _votePoll(LocalMessage message, int option) async {
    final service = AppContainerScope.of(context).chatInfoRuntime?.polls;
    if (service == null) return;
    if (!await service.vote(message.id, option) && mounted) {
      _notice(context, context.l10n.vote_send_failed);
    }
  }

  Future<void> _showMessageActions(LocalMessage message) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final conversation = _conversation!;
    final userId = AppContainerScope.of(context).session.userId;
    final canPin =
        !conversation.isGroup ||
        (!conversation.hasLeftGroup(userId) &&
            conversation.groupAdmins.contains(userId));
    final hasOtherPinned = _latestMessages.any(
      (item) =>
          item.id != message.id &&
          item.isPinned &&
          !item.isDeleted &&
          (item.expiresAt == null || item.expiresAt!.isAfter(DateTime.now())),
    );
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final bottomSafeArea = MediaQuery.viewPaddingOf(sheetContext).bottom;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  key: const ValueKey('message-action-list'),
                  padding: const EdgeInsets.only(bottom: 8),
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Wrap(
                        alignment: WrapAlignment.spaceEvenly,
                        children: [
                          for (final emoji in allowedMessageReactions)
                            IconButton(
                              key: ValueKey('message-reaction-$emoji'),
                              tooltip: emoji,
                              onPressed: () =>
                                  Navigator.pop(sheetContext, 'emoji:$emoji'),
                              icon: Text(
                                emoji,
                                style: const TextStyle(
                                  fontSize: 24,
                                  fontFamily: 'Apple Color Emoji',
                                  fontFamilyFallback: ['Noto Color Emoji'],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.reply),
                      title: Text(sheetContext.l10n.msg_action_reply),
                      onTap: () => Navigator.pop(sheetContext, 'reply'),
                    ),
                    if (!message.isViewOnce &&
                        !message.isDeleted &&
                        message.expiresAt == null)
                      ListTile(
                        leading: const Icon(Icons.alarm_add),
                        title: Text(sheetContext.l10n.remind_me),
                        onTap: () => Navigator.pop(sheetContext, 'remind'),
                      ),
                    if (_canCopy(message))
                      ListTile(
                        key: const ValueKey('message-action-copy'),
                        leading: const Icon(Icons.copy_outlined),
                        title: Text(sheetContext.l10n.msg_action_copy),
                        onTap: () => Navigator.pop(sheetContext, 'copy'),
                      ),
                    if (!message.isViewOnce &&
                        !message.isDeleted &&
                        message.contentType != MessageContentType.system)
                      ListTile(
                        leading: const Icon(Icons.forward_outlined),
                        title: Text(sheetContext.l10n.msg_action_forward),
                        onTap: () => Navigator.pop(sheetContext, 'forward'),
                      ),
                    if (message.isOutgoing)
                      ListTile(
                        leading: const Icon(Icons.info_outline),
                        title: Text(sheetContext.l10n.msg_action_info),
                        onTap: () => Navigator.pop(sheetContext, 'info'),
                      ),
                    ListTile(
                      leading: Icon(
                        message.isStarred ? Icons.star : Icons.star_border,
                      ),
                      title: Text(
                        message.isStarred
                            ? sheetContext.l10n.remove_star
                            : sheetContext.l10n.add_star,
                      ),
                      onTap: () => Navigator.pop(sheetContext, 'star'),
                    ),
                    if (canPin && (message.isPinned || !hasOtherPinned))
                      ListTile(
                        key: const ValueKey('message-action-pin'),
                        leading: Icon(
                          message.isPinned
                              ? Icons.push_pin
                              : Icons.push_pin_outlined,
                        ),
                        title: Text(
                          message.isPinned
                              ? sheetContext.l10n.unpin
                              : sheetContext.l10n.pin,
                        ),
                        onTap: () => Navigator.pop(sheetContext, 'pin'),
                      ),
                    if (message.isOutgoing &&
                        message.contentType == MessageContentType.text &&
                        !message.isViewOnce &&
                        DateTime.now().difference(message.timestamp) <=
                            const Duration(minutes: 15))
                      ListTile(
                        leading: const Icon(Icons.edit_outlined),
                        title: Text(sheetContext.l10n.msg_action_edit),
                        onTap: () => Navigator.pop(sheetContext, 'edit'),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: EdgeInsets.only(bottom: bottomSafeArea + 8),
                child: ListTile(
                  key: const ValueKey('message-action-delete'),
                  leading: Icon(
                    Icons.delete_outline,
                    color: Theme.of(sheetContext).colorScheme.error,
                  ),
                  title: Text(
                    sheetContext.l10n.conv_delete,
                    style: TextStyle(
                      color: Theme.of(sheetContext).colorScheme.error,
                    ),
                  ),
                  onTap: () => Navigator.pop(sheetContext, 'delete'),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    if (action == 'remind') {
      final time = await pickFutureTime(context);
      if (!mounted || time == null) return;
      final strings = context.l10n;
      try {
        final plugin = FlutterLocalNotificationsPlugin();
        final permission =
            await plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.areNotificationsEnabled() ??
            await plugin
                .resolvePlatformSpecificImplementation<
                  IOSFlutterLocalNotificationsPlugin
                >()
                ?.checkPermissions()
                .then((settings) => settings?.isEnabled);
        if (permission == false) throw StateError('Notifications disabled');
        final hash = hashes.sha256.convert(utf8.encode(message.id)).toString();
        await plugin.zonedSchedule(
          id: 0x60000000 | int.parse(hash.substring(0, 7), radix: 16),
          scheduledDate: tz.TZDateTime.from(time, tz.UTC),
          title: strings.remind_me,
          body: strings.reminder_body,
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
              'elcim_reminders',
              strings.remind_me,
              importance: Importance.high,
            ),
            iOS: const DarwinNotificationDetails(
              presentAlert: true,
              presentSound: true,
            ),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: _conversation?.isLocked == false
              ? message.conversationId
              : null,
        );
        if (mounted) _notice(context, strings.reminder_done);
      } catch (_) {
        if (mounted) _notice(context, strings.reminder_failed);
      }
      return;
    }
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: message.content));
      await HapticFeedback.selectionClick();
      return;
    }
    if (action == 'forward') {
      setState(() {
        _replying = null;
        _forwardSelection.add(message.id);
      });
      return;
    }
    if (action == 'info') {
      await _showMessageInfo(message);
      return;
    }
    final service = AppContainerScope.of(context).chatInfoRuntime?.interactions;
    if (service == null) return;
    if (action.startsWith('emoji:')) {
      if (!await service.toggleReaction(message.id, action.substring(6)) &&
          mounted) {
        _notice(context, context.l10n.reaction_failed);
      }
      return;
    }
    switch (action) {
      case 'reply':
        setState(() => _replying = message);
        return;
      case 'star':
        await service.setStarred(message.id, !message.isStarred);
        return;
      case 'pin':
        if (!await service.setPinned(message.id, !message.isPinned) &&
            mounted) {
          _notice(context, context.l10n.pin_failed);
        }
        return;
      case 'edit':
        await _editMessage(service, message);
        return;
      case 'delete':
        await _deleteMessage(service, message);
        return;
    }
  }

  bool _canForward(LocalMessage message) =>
      !message.isViewOnce &&
      !message.isDeleted &&
      message.contentType != MessageContentType.system;

  bool _canCopy(LocalMessage message) =>
      message.contentType == MessageContentType.text &&
      !message.isViewOnce &&
      !message.isDeleted &&
      message.content.isNotEmpty;

  void _toggleForwardSelection(LocalMessage message) {
    if (!_canForward(message)) return;
    setState(() {
      if (!_forwardSelection.remove(message.id)) {
        _forwardSelection.add(message.id);
      }
    });
  }

  Future<void> _forwardSelectedMessages() async {
    if (_forwarding) return;
    final container = AppContainerScope.of(context);
    final service = container.forwardRuntime?.service;
    if (service == null) {
      _notice(context, context.l10n.forward_service_unavailable);
      return;
    }
    final target = await pickShareConversation(
      context,
      container.conversations.watchConversations(),
    );
    if (!mounted || target == null || _forwarding) return;
    final selectedIds = Set<String>.from(_forwardSelection);
    if (selectedIds.isEmpty) return;
    // Close selection mode immediately once a target is picked so slow file
    // forwards cannot leave the bar open and trigger accidental duplicate sends.
    setState(() {
      _forwarding = true;
      _forwardSelection.clear();
    });
    try {
      final messages = await container.conversations
          .watchMessages(_conversation!.id)
          .first;
      final selected = messages
          .where((message) => selectedIds.contains(message.id))
          .where(_canForward)
          .toList(growable: false);
      if (!mounted || selected.isEmpty) return;
      final outcomes = await service.forwardAll(
        sources: selected,
        target: target,
      );
      if (!mounted) return;
      final sent = outcomes
          .where((outcome) => outcome == ForwardMessageOutcome.sent)
          .length;
      final encryptionFailures = outcomes
          .where((outcome) => outcome == ForwardMessageOutcome.encryptionFailed)
          .length;
      _notice(
        context,
        encryptionFailures > 0
            ? context.l10n.forward_encryption_result(sent, encryptionFailures)
            : sent == outcomes.length
            ? context.l10n.forward_sent(sent)
            : context.l10n.forward_partial(sent, outcomes.length - sent),
      );
    } finally {
      if (mounted) {
        setState(() => _forwarding = false);
      } else {
        _forwarding = false;
      }
    }
  }

  Future<void> _showMessageInfo(LocalMessage message) {
    final container = AppContainerScope.of(context);
    final conversation = _conversation!;
    final messages = container.conversations.watchMessages(conversation.id);
    return showDialog<void>(
      context: context,
      builder: (context) => StreamBuilder<List<LocalMessage>>(
        stream: messages,
        initialData: [message],
        builder: (context, snapshot) {
          final current = snapshot.data
              ?.where((item) => item.id == message.id && !item.isDeleted)
              .firstOrNull;
          if (snapshot.hasError || current == null) {
            return AlertDialog(
              title: Text(context.l10n.message_info),
              content: Text(context.l10n.no_records),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(context.l10n.action_close),
                ),
              ],
            );
          }
          return _MessageInfoDialog(
            message: current,
            conversation: conversation,
            localUserId: container.session.userId ?? '',
            recipientLabels: {
              for (final member in {
                ...conversation.groupMembers,
                ...current.receiptRecipients ?? const <String>[],
                ...current.deliveredTo,
                ...current.readBy,
              })
                member: _memberLabel(member),
            },
          );
        },
      ),
    );
  }

  Future<void> _editMessage(
    MessageInteractionService service,
    LocalMessage message,
  ) async {
    final content = await showDialog<String>(
      context: context,
      // Controller dialog'un yasam dongusune ait; cikis animasyonu
      // surerken dispose edilmemeli (bkz TextControllerScope).
      builder: (context) => TextControllerScope(
        initialText: message.content,
        builder: (context, controller) => AlertDialog(
          title: Text(context.l10n.msg_edit_title),
          content: TextField(
            controller: controller,
            maxLength: 10000,
            maxLines: 5,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: Text(context.l10n.save),
            ),
          ],
        ),
      ),
    );
    if (content != null &&
        !await service.edit(message.id, content) &&
        mounted) {
      _notice(context, context.l10n.edit_failed);
    }
  }

  Future<void> _deleteMessage(
    MessageInteractionService service,
    LocalMessage message,
  ) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.l10n.msg_delete_title),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'local'),
            child: Text(context.l10n.msg_action_delete_for_me),
          ),
          if (message.isOutgoing)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'everyone'),
              child: Text(context.l10n.delete_for_everyone),
            ),
        ],
      ),
    );
    if (choice == 'local') await service.deleteLocally(message.id);
    if (choice == 'everyone' &&
        !await service.deleteForEveryone(message.id) &&
        mounted) {
      _notice(context, context.l10n.delete_signal_failed);
    }
  }

  bool _canCall(Conversation conversation) =>
      !isPersonalNotes(conversation.id) &&
      !_peerBlocked &&
      !conversation.hasLeftGroup(AppContainerScope.of(context).session.userId);

  void _startCall(
    BuildContext context,
    Conversation conversation,
    CallType type,
  ) {
    Navigator.of(context).pushNamed(
      '/calls',
      arguments: CallRouteArguments(
        peerId: conversation.peerId,
        peerName: conversation.peerName,
        callType: type,
        isGroupCall: conversation.isGroup,
        peerIds: conversation.groupMembers,
      ),
    );
  }

  Future<void> _refreshKnownContact(AppContainer container) async {
    final conversation = _conversation;
    final contacts = container.contacts;
    if (conversation == null || conversation.isGroup || contacts == null) {
      return;
    }
    final known = await contacts.isKnownContact(conversation.peerId);
    if (!mounted || _conversation?.id != conversation.id) return;
    if (_peerUnknown == known) setState(() => _peerUnknown = !known);
  }

  Future<void> _refreshBlocked(AppContainer container) async {
    final conversation = _conversation;
    if (conversation == null || conversation.isGroup) return;
    final blocked =
        await container.safety?.blockList.isBlocked(conversation.peerId) ??
        false;
    if (!mounted || _conversation?.id != conversation.id) return;
    if (blocked != _peerBlocked) setState(() => _peerBlocked = blocked);
  }

  void _notice(BuildContext context, String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handleMenu(
    BuildContext context,
    Conversation conversation,
    String value,
  ) async {
    final container = AppContainerScope.of(context);
    final audit = container.auditRuntime?.service;
    if (value == 'export') {
      if (audit == null)
        return _notice(context, context.l10n.export_unavailable);
      try {
        final exported = await audit.exportConversation(conversation.id);
        await FilePicker.platform.saveFile(
          dialogTitle: context.l10n.chat_export,
          fileName: exported.fileName,
          type: FileType.custom,
          allowedExtensions: const ['txt'],
          bytes: Uint8List.fromList(utf8.encode(exported.text)),
        );
        if (context.mounted) _notice(context, context.l10n.chat_exported);
      } catch (error) {
        if (context.mounted) _notice(context, '$error');
      }
      return;
    }
    if (value == 'group_info') {
      await _openGroupInfo(conversation);
      return;
    }
    if (value == 'chat_info') {
      await _openChatInfo(conversation);
      return;
    }
    if (value == 'block') {
      final blocked = await toggleBlockFlow(context, conversation.peerId);
      if (blocked != null && mounted) setState(() => _peerBlocked = blocked);
      return;
    }
    if (value == 'report') {
      if (conversation.isGroup) {
        await reportGroupFlow(
          context,
          admins: conversation.groupAdmins,
          members: conversation.groupMembers,
        );
      } else {
        await reportUserFlow(context, conversation.peerId);
        if (mounted) await _refreshBlocked(container);
      }
      return;
    }
    if (value == 'toggle_export') {
      if (audit == null) {
        return _notice(context, context.l10n.group_policy_unavailable);
      }
      try {
        await audit.toggleGroupExport(
          conversation.id,
          !conversation.isExportEnabled,
        );
        if (context.mounted) {
          _notice(
            context,
            conversation.isExportEnabled
                ? context.l10n.export_disabled
                : context.l10n.export_enabled,
          );
        }
      } catch (error) {
        if (context.mounted) _notice(context, '$error');
      }
      return;
    }
    if (value == 'export_history') {
      await Navigator.pushNamed(
        context,
        '/export-history',
        arguments: conversation,
      );
      return;
    }
    final chatInfo = container.chatInfoRuntime?.service;
    if (value == 'event') {
      await _showPollDialog(conversation, event: true);
      return;
    }
    if (value == 'date') {
      final date = await showDatePicker(
        context: context,
        firstDate: DateTime(1970),
        lastDate: DateTime.now(),
      );
      if (date == null || !context.mounted) return;
      final rows = await AppContainerScope.of(
        context,
      ).conversations.watchMessages(conversation.id).first;
      if (!context.mounted) return;
      final hit = rows
          .where((m) => DateUtils.isSameDay(m.timestamp.toLocal(), date))
          .firstOrNull;
      if (hit == null) return _notice(context, context.l10n.no_messages_date);
      _scrollToMessage(hit.id);
      return;
    }
    if (value == 'search') {
      setState(() {
        _showSearch = true;
        _showAttachments = false;
        // Sohbet ici arama tum gecmiste yapilir; yalniz bu acik eylemde
        // butun mesajlar yuklenir.
        _messageLimit = 1 << 30;
      });
      return;
    }
    if (value == 'timer') {
      await _showDisappearingTimer(conversation);
      return;
    }
    if (value == 'mute') {
      await chatInfo?.setMuted(conversation.id, !conversation.isMuted);
      if (context.mounted) {
        _notice(
          context,
          conversation.isMuted
              ? context.l10n.chat_unmuted
              : context.l10n.chat_muted,
        );
      }
      return;
    }
    if (value == 'clear') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.clear_chat_confirm),
          content: Text(context.l10n.clear_chat_body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.cd_clear),
            ),
          ],
        ),
      );
      if (confirmed == true) {
        await chatInfo?.clearMessages(conversation.id);
        if (context.mounted) _notice(context, context.l10n.chat_cleared);
      }
    }
  }

  Future<void> _openChatInfo(Conversation conversation) async {
    final result = await Navigator.pushNamed<ChatInfoResult>(
      context,
      '/chat-info',
      arguments: conversation,
    );
    if (!mounted || result == null) return;
    if (result.lockEnabled) {
      setState(() {
        _conversation = conversation.copyWith(isLocked: true);
        _accessGranted = false;
        _accessChecking = false;
      });
      return;
    }
    final messageId = result.messageId;
    if (messageId != null) {
      _scrollToMessage(messageId);
    }
  }

  Future<void> _openGroupInfo(Conversation conversation) async {
    final result = await Navigator.pushNamed<Object?>(
      context,
      '/group-info',
      arguments: conversation,
    );
    if (!mounted) return;
    if (result is ChatInfoResult && result.messageId != null) {
      _scrollToMessage(result.messageId!);
      return;
    }
    if (result != true) return;
    setState(() {
      _conversation = conversation.copyWith(isLocked: true);
      _accessGranted = false;
      _accessChecking = false;
    });
  }

  Future<void> _showDisappearingTimer(Conversation conversation) async {
    final options = <Duration>[
      Duration.zero,
      const Duration(hours: 1),
      const Duration(days: 1),
      const Duration(days: 7),
      const Duration(days: 30),
    ];
    final selected = await showModalBottomSheet<Duration>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AzureSheetHeading(context.l10n.disappearing_messages),
            for (final duration in options)
              AzureOptionTile(
                selected: duration == conversation.disappearingDuration,
                icon: duration == Duration.zero
                    ? Icons.timer_off_outlined
                    : Icons.timer_outlined,
                // Sistem satiriyla ayni etiket; 1 saat "0 gun" yaziliyordu
                // (QA 2026-10-13 T17).
                title: disappearingTimerDurationLabel(
                  context.l10n,
                  duration.inMilliseconds,
                ),
                onTap: () => Navigator.pop(sheetContext, duration),
              ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
    if (!mounted || selected == null) return;
    await AppContainerScope.of(context).chatInfoRuntime?.service
        .setDisappearingTimerForConversation(conversation.id, selected);
    if (mounted) {
      setState(() {
        _conversation = conversation.copyWith(disappearingDuration: selected);
      });
    }
  }
}

/// Sohbet zaman cizgisinde bir oge; widget yalniz ekrana gelince kurulur.
class _TimelineItem {
  const _TimelineItem(this.key, this.at, this.build);

  final Key key;

  /// Liste bu zamana gore cizginin ustune ya da altina yerlesir; `null`
  /// (sifreleme notu) her zaman en ustte.
  final DateTime? at;
  final Widget Function() build;
}

Future<DateTime?> pickFutureTime(BuildContext context) async {
  final now = DateTime.now();
  final day = await showDatePicker(
    context: context,
    firstDate: now,
    lastDate: DateTime(now.year + 5),
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
  );
  if (time == null) return null;
  final result = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  if (result.isAfter(DateTime.now())) return result;
  if (context.mounted)
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.feature_failed)));
  return null;
}
