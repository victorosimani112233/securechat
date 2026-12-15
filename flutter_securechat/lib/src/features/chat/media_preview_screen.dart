import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import 'photo_editor.dart';
import '../../media/media_attachment.dart';
import '../../widgets/local_image_view.dart';

class MediaSendRequest {
  const MediaSendRequest({
    required this.attachments,
    required this.caption,
    required this.isViewOnce,
    this.edits = const {},
    this.quality = PhotoQuality.standard,
  });

  final List<MediaAttachment> attachments;
  final String caption;
  final bool isViewOnce;
  final Map<int, PhotoEdits> edits;
  final PhotoQuality quality;
}

class MediaPreviewScreen extends StatefulWidget {
  const MediaPreviewScreen({
    super.key,
    required this.attachments,
    this.initialViewOnce = false,
    this.recipient,
  });

  final List<MediaAttachment> attachments;

  /// Giris cubugunda tek gosterim acikken secilen ek ayni kararla acilir.
  final bool initialViewOnce;
  final String? recipient;

  @override
  State<MediaPreviewScreen> createState() => _MediaPreviewScreenState();
}

class _MediaPreviewScreenState extends State<MediaPreviewScreen> {
  final _caption = TextEditingController();
  final _page = PageController();
  var _currentPage = 0;
  final _edits = <int, PhotoEdits>{};
  var _quality = PhotoQuality.standard;
  var _submitted = false;
  late var _viewOnce = widget.initialViewOnce && _viewOnceAllowed;

  /// Tek gosterim yalniz uygulama icinde gosterilebilen turlerde mumkun
  /// (bkz isViewOnceViewableMime).
  bool get _viewOnceAllowed =>
      widget.attachments.every((attachment) => attachment.canSendViewOnce);

  @override
  void dispose() {
    _caption.dispose();
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xff0a0f18),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        actions: [
          if (widget.attachments[_currentPage].isImage) ...[
            if (widget.attachments[_currentPage].mimeType != 'image/gif')
              IconButton(
                tooltip: context.l10n.edit_photo,
                icon: Icon(
                  _edits.containsKey(_currentPage)
                      ? Icons.edit_note
                      : Icons.edit_outlined,
                ),
                onPressed: () async {
                  final index = _currentPage;
                  final result = await Navigator.push<PhotoEdits>(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          PhotoEditor(widget.attachments[index], _edits[index]),
                    ),
                  );
                  if (mounted && result != null)
                    setState(() => _edits[index] = result);
                },
              ),
            PopupMenuButton<PhotoQuality>(
              tooltip: context.l10n.photo_quality,
              initialValue: _quality,
              icon: Icon(switch (_quality) {
                PhotoQuality.standard => Icons.sd,
                PhotoQuality.hd => Icons.hd,
                PhotoQuality.original => Icons.high_quality,
              }),
              onSelected: (q) => setState(() => _quality = q),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: PhotoQuality.standard,
                  child: Text(context.l10n.photo_standard),
                ),
                const PopupMenuItem(value: PhotoQuality.hd, child: Text('HD')),
                PopupMenuItem(
                  value: PhotoQuality.original,
                  child: Text(context.l10n.photo_original),
                ),
                PopupMenuItem(
                  enabled: false,
                  child: Text(context.l10n.photo_privacy),
                ),
              ],
            ),
          ],
        ],
        title: widget.recipient != null
            ? Text(widget.recipient!)
            : widget.attachments.length > 1
            ? Text(context.l10n.files_selected(widget.attachments.length))
            : null,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _page,
                itemCount: widget.attachments.length,
                onPageChanged: (value) => setState(() => _currentPage = value),
                itemBuilder: (context, index) => _edits[index] != null
                    ? EditedPhotoPreview(
                        widget.attachments[index].path,
                        _edits[index]!,
                        key: ValueKey(index),
                      )
                    : _PreviewContent(attachment: widget.attachments[index]),
              ),
            ),
            if (widget.attachments.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(
                    widget.attachments.length,
                    (index) => AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: index == _currentPage ? 8 : 6,
                      height: index == _currentPage ? 8 : 6,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: index == _currentPage
                            ? const Color(0xff0ea5e9)
                            : const Color(0xff475569),
                      ),
                    ),
                  ),
                ),
              ),
            Container(
              margin: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
              decoration: BoxDecoration(
                color: const Color(0xff1e293b),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _caption,
                      maxLength: 1000,
                      minLines: 1,
                      maxLines: 4,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: context.l10n.add_caption,
                        counterText: '',
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // Erisilebilirlik agacinda yalniz "1" okunuyordu; acik/kapali
                  // durumu yoktu (QA 2026-10-12 Bulgu 16).
                  Semantics(
                    label: context.l10n.view_once,
                    button: true,
                    toggled: _viewOnce,
                    enabled: _viewOnceAllowed,
                    excludeSemantics: true,
                    child: Tooltip(
                      message: _viewOnceAllowed
                          ? context.l10n.view_once
                          : context.l10n.view_once_only_photo_or_text,
                      child: InkWell(
                        key: const Key('media-view-once'),
                        onTap: _viewOnceAllowed
                            ? () => setState(() => _viewOnce = !_viewOnce)
                            : null,
                        customBorder: const CircleBorder(),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _viewOnce
                                ? const Color(
                                    0xff3e7bfa,
                                  ).withValues(alpha: 0.18)
                                : Colors.white.withValues(alpha: 0.06),
                            border: Border.all(
                              width: 1.5,
                              color: _viewOnce
                                  ? const Color(0xff3e7bfa)
                                  : Colors.white.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Text(
                            '1',
                            style: TextStyle(
                              color: _viewOnce
                                  ? const Color(0xff3e7bfa)
                                  : _viewOnceAllowed
                                  ? Colors.white70
                                  : Colors.white24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    key: const Key('media-send'),
                    tooltip: context.l10n.send,
                    onPressed: _submitted
                        ? null
                        : () {
                            setState(() => _submitted = true);
                            Navigator.pop(
                              context,
                              MediaSendRequest(
                                attachments: widget.attachments,
                                edits: _edits,
                                quality: _quality,
                                caption: _caption.text.trim(),
                                isViewOnce: _viewOnce && _viewOnceAllowed,
                              ),
                            );
                          },
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewContent extends StatelessWidget {
  const _PreviewContent({required this.attachment});

  final MediaAttachment attachment;

  @override
  Widget build(BuildContext context) {
    if (attachment.isImage) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: LocalImageView(
          path: attachment.path,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => _FileDetails(attachment: attachment),
        ),
      );
    }
    if (attachment.isVideo) {
      return Stack(
        alignment: Alignment.center,
        children: [
          _FileDetails(attachment: attachment),
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black.withValues(alpha: 0.6),
            ),
            child: const Icon(Icons.play_arrow, color: Colors.white, size: 36),
          ),
        ],
      );
    }
    return _FileDetails(attachment: attachment);
  }
}

class _FileDetails extends StatelessWidget {
  const _FileDetails({required this.attachment});

  final MediaAttachment attachment;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                color: const Color(0xff1e293b),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Icon(
                Icons.insert_drive_file,
                color: Color(0xff0ea5e9),
                size: 48,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              attachment.fileName,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              formatMediaFileSize(attachment.fileSize),
              style: const TextStyle(color: Color(0xff64748b)),
            ),
            const SizedBox(height: 4),
            Text(
              attachment.mimeType,
              style: const TextStyle(color: Color(0xff475569), fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

String formatMediaFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${bytes ~/ 1024} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
