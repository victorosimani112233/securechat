import 'dart:convert';
import 'dart:io';
import 'package:flutter_securechat/src/sharing/incoming_share.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('elcim-share-test-'));
  tearDown(() => root.deleteSync(recursive: true));

  Directory batch(String name, List<String> names) {
    final folder = Directory('${root.path}/$name')..createSync();
    for (final (i, title) in names.indexed) {
      File('${folder.path}/$i').writeAsStringSync(title);
    }
    File('${folder.path}/items.json').writeAsStringSync(
      jsonEncode([
        for (final name in names) {'name': name, 'mime': ''},
      ]),
    );
    return folder;
  }

  test(
    'ordered files with identical names survive a cold start until confirmation',
    () async {
      batch('partial-other', ['not-ready.pdf']);
      batch('ready-test', ['../photo.jpg', 'photo.jpg', 'paper.pdf']);
      final draft = (await IncomingShare.next(root))!;
      expect(draft.attachments.map((a) => a.fileName), [
        'photo.jpg',
        'photo.jpg',
        'paper.pdf',
      ]);
      expect(draft.attachments.map((a) => a.mimeType), [
        'image/jpeg',
        'image/jpeg',
        'application/pdf',
      ]);
      expect(draft.attachments.map((a) => a.path).toSet(), hasLength(3));
      expect(
        (await IncomingShare.next(root))!.directory.path,
        draft.directory.path,
      );
      await draft.markSubmitted();
      expect(await IncomingShare.next(root), isNull);
      expect(draft.directory.existsSync(), isFalse);
      expect(Directory('${root.path}/partial-other').existsSync(), isTrue);
    },
  );

  test(
    'an incomplete batch cannot prevent the next share from opening',
    () async {
      final broken = batch('ready-a', ['a', 'b']);
      File('${broken.path}/1').deleteSync();
      final good = batch('ready-b', ['other.pdf']);
      final draft = (await IncomingShare.next(root))!;
      expect(draft.directory.path, good.path);
      await draft.finish();
      expect(await IncomingShare.next(root), isNull);
      expect(broken.existsSync(), isFalse);
    },
  );
}
