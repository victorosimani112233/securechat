import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../onboarding/onboarding_service.dart';
import '../../settings/settings_service.dart';

class PhoneSharingTip extends StatefulWidget {
  const PhoneSharingTip({
    super.key,
    required this.settings,
    required this.onboarding,
  });

  final SettingsService settings;
  final OnboardingService onboarding;

  @override
  State<PhoneSharingTip> createState() => _PhoneSharingTipState();
}

class _PhoneSharingTipState extends State<PhoneSharingTip>
    with WidgetsBindingObserver {
  late bool _hidden = widget.onboarding.hasSeenPhoneSharingTip;
  late final _settingsChanges = widget.settings.states;
  bool _recorded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_hidden && !_recorded) setState(() {});
  }

  void _recordAfterDisplay() {
    if (_recorded) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted ||
          _recorded ||
          ModalRoute.isCurrentOf(context) != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          !widget.settings.current.sharePhoneNumber)
        return;
      _recorded = true;
      try {
        await widget.onboarding.markPhoneSharingTipSeen();
      } catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      }
    });
  }

  Future<void> _disable() async {
    try {
      await widget.settings.setSharePhoneNumber(false);
      if (mounted) setState(() => _hidden = true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.recipient_action_failed)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();
    return StreamBuilder<AppSettingsState>(
      stream: _settingsChanges,
      initialData: widget.settings.current,
      builder: (context, snapshot) {
        if (snapshot.data?.sharePhoneNumber != true)
          return const SizedBox.shrink();
        _recordAfterDisplay();
        final availableHeight =
            MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom;
        return Material(
          key: const ValueKey('phone-sharing-tip'),
          color: Theme.of(context).colorScheme.secondaryContainer,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: availableHeight.clamp(0.0, double.infinity) * .28,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(context.l10n.guide_phone_sharing),
                        TextButton(
                          onPressed: _disable,
                          child: Text(context.l10n.guide_stop_sharing),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.action_close,
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _hidden = true),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
