import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../l10n/l10n.dart';
import '../../media/media_attachment.dart';

enum PhotoQuality { standard, hd, original }

class PhotoEdits {
  PhotoEdits({
    this.crop = const Rect.fromLTWH(0, 0, 1, 1),
    this.strokes = const [],
    this.text = '',
  });
  final Rect crop;
  final List<List<Offset>> strokes;
  final String text;

  void paint(Canvas canvas, Size size) {
    final brush = Paint()
      ..color = Colors.redAccent
      ..strokeWidth = size.shortestSide / 95
      ..strokeCap = StrokeCap.round;
    Offset position(Offset p) => Offset(p.dx * size.width, p.dy * size.height);
    for (final stroke in strokes) {
      for (var i = 1; i < stroke.length; i++) {
        canvas.drawLine(position(stroke[i - 1]), position(stroke[i]), brush);
      }
    }
    if (text.isEmpty) return;
    final rect = crop.scaleTo(size);
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: rect.shortestSide / 13,
          color: Colors.white,
          backgroundColor: Colors.black54,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: rect.width * .92);
    painter.paint(
      canvas,
      rect.center - Offset(painter.width / 2, painter.height / 2),
    );
    painter.dispose();
  }
}

extension on Rect {
  Rect scaleTo(Size size) => Rect.fromLTRB(
    left * size.width,
    top * size.height,
    right * size.width,
    bottom * size.height,
  );
}

Future<ui.Image> _decode(String path, int? limit) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(path);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final dimension = math.max(descriptor.width, descriptor.height);
      final scale = limit == null ? 1.0 : math.min(1.0, limit / dimension);
      final width = math.max(1, (descriptor.width * scale).round());
      final height = math.max(1, (descriptor.height * scale).round());
      if (width * height > 50000000)
        throw const FormatException('Photo too large');
      final codec = await descriptor.instantiateCodec(
        targetWidth: width,
        targetHeight: height,
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<MediaAttachment> preparePhoto(
  MediaAttachment source,
  Directory directory,
  int index,
  PhotoQuality quality,
  PhotoEdits? edits,
) async {
  if (!source.isImage) return source;
  if (source.mimeType == 'image/gif' && edits == null) {
    final path = '${directory.path}/$index.gif';
    await Isolate.run(() {
      final bytes = File(source.path).readAsBytesSync();
      final info = img.GifDecoder().startDecode(bytes);
      if (info == null ||
          info.width * info.height * info.numFrames > 50000000) {
        throw const FormatException('GIF');
      }
      final image = img.decodeGif(bytes);
      if (image == null) throw const FormatException('GIF');
      File(path).writeAsBytesSync(img.encodeGif(image));
    });
    return MediaAttachment.fromPath(
      path,
      fileName: source.fileName,
      mimeType: 'image/gif',
    );
  }
  final maxSide = switch (quality) {
    PhotoQuality.standard => 1600,
    PhotoQuality.hd => 3200,
    PhotoQuality.original => null,
  };
  final photo = await _decode(source.path, maxSide);
  final size = Size(photo.width.toDouble(), photo.height.toDouble());
  ui.Image output = photo;
  try {
    if (edits != null) {
      final rect = edits.crop.scaleTo(size);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..translate(-rect.left, -rect.top);
      canvas.drawImage(photo, Offset.zero, Paint());
      edits.paint(canvas, size);
      final picture = recorder.endRecording();
      try {
        output = await picture.toImage(
          math.max(1, rect.width.round()),
          math.max(1, rect.height.round()),
        );
      } finally {
        picture.dispose();
      }
    }
    // Only pixels enter a new encoder. Source EXIF, GPS, IPTC and XMP never travel with the copy.
    final png =
        quality == PhotoQuality.original || source.mimeType == 'image/png';
    final data = await output.toByteData(
      format: png ? ui.ImageByteFormat.png : ui.ImageByteFormat.rawRgba,
    );
    if (data == null) throw const FormatException('Photo');
    final extension = png ? 'png' : 'jpg';
    final file = File('${directory.path}/$index.$extension');
    if (png) {
      await file.writeAsBytes(data.buffer.asUint8List());
    } else {
      await _writeJpeg(
        file.path,
        data.buffer,
        output.width,
        output.height,
        quality == PhotoQuality.hd ? 93 : 80,
      );
    }
    final base = source.fileName.replaceFirst(RegExp(r'\.[^.]*$'), '');
    return MediaAttachment.fromPath(file.path, fileName: '$base.$extension');
  } finally {
    if (!identical(output, photo)) output.dispose();
    photo.dispose();
  }
}

Future<void> _writeJpeg(
  String path,
  ByteBuffer bytes,
  int width,
  int height,
  int quality,
) => Isolate.run(() {
  final image = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: bytes,
    numChannels: 4,
  );
  File(path).writeAsBytesSync(img.encodeJpg(image, quality: quality));
});

class PhotoEditor extends StatefulWidget {
  const PhotoEditor(this.source, this.initial, {super.key});
  final MediaAttachment source;
  final PhotoEdits? initial;
  @override
  State<PhotoEditor> createState() => _PhotoEditorState();
}

