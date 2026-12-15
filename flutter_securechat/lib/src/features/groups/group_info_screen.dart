import 'package:flutter/material.dart';
import 'invite_dialog.dart';

import '../../contacts/contact_service.dart';
import '../../core/models.dart';
import '../../export/export_audit_service.dart';
import '../../groups/group_management_service.dart';
import '../../l10n/l10n.dart';
import '../../groups/private_group_control.dart';
import '../../media/group_photo_picker.dart';
import '../../widgets/text_controller_scope.dart';
import '../../services/app_container.dart';
import '../../storage/storage_entities.dart';
import '../../widgets/avatar.dart';
import '../../widgets/azure_backdrop.dart';
import '../../widgets/chat_lock_dialog.dart';
import '../chat/chat_info_screen.dart';
import '../chat/shared_content_browser.dart';
import '../safety/safety_ui.dart';
import '../../widgets/system_inset_padding.dart';

class GroupInfoScreen extends StatelessWidget {
  const GroupInfoScreen({super.key});

  /// Testler galeri yerine sabit bir fotograf verebilsin diye degistirilebilir.
  @visibleForTesting
  static GroupPhotoPicker pickPhoto = pickGroupPhotoFromGallery;

  @override
  Widget build(BuildContext context) {
    final argument =
        ModalRoute.of(context)?.settings.arguments as Conversation?;
    final container = AppContainerScope.of(context);
    final groups = container.groupRuntime?.service;
    final audit = container.auditRuntime?.service;
    if (argument == null || groups == null) {
      return Scaffold(body: Center(child: Text(context.l10n.group_not_found)));
    }
    return StreamBuilder<ConversationEntity?>(
      stream: groups.watchGroup(argument.id),
      builder: (context, snapshot) {
        final group = snapshot.data;
        if (group == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return StreamBuilder<List<ContactEntity>>(
          stream: groups.watchContacts(),
          builder: (context, contactsSnapshot) =>
              StreamBuilder<Map<String, ContactIdentity>>(
                stream: groups.watchMemberIdentities(group.id),
                builder: (context, identitySnapshot) => _GroupInfoBody(
                  group: group,
                  contacts: contactsSnapshot.data ?? const [],
                  identities: identitySnapshot.data ?? const {},
                  groups: groups,
                  audit: audit,
                  routeArgument: argument,
                ),
              ),
        );
      },
    );
  }
}

class _GroupInfoBody extends StatelessWidget {
  const _GroupInfoBody({
    required this.group,
    required this.contacts,
    required this.identities,
    required this.groups,
    required this.audit,
    required this.routeArgument,
  });
  final ConversationEntity group;
  final List<ContactEntity> contacts;
  final Map<String, ContactIdentity> identities;
  final GroupManagementService groups;
  final ExportAuditService? audit;
  final Conversation routeArgument;

