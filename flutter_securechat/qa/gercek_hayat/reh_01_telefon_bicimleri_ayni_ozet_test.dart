import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_securechat/src/auth/phone_privacy.dart';
import 'package:flutter_securechat/src/contacts/private_contact_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'REH-01: dört farklı Türkiye telefon biçimi aynı normalize değer, SHA-256 özet ve OPRF noktasına dönüşür',
    () async {
      const inputs = [
        '0532 123 45 67',
        '+90 532 123 4567',
        '905321234567',
        '(532) 123-4567',
      ];

      final normalized = [for (final raw in inputs) normalizePhoneDigits(raw)];
      expect(normalized.toSet(), {'905321234567'});

      final hashes = [for (final raw in inputs) await hashPhoneNumber(raw)];
      expect(hashes.toSet(), hasLength(1));
      expect(hashes.first, matches(RegExp(r'^[0-9a-f]{64}$')));

      // PrivateContactDiscoveryApi'nin kullandığı tam alan noktası da dört
      // biçim için özdeş olmalıdır.
      final config = _testDirectoryConfig();
      final domainPoints = [
        for (final hash in hashes)
          DirectoryOprfMath.fullDomainPoint(hash, config),
      ];
      expect(domainPoints.toSet(), hasLength(1));

      // Aynı körleme çarpanı ile dört biçim aynı körlenmiş değeri üretir.
      final factor = DirectoryOprfMath.sampleGroupElement(
        config.modulus,
        Random(42),
      );
      final blinded = [
        for (final hash in hashes)
          DirectoryOprfMath.blindWithFactor(
            phoneHash: hash,
            config: config,
            factor: factor,
          ).encoded,
      ];
      expect(blinded.toSet(), hasLength(1));
    },
  );
}

const _modulusHex =
    'abc4d4aadcc4d22e9f1b2064015439d849c212a7278529944feee70764d09f23914af5c3d825db6694fc0f19f8d13924fe1337f8b0c079ce52bea2c0ff560733da8d284dd06fe6ab473df07118dce68c521707d9ffa03a2da8d7c76d378805897be15bdad3a43e10342685fa64b64d19f563ae2979c9a4e818228be79cdf7bba4eca3fe7eb53b2297957a20b79106107eebc81ae98f8f19f21785ee78cb004d6414c335c9d99dcda6b8288889cbb61e8c8d3062c1f4a86282838b3c836898690cf7564b1964a6c735e2c17b70b073a4a40065a25008c48b730b20a1b9134857404036ff8511de60fdfd294d496bb4e77b00817ca8179b2146a3123fbc95740194e9f96579496d73fafe1532146f202f052c789eb8c6b867f3a809be8dfc0061ce46504796205abd543e8be279cc566823eb2a27e1efc2ee59ea5eb9863e93c7ba6c1eb87cd8fa5bbc2e1b40f83baf572a0305fa4eaa794c6636ab960fe6bab811592b94d07689a08c6458418cc25c815d34af1d3629904a3958e93b06e74a533';
const _keyId = 'pAQTBRUi6bA5OuUPgZTrhWj6E0WI5AcjUXe5StNKSXo';

PrivateDirectoryConfig _testDirectoryConfig() {
  final modulus = BigInt.parse(_modulusHex, radix: 16);
  final bytes = List<int>.filled(384, 0);
  var current = modulus;
  for (var i = 383; i >= 0; i--) {
    bytes[i] = (current & BigInt.from(0xff)).toInt();
    current = current >> 8;
  }
  final modulusB64 = base64UrlEncode(bytes).replaceAll('=', '');
  expect(crypto.sha256.convert(utf8.encode('check')).bytes, hasLength(32));
  return PrivateDirectoryConfig.parse({
    'version': 'elcim-directory-oprf-v1',
    'keyId': _keyId,
    'modulus': modulusB64,
    'exponent': 'AQAB',
    'batchSize': 256,
  });
}
