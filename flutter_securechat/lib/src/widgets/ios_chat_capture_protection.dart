import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../platform/native_bridge.dart';

class IosChatCaptureProtection extends StatelessWidget {
  const IosChatCaptureProtection({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      defaultTargetPlatform == TargetPlatform.iOS
      ? _ProtectedChat(child: child)
      : child;
}

class _ProtectedChat extends StatefulWidget {
  const _ProtectedChat({required this.child});

  final Widget child;

  @override
  State<_ProtectedChat> createState() => _ProtectedChatState();
}

class _ProtectedChatState extends State<_ProtectedChat>
    with WidgetsBindingObserver {
  static const _bridge = NativeBridge();
  bool? _ready;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_acquire());
  }

  Future<void> _acquire() async {
    final installed = await _bridge.acquireChatCaptureCover();
    if (!mounted) {
      if (installed) await _bridge.releaseChatCaptureCover();
      return;
    }
    setState(() => _ready = installed);
  }

  void _retry() {
    if (_ready != false) return;
    setState(() => _ready = null);
    unawaited(_acquire());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _retry();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ready == true) unawaited(_bridge.releaseChatCaptureCover());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_ready == true) return widget.child;
    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: _ready == null
            ? const CircularProgressIndicator()
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.l10n.chat_capture_unavailable,
                    textAlign: TextAlign.center,
                  ),
                  TextButton(
                    onPressed: _retry,
                    child: Text(context.l10n.action_retry),
                  ),
                ],
              ),
      ),
    );
  }
}
