part of 'chat_screen.dart';

/// Uploads live in their own message bubble. Downloads have no stored message
/// yet, so show a small incoming attachment until persistence takes over.
class _ChatFileTransfers extends StatefulWidget {
  const _ChatFileTransfers({
    required this.manager,
    required this.conversationId,
    this.outgoing,
  });
  final FileTransferManager manager;
  final String conversationId;
  final LocalMessage? outgoing;

  @override
  State<_ChatFileTransfers> createState() => _ChatFileTransfersState();
}

class _ChatFileTransfersState extends State<_ChatFileTransfers> {
  Stream<List<TransferProgress>>? _stream;
  List<TransferProgress> _initial = const [];

  void _bind() {
    try {
      _stream = widget.manager.watchActiveTransfers(widget.conversationId);
      _initial = widget.manager.activeTransfersFor(widget.conversationId);
    } on NoSuchMethodError {
      // Some lightweight containers provide only the transfer send API.
      _stream = null;
      _initial = const [];
    }
  }

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(_ChatFileTransfers oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.manager != oldWidget.manager ||
        widget.conversationId != oldWidget.conversationId)
      _bind();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<TransferProgress>>(
    key: ValueKey(widget.conversationId),
    stream: _stream,
    initialData: _initial,
    builder: (context, snapshot) {
      final entries = snapshot.data ?? const [];
      final message = widget.outgoing;
      if (message != null) {
        final active = entries
            .where((p) => !p.incoming && p.messageId == message.id)
            .firstOrNull;
        return _AttachmentProgressTile(
          incoming: false,
          name: message.isViewOnce ? context.l10n.view_once : message.fileName,
          progress: active,
        );
      }
      final downloads = entries.where((p) => p.incoming).toList();
      if (downloads.isEmpty) return const SizedBox.shrink();
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 140),
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: downloads.length,
          itemBuilder: (context, index) {
            final item = downloads[index];
            return Align(
              alignment: AlignmentDirectional.centerStart,
              child: Container(
                key: ValueKey(item.transferId),
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsetsDirectional.fromSTEB(12, 2, 48, 4),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: _AttachmentProgressTile(
                  incoming: true,
                  name: item.fileName,
                  progress: item,
                ),
              ),
            );
          },
        ),
      );
    },
  );
}