  @override
  Widget build(BuildContext context) {
    final members = _split(group.groupMembers);
    final admins = _split(group.groupAdmins).toSet();
    final isAdmin = groups.isLocalAdmin(group);
    final chatInfo = AppContainerScope.of(context).chatInfoRuntime?.service;
    return AzureBackdrop(
      child: Scaffold(
        appBar: AppBar(title: Text(context.l10n.group_info)),
        body: ListView(
          padding: withSystemBottomInset(
            context,
            const EdgeInsets.only(bottom: 32),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  _GroupPhoto(
                    group: group,
                    onEdit: isAdmin ? () => _editPhoto(context) : null,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          group.peerName,
                          style: Theme.of(context).textTheme.headlineSmall,
                          textAlign: TextAlign.center,
                        ),
                      ),
                      if (isAdmin)
                        IconButton(
                          tooltip: context.l10n.edit_group_name,
                          onPressed: () => _editName(context),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                    ],
                  ),
                  Text(context.l10n.members_count(members.length)),
                ],
              ),
            ),
            if (group.groupDescription != null || isAdmin)
              ListTile(
                key: const ValueKey('group-description'),
                leading: const Icon(Icons.notes_outlined),
                title: Text(
                  group.groupDescription ?? context.l10n.group_description_add,
                ),
                subtitle: group.groupDescription == null
                    ? null
                    : Text(context.l10n.group_description),
                trailing: isAdmin ? const Icon(Icons.edit_outlined) : null,
                onTap: isAdmin ? () => _editDescription(context) : null,
              ),
            const Divider(),
            SharedContentEntries(
              onSelected: chatInfo == null
                  ? null
                  : (section) async {
                      final messageId = await Navigator.push<String>(
                        context,
                        MaterialPageRoute<String>(
                          builder: (_) => SharedContentBrowser(
                            service: chatInfo,
                            conversationId: group.id,
                            section: section,
                          ),
                        ),
                      );
                      if (context.mounted && messageId != null) {
                        Navigator.pop(
                          context,
                          ChatInfoResult.focusMessage(messageId),
                        );
                      }
                    },
            ),
            const Divider(),
            if (isAdmin)
              ListTile(
                leading: const Icon(Icons.qr_code),
                title: Text(context.l10n.group_link),
                onTap: () => showGroupInvite(context, group.id),
              ),
            SwitchListTile(
              secondary: const Icon(Icons.campaign_outlined),
              title: Text(context.l10n.group_admin_only),
              subtitle: Text(context.l10n.group_announcement_desc),
              value: group.isReadOnly,
              onChanged: isAdmin
                  ? (value) =>
                        _run(context, () => groups.setReadOnly(group.id, value))
                  : null,
            ),
            SwitchListTile(
              secondary: const Icon(Icons.share_outlined),
              title: Text(context.l10n.chat_export),
              subtitle: Text(
                isAdmin
                    ? context.l10n.member_export_permission
                    : context.l10n.admin_change_only,
              ),
              value: group.isExportEnabled,
              onChanged: isAdmin && audit != null
                  ? (value) => _toggleExport(context, value)
                  : null,
            ),
            SwitchListTile(
              secondary: const Icon(Icons.notifications_off_outlined),
              title: Text(context.l10n.mute),
              value: group.isMuted,
              onChanged: (value) => groups.setMuted(group.id, value),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.lock_outline),
              title: Text(context.l10n.chat_lock),
              subtitle: Text(context.l10n.chat_lock_desc),
              value: group.isLocked,
              onChanged: (value) => _setLocked(context, value),
            ),
            if (group.isLocked)
              ChangeChatPasswordTile(group.id, group.peerName),
            if (isAdmin)
              ListTile(
                leading: const Icon(Icons.history),
                title: Text(context.l10n.export_history),
                onTap: () => Navigator.pushNamed(
                  context,
                  '/export-history',
                  arguments: routeArgument.copyWith(
                    isExportEnabled: group.isExportEnabled,
                  ),
                ),
              ),
            const Divider(),
            ListTile(
              title: Text('${context.l10n.members_count(members.length)}/256'),
              trailing: isAdmin
                  ? IconButton(
                      tooltip: context.l10n.add_member,
                      onPressed:
                          members.length >=
                              GroupManagementService.maximumMembers
                          ? null
                          : () => _addMembers(context, members),
                      icon: const Icon(Icons.person_add_outlined),
                    )
                  : null,
            ),
            for (final memberId in members)
              ListTile(
                key: ValueKey('group-member-$memberId'),
                leading: GeneratedAvatar(
                  name: _name(context, memberId),
                  size: 40,
                ),
                title: Text(_name(context, memberId)),
                subtitle:
                    _phone(memberId).isEmpty ||
                        _phone(memberId) == _name(context, memberId)
                    ? null
                    : Text(_phone(memberId)),
                trailing: admins.contains(memberId)
                    ? Chip(label: Text(context.l10n.admin))
                    : isAdmin && memberId != groups.localUserId
                    ? PopupMenuButton<String>(
                        onSelected: (action) =>
                            _memberAction(context, action, memberId),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'promote',
                            child: Text(context.l10n.make_admin),
                          ),
                          PopupMenuItem(
                            value: 'remove',
                            child: Text(context.l10n.remove_from_group),
                          ),
                        ],
                      )
                    : null,
              ),
            const Divider(),
            ListTile(
              key: const ValueKey('group-report'),
              leading: const Icon(Icons.flag_outlined),
              title: Text(context.l10n.safety_report_group),
              onTap: () => reportGroupFlow(
                context,
                admins: _csv(group.groupAdmins),
                members: _csv(group.groupMembers),
              ),
            ),
            if (groups.isLocalMember(group))
              ListTile(
                leading: Icon(
                  Icons.exit_to_app,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  context.l10n.group_leave,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () => _leave(context),
              ),
            if (!groups.isLocalMember(group))
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(context.l10n.group_not_member),
              ),
          ],
        ),
      ),
    );
  }

  void _toggleExport(BuildContext context, bool value) {
    final service = audit;
    if (service == null) return;
    _run(context, () => service.toggleGroupExport(group.id, value));
  }

  Future<void> _setLocked(BuildContext context, bool locked) async {
    final runtime = AppContainerScope.of(context).chatAccessRuntime;
    final credentials = runtime.credentials;
    try {
      if (credentials == null) {
        await groups.setLocked(group.id, locked);
        return;
      }
      if (locked) {
        final password = await showCreateChatPasswordDialog(context);
        if (password == null || !context.mounted) return;
        await credentials.setPassword(group.id, password);
        try {
          await groups.setLocked(group.id, true);
        } catch (_) {
          await credentials.clear(group.id);
          rethrow;
        }
        if (context.mounted) Navigator.pop(context, true);
        return;
      }

      final hasPassword = await credentials.hasCredential(group.id);
      if (!context.mounted) return;
      final authorized = hasPassword
          ? await showVerifyChatPasswordDialog(
              context,
              chatName: group.peerName,
              verify: (password) =>
                  credentials.verifyPassword(group.id, password),
            )
          : await runtime.service.authorize(routeArgument);
      if (!authorized) return;
      await groups.setLocked(group.id, false);
      await credentials.clear(group.id);
    } catch (_) {
      if (context.mounted) {
        _notice(context, context.l10n.chat_lock_update_failed);
      }
    }
  }

  String _name(BuildContext context, String memberId) {
    if (memberId == groups.localUserId) return context.l10n.you;
    final identity = identities[memberId];
    final name = identity?.displayName.trim() ?? '';
    if (name.isNotEmpty && name != memberId) return name;
    final phone = _phone(memberId);
    return phone.isNotEmpty ? phone : context.l10n.group_unknown_member;
  }

  String _phone(String memberId) =>
      identities[memberId]?.phoneNumber.trim() ?? '';

  Future<void> _editName(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      // Controller dialog'un yasam dongusune ait; cikis animasyonu
      // surerken dispose edilmemeli (bkz TextControllerScope).
      builder: (context) => TextControllerScope(
        initialText: group.peerName,
        builder: (context, controller) => AlertDialog(
          title: Text(context.l10n.edit_group_name),
          content: TextField(controller: controller, autofocus: true),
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
    if (name != null && context.mounted) {
      await _run(context, () => groups.updateName(group.id, name));
    }
  }

  Future<void> _editDescription(BuildContext context) async {
    final description = await showDialog<String>(
      context: context,
      builder: (context) => TextControllerScope(
        initialText: group.groupDescription ?? '',
        builder: (context, controller) => AlertDialog(
          title: Text(context.l10n.group_description),
          content: TextField(
            key: const ValueKey('group-description-field'),
            controller: controller,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            maxLength: maxGroupDescriptionLength,
            textCapitalization: TextCapitalization.sentences,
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
    if (description != null && context.mounted) {
      await _run(
        context,
        () => groups.updateDescription(group.id, description),
      );
    }
  }

  Future<void> _editPhoto(BuildContext context) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('group-photo-choose'),
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(context.l10n.group_photo_choose),
              onTap: () => Navigator.pop(context, 'choose'),
            ),
            if (group.groupPhoto != null)
              ListTile(
                key: const ValueKey('group-photo-remove'),
                leading: const Icon(Icons.delete_outline),
                title: Text(context.l10n.group_photo_remove),
                onTap: () => Navigator.pop(context, 'remove'),
              ),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    if (action == 'remove') {
      await _run(context, () => groups.updatePhoto(group.id, null));
      return;
    }
    await _run(context, () async {
      final photo = await GroupInfoScreen.pickPhoto();
      if (photo != null) await groups.updatePhoto(group.id, photo);
    });
  }

  Future<void> _addMembers(BuildContext context, List<String> members) async {
    final eligible = contacts
        .where(
          (contact) => contact.isRegistered && !members.contains(contact.id),
        )
        .toList();
    final selected = <String>{};
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(context.l10n.add_member),
          content: SizedBox(
            width: 420,
            child: eligible.isEmpty
                ? Text(context.l10n.no_contacts_to_add)
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final contact in eligible)
                        CheckboxListTile(
                          value: selected.contains(contact.id),
                          title: Text(contact.displayName),
                          subtitle: Text(contact.phoneNumber),
                          onChanged: (value) => setState(() {
                            value == true
                                ? selected.add(contact.id)
                                : selected.remove(contact.id);
                          }),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, selected),
              child: Text('${context.l10n.add} (${selected.length})'),
            ),
          ],
        ),
      ),
    );
    if (result != null && context.mounted) {
      await _run(context, () => groups.addMembers(group.id, result));
    }
  }

  Future<void> _memberAction(
    BuildContext context,
    String action,
    String memberId,
  ) async {
    if (action == 'promote') {
      await _run(context, () => groups.promoteToAdmin(group.id, memberId));
      return;
    }
    final confirmed = await _confirm(
      context,
      context.l10n.remove_member_named(_name(context, memberId)),
    );
    if (confirmed && context.mounted) {
      await _run(context, () => groups.removeMember(group.id, memberId));
    }
  }

  Future<void> _leave(BuildContext context) async {
    if (!await _confirm(context, context.l10n.leave_group_confirm)) return;
    if (!context.mounted) return;
    try {
      await groups.leaveGroup(group.id);
      if (context.mounted)
        Navigator.popUntil(context, ModalRoute.withName('/'));
    } catch (error) {
      if (context.mounted) _notice(context, context.l10n.group_leave_failed);
    }
  }

  static Future<void> _run(
    BuildContext context,
    Future<void> Function() operation,
  ) async {
    try {
      await operation();
    } catch (error) {
      if (context.mounted) _notice(context, '$error');
    }
  }

  static Future<bool> _confirm(BuildContext context, String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.confirmation),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.confirm),
            ),
          ],
        ),
      ) ??
      false;

  static void _notice(BuildContext context, String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  static List<String> _split(String? value) =>
      value?.split(',').where((id) => id.isNotEmpty).toList() ?? const [];
}

List<String> _csv(String? value) => [
  for (final id in (value ?? '').split(','))
    if (id.trim().isNotEmpty) id.trim(),
];

/// Grup fotografi; yonetici dokunup degistirebilir.
class _GroupPhoto extends StatelessWidget {
  const _GroupPhoto({required this.group, required this.onEdit});

  final ConversationEntity group;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final avatar = GeneratedAvatar(
      name: group.peerName,
      size: 96,
      isGroup: true,
      photo: group.groupPhoto,
    );
    final edit = onEdit;
    if (edit == null) return avatar;
    return Semantics(
      button: true,
      label: context.l10n.group_photo_change,
      child: InkWell(
        key: const ValueKey('group-photo-edit'),
        customBorder: const CircleBorder(),
        onTap: edit,
        child: Stack(
          children: [
            avatar,
            PositionedDirectional(
              end: 0,
              bottom: 0,
              child: CircleAvatar(
                radius: 15,
                backgroundColor: Theme.of(context).colorScheme.primary,
                child: Icon(
                  Icons.photo_camera_outlined,
                  size: 16,
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
