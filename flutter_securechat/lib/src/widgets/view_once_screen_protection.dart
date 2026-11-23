import 'dart:async';

import 'package:flutter/widgets.dart';

import '../platform/native_bridge.dart';
import 'ios_chat_capture_protection.dart';

/// iOS'ta normal medya dahil görüntüleyicinin yakalama maskesini kurar.
/// Android'de [enabled] tek gösterimlik içerik açıkken debug derlemesinde de
/// FLAG_SECURE uygulanmasını sağlar.
///
/// Onceden goruntuleyici "ekran korumali" yaziyordu ama korumayi kendisi
/// zorlamiyordu; debug derlemede `screencap` icerigi yakaladi (QA 2026-10-12
/// Bulgu 16). Release derlemede FLAG_SECURE zaten varsayilan acik.
class ViewOnceScreenProtection extends StatefulWidget {
  const ViewOnceScreenProtection({
    super.key,
    required this.child,
    this.enabled = true,
    this.bridge = const NativeBridge(),
  });

  final Widget child;
  final bool enabled;
  final NativeBridge bridge;

  @override
  State<ViewOnceScreenProtection> createState() =>
      _ViewOnceScreenProtectionState();
}

class _ViewOnceScreenProtectionState extends State<ViewOnceScreenProtection> {
  bool _forced = false;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      _forced = true;
      unawaited(widget.bridge.enableScreenProtectionForced());
    }
  }

  @override
  void dispose() {
    if (_forced) unawaited(widget.bridge.releaseForcedScreenProtection());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      IosChatCaptureProtection(child: widget.child);
}
