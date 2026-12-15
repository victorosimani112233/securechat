import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/models.dart';
import '../../groups/group_invite.dart';
import '../../l10n/l10n.dart';
import '../../widgets/invite_sender.dart';
import '../../services/app_container.dart';

void _failed(BuildContext context) {
  if (context.mounted)
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.invite_invalid)));
}

Future<void> showGroupInvite(BuildContext context, String id) async {
  final groups = AppContainerScope.of(context).groupRuntime?.service;
  if (groups == null) return;
  try {
    final link = (await groups.issueInvite(id)).uri.toString();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(c.l10n.group_link),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              QrImageView(data: link, size: 218, backgroundColor: Colors.white),
              Text(c.l10n.invite_info),
              SelectableText(link, style: Theme.of(c).textTheme.bodySmall),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: c.l10n.msg_action_copy,
            icon: const Icon(Icons.copy),
            onPressed: () => Clipboard.setData(ClipboardData(text: link)),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.share),
            label: Text(c.l10n.share),
            onPressed: () => sendInvite(c, groupLink: link),
          ),
        ],
      ),
    );
  } catch (_) {
    if (context.mounted) _failed(context);
  }
}

Future<bool> _confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(c.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(c.l10n.confirm),
          ),
        ],
      ),
    ) ??
    false;

Future<void> requestGroupInvite(
  BuildContext context,
  GroupInvite invite,
) async {
  final app = AppContainerScope.of(context);
  final session = app.session;
  final epoch = session.sessionEpoch;
  if (invite.admin == session.userId || !session.isLoggedIn)
    return _failed(context);
  final approved = await _confirm(
    context,
    context.l10n.invite_request,
    '${context.l10n.invite_info}\n\n${invite.admin}',
  );
  if (!approved || !context.mounted || epoch != session.sessionEpoch) return;
  try {
    if (await app.safety?.blockList.isBlocked(invite.admin) ?? false)
      throw StateError('Blocked');
    if (epoch != session.sessionEpoch) return;
    await app.conversations.sendText(invite.admin, invite.request);
  } catch (_) {
    if (context.mounted) _failed(context);
  }
}

Future<void> reviewGroupInvite(
  BuildContext context,
  LocalMessage message,
  String token,
) async {
  final groups = AppContainerScope.of(context).groupRuntime?.service;
  if (groups == null) return;
  try {
    final group = await groups.invitedGroup(token);
    if (!context.mounted) return;
    if (group == null) return _failed(context);
    if (await _confirm(
      context,
      context.l10n.invite_review,
      '${group.peerName}\n${message.senderId}',
    )) {
      await groups.approveInvite(token, message.id, message.senderId);
    }
  } catch (_) {
    if (context.mounted) _failed(context);
  }
}
