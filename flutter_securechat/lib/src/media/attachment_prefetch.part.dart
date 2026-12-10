part of 'attachment_transport.dart';

/// Only completed ciphertext blocks are adopted. Neither a message nor a media
/// key is stored here. The normal pointer/download path owns verification.
class _PrefetchedPrefix {
  _PrefetchedPrefix(this.size, this.account);

  final int size;
  final String? account;
  Directory? scratch;
  File? file;
  int written = 0;
  bool stopped = false;
  HttpClientRequest? request;
  Timer? expiry;
  Future<void>? write;

  void stop() {
    stopped = true;
    expiry?.cancel();
    request?.abort();
  }

  Future<void> adopt(File partial) async {
    stop();
    await write;
    final data = file;
    if (data != null &&
        written > 0 &&
        await data.length() == written &&
        (!await partial.exists() || await partial.length() < written)) {
      // Both files live on the same filesystem under the account media directory.
      await data.rename(partial.path);
    }
  }

  Future<void> discard() async {
    stop();
    try {
      await write;
    } catch (_) {
      // A failed append leaves no usable new block.
    } finally {
      final dir = scratch;
      if (dir != null && await dir.exists()) await dir.delete(recursive: true);
    }
  }
}

extension _AttachmentPrefetchTransport on HttpAttachmentTransport {
  void _startPrefetch(String id, String scope, int size) {
    final root = _prefetchDirectory;
    final account = _currentAccount?.call();
    if (root == null ||
        (_currentAccount != null && account == null) ||
        _prefetchClosed ||
        !isAttachmentId(id) ||
        !isAttachmentId(scope) ||
        size < HttpAttachmentTransport.overlapThreshold ||
        size > 101 * 1024 * 1024 ||
        _prefetches.containsKey(id) ||
        _prefetches.length >= 2)
      return;
    final entry = _PrefetchedPrefix(size, account);
    _prefetches[id] = entry;
    entry.expiry = Timer(const Duration(minutes: 3), () {
      if (_prefetches[id] != entry) return;
      _prefetches.remove(id);
      unawaited(_discardQuietly(entry));
    });
    unawaited(_fillPrefetch(root, id, scope, entry));
  }

  Future<void> _discardQuietly(_PrefetchedPrefix entry) async {
    try {
      await entry.discard();
    } on IOException {
      // A later process can remove the expired scratch directory.
    }
  }

  Future<void> _preparePrefetchDirectory(Directory root) async {
    await root.create(recursive: true);
    final stale = DateTime.now().subtract(const Duration(minutes: 10));
    await for (final entity in root.list(followLinks: false)) {
      if (entity is Directory &&
          entity.uri.pathSegments
              .where((p) => p.isNotEmpty)
              .last
              .startsWith('rx-') &&
          (await entity.stat()).modified.isBefore(stale)) {
        await entity.delete(recursive: true);
      }
    }
  }

  Future<void> _fillPrefetch(
    Directory root,
    String id,
    String scope,
    _PrefetchedPrefix entry,
  ) async {
    try {
      final preparation = _preparePrefetch ??= _preparePrefetchDirectory(root);
      try {
        await preparation;
      } on IOException {
        if (identical(_preparePrefetch, preparation)) _preparePrefetch = null;
        rethrow;
      }
      if (entry.stopped) return;
      final dir = await root.createTemp('rx-');
      if (entry.stopped) {
        await dir.delete();
        return;
      }
      entry.scratch = dir;
      final file = entry.file = File('${dir.path}/prefix');
      final token = await _accessToken();
      if (token == null || token.isEmpty) return;
      var idle = 0;
      while (!entry.stopped &&
          entry.account == _currentAccount?.call() &&
          entry.written < entry.size) {
        final request = await _client
            .getUrl(_baseUri.resolve('/api/v1/attachments/$id/prefetch'))
            .timeout(HttpAttachmentTransport._timeout);
        if (entry.stopped || entry.account != _currentAccount?.call()) {
          request.abort();
          return;
        }
        entry.request = request;
        request.followRedirects = false;
        request.headers
          ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
          ..set(HttpHeaders.acceptEncodingHeader, 'identity')
          ..set('X-Attachment-Prefetch-Scope', scope)
          ..set('X-Attachment-Offset', entry.written);
        final response = await request.close().timeout(
          HttpAttachmentTransport._timeout,
        );
        if (response.statusCode == HttpStatus.noContent) {
          await response.drain<void>().timeout(
            HttpAttachmentTransport._timeout,
          );
          if (++idle >= 12) return;
          await Future<void>.delayed(
            Duration(milliseconds: idle == 1 ? 250 : 750),
          );
          continue;
        }
        final remaining = entry.size - entry.written;
        final count = remaining < 1024 * 1024 ? remaining : 1024 * 1024;
        final expectedRange =
            'bytes ${entry.written}-${entry.written + count - 1}/${entry.size}';
        if (response.statusCode != HttpStatus.partialContent ||
            response.contentLength != count ||
            response.headers[HttpHeaders.contentRangeHeader]?.singleOrNull !=
                expectedRange ||
            (response.headers[HttpHeaders.contentEncodingHeader]
                        ?.join(',')
                        .toLowerCase() ??
                    'identity') !=
                'identity') {
          await response.listen(null).cancel();
          return;
        }
        final block = BytesBuilder(copy: false);
        await for (final chunk in response.timeout(
          HttpAttachmentTransport._timeout,
        )) {
          if (entry.stopped || block.length + chunk.length > count) return;
          block.add(chunk);
        }
        if (entry.stopped || block.length != count) return;
        entry.write = file
            .writeAsBytes(block.takeBytes(), mode: FileMode.append)
            .then<void>((_) {
              entry.written += count;
            });
        await entry.write;
        idle = 0;
      }
    } catch (_) {
      // Partial support, logout, offline and I/O failures all fall back to the
      // published blob. A previously completed prefix can still be adopted.
    } finally {
      entry.request = null;
      if (entry.written == 0 && _prefetches[id] == entry) {
        _prefetches.remove(id);
        await _discardQuietly(entry);
      }
    }
  }
}
