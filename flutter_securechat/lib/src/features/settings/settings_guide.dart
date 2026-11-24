part of 'settings_screen.dart';

class _SettingsGuideScreen extends StatefulWidget {
  const _SettingsGuideScreen();

  @override
  State<_SettingsGuideScreen> createState() => _SettingsGuideScreenState();
}

class _SettingsGuideScreenState extends State<_SettingsGuideScreen> {
  int _step = 0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final service = AppContainerScope.of(context).settingsRuntime?.service;
    final steps = [
      (
        icon: Icons.lock_outline,
        title: l10n.settings_privacy,
        description: l10n.guide_privacy,
        open: service == null
            ? null
            : () => SettingsScreen._showPrivacySheet(
                context,
                service,
                service.current,
              ),
      ),
      (
        icon: Icons.notifications_outlined,
        title: l10n.settings_notification_sound,
        description: l10n.guide_sounds,
        open: service == null
            ? null
            : () => SettingsScreen._showNotificationSheet(
                context,
                service,
                service.current,
              ),
      ),
      (
        icon: Icons.phone_in_talk_outlined,
        title: l10n.settings_call_readiness,
        description: l10n.guide_calls,
        open: () => Navigator.of(context).pushNamed('/call-readiness'),
      ),
      (
        icon: Icons.alternate_email,
        title: l10n.recovery_email_title,
        description: l10n.guide_recovery,
        open: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const RecoveryEnrollmentScreen(),
          ),
        ),
      ),
      (
        icon: Icons.backup_outlined,
        title: l10n.settings_backup,
        description: l10n.guide_backup,
        open: () => Navigator.of(context).pushNamed('/backup'),
      ),
    ];
    final step = steps[_step];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: const CloseButton(),
        title: Text(l10n.settings_guide),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            LinearProgressIndicator(value: (_step + 1) / steps.length),
            const SizedBox(height: 24),
            Icon(step.icon, size: 40, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Semantics(
              header: true,
              liveRegion: true,
              child: Text(
                step.title,
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 12),
            Text(step.description, style: theme.textTheme.bodyLarge),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: step.open,
              child: Text(l10n.guide_open_setting),
            ),
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                if (_step > 0)
                  TextButton(
                    onPressed: () => setState(() => _step--),
                    child: Text(l10n.nav_back),
                  ),
                FilledButton(
                  onPressed: _step == steps.length - 1
                      ? () => Navigator.of(context).pop()
                      : () => setState(() => _step++),
                  child: Text(
                    _step == steps.length - 1
                        ? l10n.action_close
                        : l10n.continue_action,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
