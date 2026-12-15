import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../media/local_file_actions.dart';
import '../../media/media_attachment.dart';
import '../../services/app_container.dart';
import '../../widgets/local_image_view.dart';
import '../../widgets/view_once_screen_protection.dart';
import 'media_preview_screen.dart';

/// Shared by the viewer and inline chat previews. Production resolves only
/// managed media; standalone viewers still accept ordinary local file URIs.
Future<String?> resolveChatMediaPath(BuildContext context, String path) async {
  final storage = context
      .getInheritedWidgetOfExactType<AppContainerScope>()
      ?.container
      .storageRuntime
      ?.service;
  if (storage != null) return storage.resolveMediaPath(path);
  try {
    final uri = Uri.tryParse(path);
    if (uri?.hasScheme == true) {
      if (uri!.scheme != 'file' ||
          uri.host.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment)
        return null;
      path = File.fromUri(uri).path;
    }
    return File(path).isAbsolute ? path : null;
  } on ArgumentError {
    return null;
  }
}

/// [resolveChatMediaPath] sonucunu bir kez bekleyip [builder]'a verir.
///
/// Medya diskte sifreli durdugundan (Bulgu 11) kucuk resim/onizleme
/// bilesenleri saklanan yolu degil, cozulmus gecici kopyanin yolunu almali.
class ResolvedMediaPath extends StatefulWidget {
  const ResolvedMediaPath({
    super.key,
    required this.path,
    required this.builder,
    required this.fallback,
  });

  final String path;
  final Widget Function(BuildContext context, String usablePath) builder;
  final Widget fallback;

  @override
  State<ResolvedMediaPath> createState() => _ResolvedMediaPathState();
}

class _ResolvedMediaPathState extends State<ResolvedMediaPath> {
  Future<String?>? _resolved;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolved ??= resolveChatMediaPath(context, widget.path);
  }

  @override
  void didUpdateWidget(covariant ResolvedMediaPath oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _resolved = resolveChatMediaPath(context, widget.path);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: _resolved,
    builder: (context, snapshot) {
      final usable = snapshot.data;
      return usable == null ? widget.fallback : widget.builder(context, usable);
    },
  );
}

class MediaViewerScreen extends StatefulWidget {
  const MediaViewerScreen({
    super.key,
    required this.message,
    required this.fileActions,
    this.onViewOnceClosed,
  });

  final LocalMessage message;
  final LocalFileActions fileActions;
  final VoidCallback? onViewOnceClosed;

  @override
  State<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends State<MediaViewerScreen>
    with WidgetsBindingObserver {
  LocalMessage get message => widget.message;
  LocalFileActions get fileActions => widget.fileActions;
  bool _consumed = false;
  bool _externalOpen = false;
  String? _resolvedPath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _consume() {
    if (!message.isViewOnce || _consumed) return;
    _consumed = true;
    final path = _resolvedPath;
    if (path != null && path.isNotEmpty)
      unawaited(FileImage(File(path)).evict());
    widget.onViewOnceClosed?.call();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!message.isViewOnce || _consumed) return;
    // An external viewer must finish before its backing file is deleted.
    if (_externalOpen && state != AppLifecycleState.resumed) return;
    if (!_externalOpen && state == AppLifecycleState.resumed) return;
    setState(_consume);
    if (ModalRoute.of(context)?.isCurrent == true &&
        Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _consume();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ViewOnceScreenProtection(
    enabled: message.isViewOnce,
    child: _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    if (_consumed) return const Scaffold(backgroundColor: Colors.black);
    final path = message.filePath;
    if (path == null ||
        message.isMediaPreviewDeferred ||
        (message.expiresAt != null &&
            !message.expiresAt!.isAfter(DateTime.now()))) {
      return _buildViewer(context, null);
    }
    return FutureBuilder<String?>(
      key: ValueKey(path),
      future: resolveChatMediaPath(context, path),
      builder: (context, snapshot) {
        _resolvedPath = snapshot.data;
        return _buildViewer(context, snapshot.data);
      },
    );
  }

  Widget _buildViewer(BuildContext context, String? path) {
    final mime = message.fileMimeType ?? 'application/octet-stream';
    final isImage = mime.startsWith('image/');
    final exists = path != null && fileActions.exists(path);
    final caption = message.caption?.trim() ?? '';
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text(
          message.isViewOnce
              ? context.l10n.view_once_protected
              : (message.fileName ?? context.l10n.media),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (!message.isViewOnce && exists)
            IconButton(
              tooltip: context.l10n.share,
              onPressed: () => _share(context, path, mime),
              icon: const Icon(Icons.share_outlined),
            ),
        ],
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: message.isViewOnce ? () => Navigator.pop(context) : null,
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            children: [
              Expanded(
                child: Center(
                  child: !exists
                      ? const _UnavailableMedia()
                      : message.isViewOnce && isViewOnceVideoMime(mime)
                      ? _SinglePlayVideo(path)
                      : message.isViewOnce && !isImage
                      // Tek gosterimlik icerik dis uygulamaya ASLA verilmez:
                      // orada kalici kopyalanabilir (QA 2026-10-12 Bulgu 12).
                      ? (isViewOnceViewableMime(mime)
                            ? _ViewOnceTextViewer(path: path)
                            : const _ViewOnceUnsupported())
                      : isImage
                      ? InteractiveViewer(
                          minScale: 0.5,
                          maxScale: 5,
                          child: LocalImageView(
                            path: path,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) =>
                                const _UnavailableMedia(),
                          ),
                        )
                      : _DocumentViewer(
                          message: message,
                          onOpen: () => _open(context, path, mime),
                        ),
                ),
              ),
              if (exists && caption.isNotEmpty)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * .35,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    child: Text(
                      caption,
                      key: const ValueKey('media-viewer-caption'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: message.isViewOnce
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  context.l10n.tap_to_close_view_once,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54),
                ),
              ),
            )
          : null,
    );
  }

  Future<void> _open(BuildContext context, String path, String mime) async {
    // Savunma: tek gosterimlik dosya icin FileProvider URI'si uretilmez.
    if (message.isViewOnce) return;
    try {
      _externalOpen = true;
      await fileActions.open(path: path, mimeType: mime);
    } catch (error) {
      _externalOpen = false;
      if (context.mounted) {
        _showError(context, context.l10n.file_open_failed('$error'));
      }
    }
  }

  Future<void> _share(BuildContext context, String path, String mime) async {
    if (message.isViewOnce) return;
    try {
      await fileActions.share(
        path: path,
        mimeType: mime,
        fileName: message.fileName ?? context.l10n.file,
      );
    } catch (error) {
      if (context.mounted) {
        _showError(context, context.l10n.file_share_failed('$error'));
      }
    }
  }

  void _showError(BuildContext context, String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
}