class _AttachmentProgressTile extends StatelessWidget {
  const _AttachmentProgressTile({
    required this.incoming,
    required this.name,
    required this.progress,
  });
  final bool incoming;
  final String? name;
  final TransferProgress? progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = incoming
        ? context.l10n.file_receiving_banner
        : context.l10n.file_sending_banner;
    final p = progress;
    final percent = p != null && p.totalBytes > 0 && p.bytesTransferred > 0
        ? p.percent
        : null;
    return SizedBox(
      width: 232,
      child: Row(
        children: [
          SizedBox.square(
            dimension: 34,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    backgroundColor: theme.colorScheme.outlineVariant,
                    value: percent == null ? null : percent / 100,
                    semanticsLabel: label,
                    semanticsValue: percent == null ? null : '$percent%',
                  ),
                ),
                Icon(
                  incoming
                      ? Icons.arrow_downward_rounded
                      : Icons.arrow_upward_rounded,
                  size: 18,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name ?? context.l10n.file,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  percent == null ? label : '$label $percent%',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MediaMessageContent extends StatelessWidget {
  const _MediaMessageContent({required this.message, required this.outgoing});

  final LocalMessage message;
  final bool outgoing;

  /// Tek gosterim etiketi turu soyler; dosya "fotograf" degildir
  /// (QA 2026-10-12 Bulgu 14).
  String _viewOnceLabel(BuildContext context) {
    final mime = message.fileMimeType ?? '';
    if (mime.startsWith('image/')) return context.l10n.view_once_photo;
    if (mime.startsWith('video/')) return context.l10n.view_once_video;
    return context.l10n.view_once_file;
  }

  @override
  Widget build(BuildContext context) {
    // Balon `primary` ile DOLU degil: giden balon %19 tonlu bir YUZEY.
    // Bu yuzden yazi rengi `onPrimary` olamaz — koyu temada `onPrimary` koyu
    // bir renktir ve koyu balon uzerinde siyah yazi olarak gorunuyordu
    // (dosya adlari, ek adlari, anket metinleri). Duz mesaj metni zaten
    // `onSurface` mirasiyla cizildigi icin dogru olan da budur.
    final foreground = Theme.of(context).colorScheme.onSurface;
    // Gonderende "Acildi" yalniz alicinin acildi bildirimiyle (isViewed)
    // gorunur; onceden gonderilir gonderilmez yaziyordu (QA Bulgu 13).
    final opened = message.isViewOnce && message.isViewed;
    if (message.isViewOnce) {
      return SizedBox(
        width: 210,
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: foreground.withValues(alpha: 0.12),
              child: Text('1', style: TextStyle(color: foreground)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    opened ? context.l10n.opened : _viewOnceLabel(context),
                    style: TextStyle(color: foreground),
                  ),
                  if (!message.isOutgoing || opened)
                    Text(
                      opened
                          ? context.l10n.media_no_longer_available
                          : context.l10n.tap_to_open,
                      style: TextStyle(
                        color: foreground.withValues(alpha: 0.65),
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final path = message.filePath;
    final isImage = message.fileMimeType?.startsWith('image/') ?? false;
    return SizedBox(
      width: 240,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!message.isMediaPreviewDeferred &&
              (isImage || message.fileMimeType?.startsWith('video/') == true) &&
              path != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 240,
                  maxHeight: 360,
                ),
                child: FutureBuilder<String?>(
                  key: ValueKey('chat-media-path-${message.id}-$path'),
                  future: resolveChatMediaPath(context, path),
                  builder: (context, snapshot) {
                    final fallback = ListTile(
                      leading: Icon(
                        isImage
                            ? Icons.image_not_supported_outlined
                            : Icons.videocam_outlined,
                      ),
                      title: Text(message.fileName ?? context.l10n.file),
                    );
                    final localPath = snapshot.data;
                    if (localPath == null) return fallback;
                    // Balon en fazla 240x360; fotograf tam cozunurlukte
                    // cozulmez (12 MP = ~48 MB bellek).
                    return isImage
                        ? LocalImageView(
                            path: localPath,
                            fit: BoxFit.contain,
                            maxDecodeSize:
                                (360 * MediaQuery.devicePixelRatioOf(context))
                                    .round(),
                            errorBuilder: (_, _, _) => fallback,
                          )
                        : LocalVideoThumbnail(
                            path: localPath,
                            isViewOnce: false,
                            preserveAspectRatio: true,
                            fallback: fallback,
                          );
                  },
                ),
              ),
            )
          else
            Row(
              children: [
                Icon(Icons.insert_drive_file, color: foreground),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    message.fileName ?? context.l10n.file,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: foreground),
                  ),
                ),
              ],
            ),
          if (message.isMediaPreviewDeferred) ...[
            const SizedBox(height: 4),
            Text(
              context.l10n.tap_to_open,
              style: TextStyle(
                color: foreground.withValues(alpha: 0.65),
                fontSize: 11,
              ),
            ),
          ],
          if (message.caption?.trim().isNotEmpty == true) ...[
            const SizedBox(height: 6),
            Text(message.caption!.trim(), style: TextStyle(color: foreground)),
          ],
        ],
      ),
    );
  }
}

class _PollMessageContent extends StatefulWidget {
  const _PollMessageContent({
    required this.message,
    required this.onVote,
    required this.memberLabel,
  });
  final String Function(String) memberLabel;

  final LocalMessage message;
  final ValueChanged<int> onVote;
  @override
  State<_PollMessageContent> createState() => _PollMessageContentState();
}

String _localDateTime(BuildContext context, DateTime time) =>
    '${MaterialLocalizations.of(context).formatMediumDate(time.toLocal())} · ${TimeOfDay.fromDateTime(time.toLocal()).format(context)}';

