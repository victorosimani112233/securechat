import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_securechat/src/crypto/vodozemac/olm_pre_key_publisher.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/securechat_crypto_ffi.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_protocol_store.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/vodozemac_test_crypto.dart';

void main() {
  final libraryPath = resolveVodozemacLibrary();

  test(
    'AG-05: anahtar yayininda ilk yanit kaybolunca ayni anahtar grubu tekrar gonderilir',
    () async {
      expect(
        libraryPath,
        isNotNull,
        reason: 'Vodozemac native kutuphanesi (libsecurechat_crypto) gerekli',
      );
      final dir = await Directory.systemTemp.createTemp('qa_ag05_');
      addTearDown(() => dir.delete(recursive: true));
      final dbFile = File('${dir.path}/store.db');
      final masterKey = List<int>.generate(32, (i) => i + 7);
      final crypto = LocalAeadCryptoService(SecretKey(masterKey));

      final rawUploads = <String>[];
      final parsedUploads = <Map<String, Object?>>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((request) async {
        final raw = await utf8.decoder.bind(request).join();
        rawUploads.add(raw);
        parsedUploads.add((jsonDecode(raw) as Map).cast<String, Object?>());
        if (rawUploads.length == 1) {
          // Ilk yanit kayboluyor: sunucu govdeyi aldi ama yanit yazmadan soketi kopardi.
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.destroy();
          return;
        }
        request.response.statusCode = HttpStatus.ok;
        request.response.write('{"status":"ok"}');
        await request.response.close();
      });

      final httpClient = HttpClient();
      addTearDown(() => httpClient.close(force: true));
      final baseUrl = Uri.parse('http://127.0.0.1:${server.port}');
      final pickleKey = await VodozemacProtocolStore.derivePickleKey(masterKey);

      // 1. Deneme: yanit kayboldugu icin ag/HTTP hatasi firlatir.
      final db1 = await SecureChatDatabase.open(file: dbFile, crypto: crypto);
      final store1 = VodozemacProtocolStore(
        database: db1,
        crypto: SecureChatCrypto.open(libraryPath: libraryPath!),
        pickleKey: pickleKey,
      );
      await store1.withAccount((_) {});
      final publisher1 = OlmPreKeyPublisher(
        database: db1,
        store: store1,
        apiBaseUrl: baseUrl,
        httpClient: httpClient,
        accessTokenProvider: () async => 'test-token',
      );
      await expectLater(
        publisher1.publishIfNeeded(),
        throwsA(anyOf(isA<HttpException>(), isA<SocketException>())),
      );
      await db1.close();

      // 2. Deneme (veritabani yeniden acilsa bile): birebir ayni anahtar grubu gider.
      final db2 = await SecureChatDatabase.open(file: dbFile, crypto: crypto);
      addTearDown(db2.close);
      final store2 = VodozemacProtocolStore(
        database: db2,
        crypto: SecureChatCrypto.open(libraryPath: libraryPath),
        pickleKey: pickleKey,
      );
      final publisher2 = OlmPreKeyPublisher(
        database: db2,
        store: store2,
        apiBaseUrl: baseUrl,
        httpClient: httpClient,
        accessTokenProvider: () async => 'test-token',
      );
      await publisher2.publishIfNeeded();

      expect(rawUploads, hasLength(2));
      expect(
        rawUploads[0],
        rawUploads[1],
        reason: 'Yanit kayboldugunda birebir ayni anahtar grubu tekrar gonderilmeli.',
      );

      final first = parsedUploads[0];
      final second = parsedUploads[1];
      expect(first['olmPublication'], second['olmPublication']);
      expect(first['olmIdentityKey'], second['olmIdentityKey']);
      expect(first['olmSigningKey'], second['olmSigningKey']);
      expect(first['olmFallbackKey'], second['olmFallbackKey']);
      expect(
        first['olmFallbackKeySignature'],
        second['olmFallbackKeySignature'],
      );
      Map<String, String> otkMap(Map<String, Object?> payload) => {
        for (final item in payload['olmOneTimeKeys'] as List)
          (item as Map)['keyId'] as String: item['publicKey'] as String,
      };
      expect(otkMap(first), isNotEmpty);
      expect(mapEquals(otkMap(first), otkMap(second)), isTrue);

      // Basarili yayindan sonra tekrar cagri gereksiz yukleme yapmaz.
      await publisher2.publishIfNeeded();
      expect(rawUploads, hasLength(2));
    },
  );
}
