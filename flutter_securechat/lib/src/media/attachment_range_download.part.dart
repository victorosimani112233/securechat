part of 'attachment_transport.dart';

/// Each lane retains a contiguous ciphertext prefix across disconnects. The
/// ordinary partial file remains the authoritative contiguous prefix. A crash
/// during the final join resumes at its on-disk length.
extension _AttachmentRangeDownload on HttpAttachmentTransport {
  List<File> _rangeFiles(File partial, int size) =>
      List.generate(4, (i) => File('${partial.path}.range-$size-$i'));

  Future<bool> _hasRangeFiles(List<File> files) async {
    for (final file in files) {
      if (await file.exists()) return true;
    }
    return false;
  }

  Future<void> _removeRangeFiles(List<File> files) async {
    for (final file in files) {
      if (await file.exists()) await file.delete();
    }
  }

  Future<bool> _downloadRanges(
    String token,
    String id,
    File partial,
    File target,
    int prefix,
    int size,
    void Function(int)? onProgress,
  ) async {
    const lanes = 4;
    final files = _rangeFiles(partial, size);
    final progress = List.filled(lanes, 0);
    final missing = <int>[];
    for (var i = 0; i < lanes; i++) {
      final start = size * i ~/ lanes;
      final end = size * (i + 1) ~/ lanes;
      final fromPrefix = (prefix - start).clamp(0, end - start);
      var saved = await files[i].exists() ? await files[i].length() : 0;
      if (saved > end - start) {
        await files[i].delete();
        saved = 0;
      }
      if (fromPrefix > saved && fromPrefix < end - start) {
        await partial
            .openRead(start + saved, start + fromPrefix)
            .pipe(files[i].openWrite(mode: FileMode.append));
      }
      progress[i] = (saved > fromPrefix ? saved : fromPrefix);
      if (progress[i] < end - start) missing.add(i);
    }

    Future<HttpClientResponse> open(int i) async {
      final request = await _client
          .getUrl(_baseUri.resolve('/api/v1/attachments/$id'))
          .timeout(HttpAttachmentTransport._timeout);
      request.followRedirects = false;
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.acceptEncodingHeader, 'identity')
        ..set(
          HttpHeaders.rangeHeader,
          'bytes=${size * i ~/ lanes + progress[i]}-${size * (i + 1) ~/ lanes - 1}',
        );
      return request.close().timeout(HttpAttachmentTransport._timeout);
    }

    Future<void> read(int i, HttpClientResponse response) async {
      final end = size * (i + 1) ~/ lanes;
      final start = size * i ~/ lanes + progress[i];
      if (response.statusCode != HttpStatus.partialContent ||
          response.headers[HttpHeaders.contentRangeHeader]?.singleOrNull !=
              'bytes $start-${end - 1}/$size' ||
          (response.contentLength >= 0 &&
              response.contentLength != end - start) ||
          (response.headers[HttpHeaders.contentEncodingHeader]
                      ?.join(',')
                      .toLowerCase() ??
                  'identity') !=
              'identity') {
        await response.listen(null).cancel();
        throw AttachmentTransportException(
          'invalid parallel response',
          statusCode: response.statusCode,
        );
      }
      final RandomAccessFile output;
      try {
        output = await files[i].open(mode: FileMode.append);
      } on IOException {
        await response.listen(null).cancel();
        rethrow;
      }
      var received = start;
      try {
        await for (final chunk in response.timeout(
          HttpAttachmentTransport._timeout,
        )) {
          if (received + chunk.length > end)
            throw const AttachmentTransportException('oversized range');
          await output.writeFrom(chunk);
          received += chunk.length;
          progress[i] += chunk.length;
          onProgress?.call(progress.fold(0, (a, b) => a + b));
        }
      } finally {
        await output.close();
      }
      if (received != end)
        throw const AttachmentTransportException('incomplete range');
    }

    if (missing.isNotEmpty) {
      // Check one bounded range before issuing the other requests. Older
      // servers may ignore Range and send the entire attachment.
      final first = missing.first;
      final response = await open(first);
      if (response.statusCode == HttpStatus.ok ||
          response.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
        await response.listen(null).cancel();
        await _removeRangeFiles(files);
        return false;
      }
      if (response.statusCode != HttpStatus.partialContent) {
        await response.listen(null).cancel();
        if (response.statusCode == HttpStatus.notFound)
          await _removeRangeFiles(files);
        throw AttachmentTransportException(
          'range download rejected',
          statusCode: response.statusCode,
        );
      }
      await Future.wait([
        read(first, response),
        for (final i in missing.skip(1))
          open(i).then((response) => read(i, response)),
      ]);
    }
    for (var i = 0; i < lanes; i++) {
      final start = size * i ~/ lanes;
      final end = size * (i + 1) ~/ lanes;
      if (prefix >= end) continue;
      await files[i]
          .openRead(prefix - start, end - start)
          .pipe(partial.openWrite(mode: FileMode.append));
      prefix = end;
    }
    if (await partial.length() != size)
      throw const AttachmentTransportException('incomplete assembled file');
    await _removeRangeFiles(files);
    await partial.rename(target.path);
    onProgress?.call(size);
    return true;
  }
}