class _PollMessageContentState extends State<_PollMessageContent> {
  Timer? _timer;
  bool _closing = false;
  LocalMessage get message => widget.message;
  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    PollData poll;
    try {
      poll = PollData.parse(message.content);
    } catch (_) {
      return Text(context.l10n.poll_load_failed);
    }
    final userId = AppContainerScope.of(context).session.userId ?? '';
    _timer?.cancel();
    if (!poll.expired && poll.endsAt != null) {
      _timer = Timer(poll.endsAt!.difference(DateTime.now()), () {
        if (mounted) setState(() {});
      });
    }
    // Balon `primary` ile DOLU degil: giden balon %19 tonlu bir YUZEY.
    // Bu yuzden yazi rengi `onPrimary` olamaz — koyu temada `onPrimary` koyu
    // bir renktir ve koyu balon uzerinde siyah yazi olarak gorunuyordu
    // (dosya adlari, ek adlari, anket metinleri). Duz mesaj metni zaten
    // `onSurface` mirasiyla cizildigi icin dogru olan da budur.
    final foreground = Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      width: 260,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.poll,
                color: Theme.of(context).colorScheme.secondary,
                size: 17,
              ),
              const SizedBox(width: 6),
              Text(
                poll.eventAt == null
                    ? context.l10n.poll
                    : context.l10n.group_event,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.secondary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            poll.question,
            style: TextStyle(color: foreground, fontWeight: FontWeight.w600),
          ),
          if (poll.eventAt != null)
            Text(_localDateTime(context, poll.eventAt!)),
          if (poll.expired)
            Text(context.l10n.poll_ended)
          else if (poll.endsAt != null && poll.eventAt == null)
            Text(
              '${context.l10n.poll_deadline} · ${_localDateTime(context, poll.endsAt!)}',
            ),
          Text(
            poll.singleChoice
                ? context.l10n.single_choice
                : context.l10n.multiple_choice,
            style: TextStyle(
              color: foreground.withValues(alpha: 0.6),
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 6),
          for (var index = 0; index < poll.options.length; index++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                key: Key('poll-option-$index'),
                onTap: poll.expired ? null : () => widget.onVote(index),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: (poll.votes[index]?.contains(userId) ?? false)
                          ? Colors.lightBlue
                          : foreground.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        poll.singleChoice
                            ? (poll.votes[index]?.contains(userId) ?? false)
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked
                            : (poll.votes[index]?.contains(userId) ?? false)
                            ? Icons.check_box
                            : Icons.check_box_outline_blank,
                        size: 18,
                        color: foreground,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              poll.options[index],
                              style: TextStyle(color: foreground),
                            ),
                            if (poll.eventAt != null &&
                                (poll.votes[index]?.isNotEmpty ?? false))
                              Text(
                                poll.votes[index]!
                                    .map(
                                      (id) => id == userId
                                          ? context.l10n.chat_you
                                          : widget.memberLabel(id),
                                    )
                                    .join(', '),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                      if ((poll.votes[index]?.length ?? 0) > 0)
                        Text(
                          '${poll.votes[index]!.length}',
                          style: TextStyle(color: foreground),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          if (!poll.expired && message.isOutgoing && userId == message.senderId)
            TextButton(
              onPressed: _closing
                  ? null
                  : () async {
                      final polls = AppContainerScope.of(
                        context,
                      ).chatInfoRuntime?.polls;
                      if (polls == null) return;
                      setState(() => _closing = true);
                      final ok = await polls
                          .closePoll(message.id)
                          .catchError((_) => false);
                      if (!context.mounted) return;
                      setState(() => _closing = false);
                      if (!ok)
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(context.l10n.feature_failed)),
                        );
                    },
              child: Text(context.l10n.poll_end),
            ),
          Text(
            context.l10n.total_votes(poll.totalVotes),
            style: TextStyle(
              color: foreground.withValues(alpha: 0.6),
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageInfoDialog extends StatelessWidget {
  const _MessageInfoDialog({
    required this.message,
    required this.conversation,
    required this.localUserId,
    required this.recipientLabels,
  });

  final LocalMessage message;
  final Conversation conversation;
  final String localUserId;
  final Map<String, String> recipientLabels;

  @override
  Widget build(BuildContext context) {
    final shareReads = AppContainerScope.of(context).session.shareReadReceipts;
    final expected = (message.receiptRecipients ?? const <String>[])
        .where((id) => id.isNotEmpty && id != localUserId)
        .toSet();
    bool validRecipient(String id) =>
        id.isNotEmpty &&
        id != localUserId &&
        (message.receiptRecipients == null || expected.contains(id));
    final deliveredIds = {
      ...message.deliveredTo,
      ...message.readBy,
    }.where(validRecipient).toSet();
    final readIds = shareReads
        ? message.readBy.where(validRecipient).toSet()
        : <String>{};
    String label(String id) => conversation.isGroup
        ? recipientLabels[id] ?? context.l10n.group_unknown_member
        : context.conversationTitle(conversation);
    // Old direct status has one unambiguous recipient; a group status does not.
    if (!conversation.isGroup && validRecipient(conversation.peerId)) {
      if (message.status == MessageStatus.delivered ||
          message.status == MessageStatus.read) {
        deliveredIds.add(conversation.peerId);
      }
      if (shareReads && message.status == MessageStatus.read) {
        readIds.add(conversation.peerId);
      }
    }
    final deliveredRecipients = deliveredIds.map(label).toList(growable: false);
    final readRecipients = readIds.map(label).toList(growable: false);
    final total = conversation.isGroup && expected.isNotEmpty
        ? expected.length
        : null;
    final localizations = MaterialLocalizations.of(context);
    final sentAt =
        '${localizations.formatFullDate(message.timestamp)} · '
        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(message.timestamp))}';
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.info_outline),
          const SizedBox(width: 8),
          Text(context.l10n.message_info),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.l10n.sent,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              Text(sentAt),
              const Divider(height: 24),
              _ReceiptSection(
                key: const ValueKey('message-info-delivered'),
                icon: Icons.done_all,
                title: context.l10n.delivered,
                active: deliveredRecipients.isNotEmpty,
                recipients: deliveredRecipients,
                recipientCount: total,
              ),
              const Divider(height: 24),
              _ReceiptSection(
                key: const ValueKey('message-info-read'),
                icon: Icons.done_all,
                title: context.l10n.read,
                active: readRecipients.isNotEmpty,
                recipients: readRecipients,
                recipientCount: shareReads ? total : null,
              ),
              if (message.status == MessageStatus.failed) ...[
                const Divider(height: 24),
                Text(
                  context.l10n.send_failed_no_plaintext,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.action_close),
        ),
      ],
    );
  }
}

