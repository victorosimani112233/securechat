import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_securechat/src/media/attachment_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const block = 1024 * 1024;
  const length = 8 * block + 101;
  final id = 'a' * 43, scope = 'b' * 43, key = 'k' * 43;
  late Directory dir;
  late HttpServer server;
  late HttpClient client;
  late HttpAttachmentTransport transport;
  late Uint8List payload;
  late File result;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('elcim-overlap-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    client = HttpClient();
    transport = HttpAttachmentTransport(
      baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
      client: client,
      accessToken: () async => 'test',
      prefetchDirectory: Directory('${dir.path}/cache'),
    );
    payload = Uint8List(length);
    for (var i = 0; i < length; i++) {
      payload[i] = (i ^ (i >> 16)) & 255;
    }
    result = File('${dir.path}/verified-input.blob');
  });
  tearDown(() async {
    await transport.closePrefetch();
    client.close(force: true);
    await server.close(force: true);
    await dir.delete(recursive: true);
  });
  void serve(HttpRequest req, int start, int end) {
    req.response.statusCode = HttpStatus.partialContent;
    req.response.headers.set(
      'Content-Range',
      'bytes $start-${end - 1}/$length',
    );
    req.response.contentLength = end - start;
    req.response.add(Uint8List.sublistView(payload, start, end));
  }

  test(
    'a prefix arrives during upload and only the published suffix is fetched',
    () async {
      final firstBlockSaved = Completer<void>();
      final uploading = Completer<void>();
      final ranges = <String?>[];
      var negotiated = false;
      server.listen((req) async {
        final path = req.uri.path;
        if (path.endsWith('/resume/status')) {
          negotiated = req.headers.value('Upload-Prefetch') == '1';
          req.response.headers.set('X-Attachment-Prefetch-Id', id);
          req.response.headers.set('X-Attachment-Prefetch-Scope', scope);
          req.response.write('{"offset":0}');
        } else if (path.endsWith('/resume')) {
          // Keep the uploader outstanding until the receiver has committed a block.
          await req.drain<void>();
          uploading.complete();
          await firstBlockSaved.future;
          req.response.write(
            jsonEncode({'id': id, 'offset': length, 'deleteToken': key}),
          );
        } else if (path.endsWith('/prefetch')) {
          expect(req.headers.value('X-Attachment-Prefetch-Scope'), scope);
          final offset = int.parse(req.headers.value('X-Attachment-Offset')!);
          if (offset == 0) {
            await uploading.future;
            serve(req, 0, block);
          } else {
            expect(offset, block);
            if (!firstBlockSaved.isCompleted) firstBlockSaved.complete();
            req.response.statusCode = HttpStatus.noContent;
          }
        } else {
          expect(path, '/api/v1/attachments/$id');
          ranges.add(req.headers.value('Range'));
          serve(req, block, length);
        }
        await req.response.close();
      });
      final source = File('${dir.path}/source');
      await source.writeAsBytes(payload);
      final receipt = await transport.upload(
        source,
        idempotencyKey: key,
        onPrefetchReady: (hint, handle) =>
            transport.prefetch(hint, handle, length),
      );
      expect(negotiated, isTrue);
      expect(receipt.id, id);
      expect(await result.exists(), isFalse);
      await transport.download(
        id,
        result,
        maxBytes: length,
        requireExactSize: true,
      );
      expect(ranges, ['bytes=$block-']);
      expect(await result.readAsBytes(), payload);
      expect(await Directory('${dir.path}/cache').list().isEmpty, isTrue);
    },
  );

  test(
    'four published ranges resume their exact prefixes across a failed download',
    () async {
      final firstEnd = length ~/ 4;
      final requests = <String>[];
      var fail = true;
      server.listen((req) async {
        final range = req.headers.value('Range')!;
        requests.add(range);
        final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
        final start = int.parse(match[1]!), end = int.parse(match[2]!) + 1;
        if (start == 0 && fail) {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            'Content-Range',
            'bytes 0-${end - 1}/$length',
          );
          req.response.add(
            Uint8List.sublistView(payload, 0, 12345),
          ); // chunked, truncated
        } else {
          serve(req, start, end);
        }
        await req.response.close();
      });
      await expectLater(
        transport.download(
          id,
          result,
          maxBytes: length,
          requireExactSize: true,
        ),
        throwsA(isA<AttachmentTransportException>()),
      );
      expect(await result.exists(), isFalse);
      expect(requests, hasLength(4));
      fail = false;
      requests.clear();
      await transport.download(
        id,
        result,
        maxBytes: length,
        requireExactSize: true,
      );
      expect(requests, ['bytes=12345-${firstEnd - 1}']);
      expect(await result.readAsBytes(), payload);
    },
  );

  test(
    'older server ignoring prefetch and range still delivers one complete file',
    () async {
      final requests = <String?>[];
      var hints = 0;
      server.listen((req) async {
        if (req.uri.path.endsWith('/status')) {
          req.response.write('{"offset":0}');
        } else if (req.method == 'POST') {
          await req.drain<void>();
          req.response.write(
            jsonEncode({'offset': length, 'id': id, 'deleteToken': key}),
          );
        } else {
          requests.add(req.headers.value('Range'));
          req.response.contentLength = length;
          req.response.add(payload);
        }
        try {
          await req.response.close();
        } on IOException {
          /* discarded range probe */
        }
      });
      final source = File('${dir.path}/source');
      await source.writeAsBytes(payload);
      final sent = await transport.upload(
        source,
        idempotencyKey: key,
        onPrefetchReady: (_, _) => hints++,
      );
      await transport.download(
        sent.id,
        result,
        maxBytes: length,
        requireExactSize: true,
      );
      expect(hints, 0);
      expect(requests, ['bytes=0-${length ~/ 4 - 1}', null]);
      expect(await result.readAsBytes(), payload);
    },
  );
}
