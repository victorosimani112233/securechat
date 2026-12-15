import 'dart:io';
import 'dart:ui';

import 'package:flutter_securechat/src/features/chat/photo_editor.dart';
import 'package:flutter_securechat/src/media/media_attachment.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets(
    'photo exports strip GPS, preserve the source, apply edits and honor quality',
    (tester) async {
      await tester.runAsync(() async {
        final root = await Directory.systemTemp.createTemp('elcim-photo-test-');
        try {
          final original = img.Image(width: 1680, height: 100);
          original.exif.gpsIfd[1] = img.IfdValueAscii('N');
          final bytes = img.encodeJpg(original);
          expect(img.decodeJpg(bytes)!.exif.gpsIfd[1], isNotNull);
          final file = await File(
            '${root.path}/sample.jpg',
          ).writeAsBytes(bytes);
          final source = await MediaAttachment.fromPath(file.path);
          for (final quality in PhotoQuality.values) {
            final result = await preparePhoto(
              source,
              root,
              quality.index,
              quality,
              null,
            );
            final photo = img.decodeImage(
              await File(result.path).readAsBytes(),
            )!;
            expect(photo.width, quality == PhotoQuality.standard ? 1600 : 1680);
            expect(photo.exif.gpsIfd[1], isNull);
          }
          final edited = await preparePhoto(
            source,
            root,
            5,
            PhotoQuality.original,
            PhotoEdits(
              crop: const Rect.fromLTWH(0.25, 0, 0.5, 1),
              strokes: const [
                [Offset(0, 0.5), Offset(1, 0.5)],
              ],
              text: 'ELCIM',
            ),
          );
          final output = img.decodePng(await File(edited.path).readAsBytes())!;
          expect(output.width, 840);
          expect(output.getPixel(20, 50).r, greaterThan(0));
          expect(await file.readAsBytes(), bytes);
        } finally {
          await root.delete(recursive: true);
        }
      });
    },
  );
}
