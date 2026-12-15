import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../onboarding/onboarding_service.dart';

/// Stays inside the home route so calls and deep links can open above it.
class ReleaseNotesGate extends StatefulWidget {
  const ReleaseNotesGate({
    super.key,
    required this.onboarding,
    this.version,
    required this.canPresent,
    required this.child,
  });

  final OnboardingService? onboarding;
  final String? version;
  final bool Function() canPresent;
  final Widget child;

  @override
  State<ReleaseNotesGate> createState() => _ReleaseNotesGateState();
}

class _ReleaseNotesGateState extends State<ReleaseNotesGate> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          !widget.canPresent() ||
          widget.onboarding?.hasSeenReleaseNotes != false)
        return;
      setState(() => _visible = true);
    });
  }

  Future<void> _close() async {
    if (!_visible) return;
    setState(() => _visible = false);
    try {
      await widget.onboarding?.markReleaseNotesSeen();
    } catch (_) {
      // A failed acknowledgement may show the tour again on the next launch.
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_visible,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _close();
    },
    child: Stack(
      fit: StackFit.expand,
      children: [
        Offstage(offstage: _visible, child: widget.child),
        if (_visible)
          ReleaseNotesScreen(onClose: _close, version: widget.version),
      ],
    ),
  );
}

class ReleaseNotesScreen extends StatelessWidget {
  const ReleaseNotesScreen({super.key, required this.onClose, this.version});
  final VoidCallback onClose;
  final String? version;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final items = [
      (Icons.videocam_outlined, t.news_calls, t.news_calls_body),
      (Icons.tune_rounded, t.news_photos, t.news_photos_body),
      (Icons.event_outlined, t.news_groups, t.news_groups_body),
      (Icons.lock_outline_rounded, t.news_privacy, t.news_privacy_body),
      (Icons.bookmark_border_rounded, t.news_notes, t.news_notes_body),
    ];
    return Material(
      color: theme.brightness == Brightness.dark
          ? const Color(0xff101c2c)
          : Colors.white,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    children: [
                      _ReleaseHeader(version: version, onClose: onClose),
                      const SizedBox(height: 6),
                      for (final (i, (icon, title, body)) in items.indexed) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            indent: 54,
                            color: theme.colorScheme.outlineVariant.withValues(
                              alpha: .5,
                            ),
                          ),
                        _Highlight(icon, title, body),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: FilledButton(
                    onPressed: onClose,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(t.news_done),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReleaseHeader extends StatelessWidget {
  const _ReleaseHeader({required this.version, required this.onClose});
  final String? version;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final showVersion =
        version != null && version!.isNotEmpty && version != 'unknown';
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
            colors: [Color(0xff0c1b3c), Color(0xff14366c), Color(0xff155693)],
          ),
        ),
        child: Stack(
          children: [
            for (final size in [180.0, 226.0, 272.0])
              PositionedDirectional(
                top: -size / 2 + 32,
                end: -size / 2 + 20,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0x304cdbff)),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Image.asset(
                        'assets/images/splash_logo.png',
                        width: 48,
                        height: 48,
                        excludeFromSemantics: true,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          showVersion ? 'ELÇİM  $version' : 'ELÇİM',
                          style: const TextStyle(
                            color: Color(0xffd5ecff),
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            letterSpacing: .6,
                          ),
                        ),
                      ),
                      const SizedBox(width: 38),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Semantics(
                    header: true,
                    child: Text(
                      context.l10n.news_title,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.5,
                          ),
                    ),
                  ),
                ],
              ),
            ),
            PositionedDirectional(
              top: 6,
              end: 6,
              child: IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                onPressed: onClose,
                icon: const Icon(
                  Icons.close_rounded,
                  size: 21,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Highlight extends StatelessWidget {
  const _Highlight(this.icon, this.title, this.body);
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: primary.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: primary, size: 23),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    height: 1.4,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
