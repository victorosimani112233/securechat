import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/generated/app_localizations.dart';

/// Observe startup without making it depend on a rendered frame: PushKit can
/// launch the app in the background. Never open startup resources twice.
class AppStartup extends StatefulWidget {
  AppStartup({
    super.key,
    required Future<Widget> Function() initialize,
    required Future<void> Function(Object, StackTrace) onFailure,
    required this.shareDiagnostics,
  }) : _startup = _start(initialize, onFailure);

  final Future<_StartupResult> _startup;
  final Future<bool> Function() shareDiagnostics;

  static Future<_StartupResult> _start(
    Future<Widget> Function() initialize,
    Future<void> Function(Object, StackTrace) onFailure,
  ) async {
    try {
      return _StartupResult(app: await initialize());
    } catch (error, stack) {
      // Attach the error handler immediately, even when no UI frame is drawn.
      return _StartupResult(report: _record(onFailure, error, stack));
    }
  }

  static Future<bool> _record(
    Future<void> Function(Object, StackTrace) onFailure,
    Object error,
    StackTrace stack,
  ) async {
    try {
      await onFailure(error, stack);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  State<AppStartup> createState() => _AppStartupState();
}

class _AppStartupState extends State<AppStartup> {
  Widget? _app;
  bool _failed = false;
  bool _slow = false;
  bool _reportReady = false;
  bool _sharing = false;
  bool _shareFailed = false;
  Timer? _slowTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    _slowTimer = Timer(const Duration(seconds: 30), () {
      if (mounted) setState(() => _slow = true);
    });
    try {
      final result = await widget._startup;
      if (mounted) {
        setState(() {
          _app = result.app;
          _failed = result.app == null;
        });
      }
      final ready = await result.report;
      if (mounted) setState(() => _reportReady = ready ?? false);
    } finally {
      _slowTimer?.cancel();
    }
  }

  Future<void> _share() async {
    setState(() => _sharing = true);
    var shared = false;
    try {
      shared = await widget.shareDiagnostics();
    } catch (_) {
      // Keep diagnostics failures inside this screen.
    }
    if (mounted) {
      setState(() {
        _sharing = false;
        _shareFailed = !shared;
      });
    }
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_app case final app?) return app;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) {
          final strings = AppLocalizations.of(context);
          return Scaffold(
            body: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('ELÇİM', style: TextStyle(fontSize: 28)),
                      const SizedBox(height: 24),
                      if (!_failed) const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Text(
                        _failed
                            ? strings.startup_failed
                            : _slow
                            ? strings.startup_slow
                            : strings.loading,
                        textAlign: TextAlign.center,
                      ),
                      if (_failed) ...[
                        const SizedBox(height: 12),
                        Text(
                          strings.startup_reopen,
                          textAlign: TextAlign.center,
                        ),
                        if (_reportReady)
                          TextButton(
                            onPressed: _sharing ? null : _share,
                            child: Text(strings.startup_share_report),
                          ),
                        if (_shareFailed) Text(strings.startup_share_failed),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _StartupResult {
  const _StartupResult({this.app, this.report});
  final Widget? app;
  final Future<bool>? report;
}