class _ReceiptSection extends StatelessWidget {
  const _ReceiptSection({
    super.key,
    required this.icon,
    required this.title,
    required this.active,
    required this.recipients,
    this.recipientCount,
  });

  final IconData icon;
  final String title;
  final bool active;
  final List<String> recipients;
  final int? recipientCount;

  @override
  Widget build(BuildContext context) {
    final color = active
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                title,
                style: TextStyle(color: color, fontWeight: FontWeight.bold),
              ),
            ),
            if (recipientCount != null) ...[
              const SizedBox(width: 8),
              Text('${recipients.length}/$recipientCount'),
            ],
          ],
        ),
        const SizedBox(height: 8),
        if (!active || recipients.isEmpty)
          const Text('—')
        else
          for (final recipient in recipients)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  GeneratedAvatar(name: recipient, size: 32),
                  const SizedBox(width: 10),
                  Expanded(child: Text(recipient)),
                ],
              ),
            ),
      ],
    );
  }
}

Future<Conversation?> pickShareConversation(
  BuildContext context,
  Stream<List<Conversation>> conversations,
) => showDialog<Conversation>(
  context: context,
  builder: (_) => _ForwardConversationDialog(conversations: conversations),
);

class _ForwardConversationDialog extends StatefulWidget {
  const _ForwardConversationDialog({required this.conversations});

  final Stream<List<Conversation>> conversations;

  @override
  State<_ForwardConversationDialog> createState() =>
      _ForwardConversationDialogState();
}