class _PhotoEditorState extends State<PhotoEditor> {
  late final Future<ui.Image> photo;
  late final strokes = [...?widget.initial?.strokes];
  late Rect crop = widget.initial?.crop ?? const Rect.fromLTWH(0, 0, 1, 1);
  late final label = TextEditingController(text: widget.initial?.text);
  bool cropping = false;
  Offset? origin;
  PhotoEdits get result =>
      PhotoEdits(crop: crop, strokes: strokes, text: label.text);
  @override
  void initState() {
    super.initState();
    photo = _decode(widget.source.path, 1400);
  }

  @override
  void dispose() {
    photo.then<void>((image) => image.dispose(), onError: (_, _) {});
    label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: l.photo_crop,
            isSelected: cropping,
            onPressed: () => setState(() => cropping = true),
            icon: const Icon(Icons.crop),
          ),
          IconButton(
            tooltip: l.photo_draw,
            isSelected: !cropping,
            onPressed: () => setState(() => cropping = false),
            icon: const Icon(Icons.draw),
          ),
          IconButton(
            icon: const Icon(Icons.undo),
            onPressed: () => setState(() {
              if (cropping) {
                crop = const Rect.fromLTWH(0, 0, 1, 1);
              } else if (strokes.isNotEmpty) {
                strokes.removeLast();
              }
            }),
          ),
          IconButton(
            tooltip: l.save,
            onPressed: () => Navigator.pop(context, result),
            icon: const Icon(Icons.check),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: FutureBuilder<ui.Image>(
                future: photo,
                builder: (context, snapshot) {
                  if (snapshot.hasError)
                    return Center(
                      child: Text(
                        l.photo_error,
                        style: const TextStyle(color: Colors.white),
                      ),
                    );
                  final image = snapshot.data;
                  if (image == null)
                    return const Center(child: CircularProgressIndicator());
                  return Center(
                    child: AspectRatio(
                      aspectRatio: image.width / image.height,
                      child: LayoutBuilder(
                        builder: (context, bounds) {
                          Offset normalize(Offset p) => Offset(
                            (p.dx / bounds.maxWidth).clamp(0, 1),
                            (p.dy / bounds.maxHeight).clamp(0, 1),
                          );
                          return GestureDetector(
                            onPanStart: (event) {
                              origin = normalize(event.localPosition);
                              if (!cropping) strokes.add([origin!]);
                            },
                            onPanUpdate: (event) => setState(() {
                              final p = normalize(event.localPosition);
                              if (cropping) {
                                final rect = Rect.fromPoints(origin!, p);
                                if (rect.shortestSide > .05) crop = rect;
                              } else {
                                strokes.last.add(p);
                              }
                            }),
                            child: CustomPaint(
                              foregroundPainter: _Markup(result),
                              child: RawImage(image: image, fit: BoxFit.fill),
                            ),
                          );
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
            ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: TextField(
                controller: label,
                maxLength: 100,
                decoration: InputDecoration(
                  labelText: l.photo_text,
                  prefixIcon: const Icon(Icons.title),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Markup extends CustomPainter {
  _Markup(this.edits);
  final PhotoEdits edits;
  @override
  void paint(Canvas canvas, Size size) {
    edits.paint(canvas, size);
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRect(edits.crop.scaleTo(size)),
      Paint()..color = Colors.black54,
    );
  }

  @override
  bool shouldRepaint(_Markup old) => true;
}

class EditedPhotoPreview extends StatefulWidget {
  const EditedPhotoPreview(this.path, this.edits, {super.key});
  final String path;
  final PhotoEdits edits;
  @override
  State<EditedPhotoPreview> createState() => _EditedPhotoPreviewState();
}

class _EditedPhotoPreviewState extends State<EditedPhotoPreview> {
  late final Future<ui.Image> _photo = _decode(widget.path, 1400);
  @override
  void dispose() {
    _photo.then<void>((image) => image.dispose(), onError: (_, _) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ui.Image>(
    future: _photo,
    builder: (context, snapshot) {
      if (snapshot.hasError)
        return Center(
          child: Text(
            context.l10n.photo_error,
            style: const TextStyle(color: Colors.white),
          ),
        );
      final image = snapshot.data;
      if (image == null)
        return const Center(child: CircularProgressIndicator());
      final crop = widget.edits.crop;
      return Center(
        child: AspectRatio(
          aspectRatio: image.width * crop.width / (image.height * crop.height),
          child: ClipRect(
            child: CustomPaint(painter: _EditedPixels(image, widget.edits)),
          ),
        ),
      );
    },
  );
}

class _EditedPixels extends CustomPainter {
  _EditedPixels(this.image, this.edits);
  final ui.Image image;
  final PhotoEdits edits;
  @override
  void paint(Canvas canvas, Size size) {
    final full = Size(
      size.width / edits.crop.width,
      size.height / edits.crop.height,
    );
    final crop = edits.crop.scaleTo(full);
    canvas.save();
    canvas.translate(-crop.left, -crop.top);
    paintImage(
      canvas: canvas,
      rect: Offset.zero & full,
      image: image,
      fit: BoxFit.fill,
    );
    edits.paint(canvas, full);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_EditedPixels old) =>
      old.edits != edits || old.image != image;
}