class _DocumentViewer extends StatelessWidget {
  const _DocumentViewer({required this.message, required this.onOpen});

  final LocalMessage message;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.insert_drive_file,
            size: 88,
            color: Colors.lightBlue,
          ),
          const SizedBox(height: 16),
          Text(
            message.fileName ?? context.l10n.file,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 18),
          ),
          const SizedBox(height: 8),
          Text(
            formatMediaFileSize(message.fileSize ?? 0),
            style: const TextStyle(color: Colors.white54),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: onOpen,
            icon: const Icon(Icons.open_in_new),
            label: Text(context.l10n.open_with_app),
          ),
        ],
      ),
    );
  }
}

/// Tek gosterimlik duz metin dosyasini uygulama icinde gosterir.
class _ViewOnceTextViewer extends StatefulWidget {
  const _ViewOnceTextViewer({required this.path});

  final String path;

  /// Bellege alinacak en fazla bayt; uzun dosyanin yalniz basi gosterilir.
  static const maxBytes = 256 * 1024;

  @override
  State<_ViewOnceTextViewer> createState() => _ViewOnceTextViewerState();
}

class _ViewOnceTextViewerState extends State<_ViewOnceTextViewer> {
  late final Future<String> _text = _read();

  Future<String> _read() async {
    final bytes = <int>[];
    await for (final chunk in File(
      widget.path,
    ).openRead(0, _ViewOnceTextViewer.maxBytes + 1)) {
      bytes.addAll(chunk);
    }
    final truncated = bytes.length > _ViewOnceTextViewer.maxBytes;
    final text = utf8.decode(
      truncated ? bytes.sublist(0, _ViewOnceTextViewer.maxBytes) : bytes,
      allowMalformed: true,
    );
    return truncated ? '$text…' : text;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _text,
    builder: (context, snapshot) {
      if (snapshot.hasError) return const _UnavailableMedia();
      final text = snapshot.data;
      if (text == null) return const CircularProgressIndicator();
      return SingleChildScrollView(
        key: const ValueKey('view-once-text'),
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
      );
    },
  );
}

class _ViewOnceUnsupported extends StatelessWidget {
  const _ViewOnceUnsupported();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.block, size: 72, color: Colors.white54),
        const SizedBox(height: 12),
        Text(
          context.l10n.view_once_unsupported_type,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70),
        ),
      ],
    ),
  );
}

class _UnavailableMedia extends StatelessWidget {
  const _UnavailableMedia();

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.broken_image_outlined, size: 72, color: Colors.white54),
      const SizedBox(height: 12),
      Text(
        context.l10n.media_not_found,
        style: const TextStyle(color: Colors.white70),
      ),
    ],
  );
}

class _SinglePlayVideo extends StatefulWidget {
  const _SinglePlayVideo(this.path);
  final String path;
  @override
  State<_SinglePlayVideo> createState() => _SinglePlayVideoState();
}

class _SinglePlayVideoState extends State<_SinglePlayVideo> {
  late final player = VideoPlayerController.file(
    File(widget.path),
    videoPlayerOptions: VideoPlayerOptions(
      mixWithOthers: true,
      allowBackgroundPlayback: false,
    ),
  );
  bool failed = false;
  bool closing = false;
  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      await player.initialize();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      player.addListener(_checkPlayback);
      setState(() {});
      await player.play();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void _checkPlayback() {
    if (!mounted || closing) return;
    if (player.value.hasError && !failed) setState(() => failed = true);
    if (player.value.isCompleted && ModalRoute.of(context)?.isCurrent == true) {
      closing = true;
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    player.removeListener(_checkPlayback);
    unawaited(player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (failed) return const _UnavailableMedia();
    if (!player.value.isInitialized) return const CircularProgressIndicator();
    return AspectRatio(
      aspectRatio: player.value.aspectRatio,
      child: VideoPlayer(player),
    );
  }
}
