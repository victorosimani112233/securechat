import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';

/// Video actions live inside the call controls so ending a call always remains
/// one tap away, even while choosing an effect.
class VideoToolStrip extends StatelessWidget {
  const VideoToolStrip({
    super.key,
    required this.blurred,
    required this.onBlur,
    required this.onShare,
    required this.onPictureInPicture,
  });

  final bool blurred;
  final VoidCallback? onBlur;
  final VoidCallback? onShare;
  final VoidCallback? onPictureInPicture;

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Tool(
            label: strings.call_blur_short,
            description: strings.call_blur,
            icon: Icons.blur_on_rounded,
            selected: blurred,
            onPressed: onBlur,
          ),
          _Tool(
            label: strings.screen_share,
            icon: Icons.screen_share_outlined,
            onPressed: onShare,
          ),
          _Tool(
            label: strings.pip_mode,
            icon: Icons.picture_in_picture_alt_rounded,
            onPressed: onPictureInPicture,
          ),
        ],
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.description,
    this.selected,
  });

  final String label;
  final String? description;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final active = selected == true;
    final enabled = onPressed != null;
    final color = !enabled
        ? Colors.white38
        : active
        ? const Color(0xFF75EAC5)
        : Colors.white;
    final name = description ?? label;
    return Expanded(
      child: Semantics(
        label: name,
        button: true,
        toggled: selected,
        enabled: enabled,
        onTap: onPressed,
        excludeSemantics: true,
        child: Tooltip(
          message: name,
          child: Material(
            color: active ? const Color(0xFF19473F) : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 3),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Icon(icon, size: 25, color: color),
                        if (active)
                          PositionedDirectional(
                            end: -7,
                            top: -3,
                            child: Icon(
                              Icons.check_circle,
                              size: 13,
                              color: color,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: Center(
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.18,
                            fontWeight: FontWeight.w600,
                            color: color,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