class _ForwardConversationDialogState
    extends State<_ForwardConversationDialog> {
  final _search = TextEditingController();
  bool _picked = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.l10n.forward_to_chat),
      content: SizedBox(
        width: 420,
        height: 440,
        child: Column(
          children: [
            TextField(
              key: const Key('forward-conversation-search'),
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: context.l10n.conversations_search,
                prefixIcon: const Icon(Icons.search),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: StreamBuilder<List<Conversation>>(
                stream: widget.conversations,
                builder: (context, snapshot) {
                  final query = _search.text.trim().toLowerCase();
                  final conversations = (snapshot.data ?? const [])
                      .where((item) => !item.isArchived)
                      .where(
                        (item) =>
                            query.isEmpty ||
                            item.peerName.toLowerCase().contains(query) ||
                            item.peerPhone.toLowerCase().contains(query),
                      )
                      .toList(growable: false);
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (conversations.isEmpty) {
                    return Center(child: Text(context.l10n.chat_not_found));
                  }
                  return ListView.builder(
                    itemCount: conversations.length,
                    itemBuilder: (context, index) {
                      final conversation = conversations[index];
                      final readOnly = conversation.isReadOnlyFor(
                        AppContainerScope.of(context).session.userId,
                      );
                      return ListTile(
                        enabled: !readOnly,
                        leading: GeneratedAvatar(
                          name: conversation.peerName,
                          size: 40,
                        ),
                        title: Text(context.conversationTitle(conversation)),
                        subtitle: Text(
                          readOnly
                              ? context.l10n.read_only_chat
                              : conversation.isGroup
                              ? context.l10n.participant_count(
                                  conversation.groupMembers.length,
                                )
                              : conversation.peerPhone,
                        ),
                        trailing: conversation.isLocked
                            ? const Icon(Icons.lock_outline, size: 18)
                            : null,
                        onTap: readOnly || _picked
                            ? null
                            : () {
                                _picked = true;
                                Navigator.pop(context, conversation);
                              },
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
      ],
    );
  }
}

class _CreatePollDialog extends StatefulWidget {
  const _CreatePollDialog({this.event = false});
  final bool event;

  @override
  State<_CreatePollDialog> createState() => _CreatePollDialogState();
}

class _CreatePollDialogState extends State<_CreatePollDialog> {
  final _question = TextEditingController();
  final _options = List.generate(4, (_) => TextEditingController());
  var _optionCount = 2;
  var _singleChoice = true;
  DateTime? deadline;

  @override
  void dispose() {
    _question.dispose();
    for (final option in _options) {
      option.dispose();
    }
    super.dispose();
  }

  bool get _valid =>
      _question.text.trim().isNotEmpty &&
      (widget.event
          ? deadline?.isAfter(DateTime.now()) == true
          : _options
                    .take(_optionCount)
                    .where((item) => item.text.trim().isNotEmpty)
                    .length >=
                2);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.poll, color: Theme.of(context).colorScheme.secondary),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              widget.event
                  ? context.l10n.group_event
                  : context.l10n.create_poll,
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('poll-question'),
              controller: _question,
              maxLength: 500,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: context.l10n.question),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_outlined),
              title: Text(
                widget.event
                    ? context.l10n.event_start
                    : context.l10n.poll_deadline,
              ),
              subtitle: deadline == null
                  ? null
                  : Text(_localDateTime(context, deadline!)),
              trailing: deadline == null
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () => setState(() => deadline = null),
                    ),
              onTap: () async {
                final time = await pickFutureTime(context);
                if (mounted && time != null) setState(() => deadline = time);
              },
            ),
            if (!widget.event)
              for (var index = 0; index < _optionCount; index++)
                TextField(
                  key: Key('poll-create-option-$index'),
                  controller: _options[index],
                  maxLength: 200,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: context.l10n.option_number(index + 1),
                    suffixIcon: _optionCount > 2
                        ? IconButton(
                            tooltip: context.l10n.remove_option,
                            onPressed: () => setState(() {
                              for (
                                var move = index;
                                move < _optionCount - 1;
                                move++
                              ) {
                                _options[move].text = _options[move + 1].text;
                              }
                              _options[_optionCount - 1].clear();
                              _optionCount--;
                            }),
                            icon: const Icon(Icons.close),
                          )
                        : null,
                  ),
                ),
            if (!widget.event && _optionCount < 4)
              TextButton.icon(
                onPressed: () => setState(() => _optionCount++),
                icon: const Icon(Icons.add),
                label: Text(context.l10n.add_option),
              ),
            if (!widget.event)
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(
                    value: true,
                    label: Text(context.l10n.single_choice),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text(context.l10n.multiple_choice),
                  ),
                ],
                selected: {_singleChoice},
                onSelectionChanged: (value) =>
                    setState(() => _singleChoice = value.single),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: !_valid
              ? null
              : () => Navigator.pop(
                  context,
                  PollData(
                    question: _question.text.trim(),
                    eventAt: widget.event ? deadline : null,
                    endsAt: deadline,
                    options: widget.event
                        ? [
                            context.l10n.event_yes,
                            context.l10n.event_maybe,
                            context.l10n.event_no,
                          ]
                        : _options
                              .take(_optionCount)
                              .map((item) => item.text.trim())
                              .where((value) => value.isNotEmpty)
                              .toList(growable: false),
                    singleChoice: _singleChoice,
                  ),
                ),
          child: Text(context.l10n.create_group_action),
        ),
      ],
    );
  }
}
