import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../media/media_attachment.dart';

/// Native receivers publish a directory by atomic rename once all providers
/// have finished copying. Only numbered files inside that directory are read.
class IncomingShare {
  IncomingShare._(this.directory, this.attachments);
  final Directory directory;
  final List<MediaAttachment> attachments;
  final _finished = Completer<void>();
  Future<void> get finished => _finished.future;

  Future<void> markSubmitted() =>
      File('${directory.path}/submitted').writeAsString('', flush: true);

  Future<void> finish() async {
    if (_finished.isCompleted) return;
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
    } finally {
      if (!_finished.isCompleted) _finished.complete();
    }
  }

  static Future<IncomingShare?> next(Directory root) async {
    if (!await root.exists()) return null;
    final batches = await root
        .list(followLinks: false)
        .where((e) => e is Directory)
        .cast<Directory>()
        .toList();
    // Filesystem order is unspecified. Consider the oldest complete share first.
    final ready = <(DateTime, Directory)>[];
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    for (final batch in batches) {
      final name = batch.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (!name.startsWith('ready-') && !name.startsWith('partial-')) continue;
      final date = (await batch.stat()).modified;
      if (date.isBefore(cutoff) ||
          await File('${batch.path}/submitted').exists()) {
        await batch.delete(recursive: true);
      } else if (name.startsWith('ready-')) {
        ready.add((date, batch));
      }
    }
    ready.sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, batch) in ready) {
      try {
        final manifest = File('${batch.path}/items.json');
        if (await manifest.length() > 65536) throw const FormatException();
        final rows = jsonDecode(await manifest.readAsString());
        if (rows is! List || rows.isEmpty || rows.length > 10)
          throw const FormatException();
        final attachments = <MediaAttachment>[];
        for (var i = 0; i < rows.length; i++) {
          final row = rows[i];
          if (row is! Map || row['name'] is! String || row['mime'] is! String)
            throw const FormatException();
          final path = '${batch.path}/$i';
          if (await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file)
            throw const FormatException();
          attachments.add(
            await MediaAttachment.fromPath(
              path,
              fileName: row['name'] as String,
              mimeType: row['mime'] as String,
            ),
          );
        }
        return IncomingShare._(batch, attachments);
      } on FormatException {
        await batch.delete(recursive: true);
      } on PathNotFoundException {
        if (await batch.exists()) await batch.delete(recursive: true);
      }
    }
    return null;
  }
}
