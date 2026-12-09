import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/auth/phone_privacy.dart';
import 'package:flutter_securechat/src/contacts/contact_service.dart';
import 'package:flutter_securechat/src/contacts/private_contact_discovery.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'REH-05 (istemci): sunucu anahtar sorgusu hatasında 503 döndüğünde anahtarsız hesap görünmez ve geçerli kişiler silinmez',
    () async {
      final dir = await Directory.systemTemp.createTemp('reh05_');
      addTearDown(() => dir.delete(recursive: true));
      final db = await SecureChatDatabase.open(
        file: File('${dir.path}/store.db'),
        crypto: LocalAeadCryptoService(SecretKey(List<int>.filled(32, 5))),
      );
      addTearDown(db.close);

      const readyPhone = '+905321000001';
      const keylessPhone = '+905321000002';
      const readyUserId = '123e4567-e89b-42d3-a456-426614174101';
      const keylessUserId = '123e4567-e89b-42d3-a456-426614174102';

      final readyHash = await hashPhoneNumber(readyPhone);

      final fixture = await _TransientFailureDirectoryFixture.start(
        readyHash: readyHash,
        readyUserId: readyUserId,
      );
      addTearDown(fixture.close);

      final httpClient = HttpClient();
      addTearDown(() => httpClient.close(force: true));

      final api = PrivateContactDiscoveryApi(
        baseUrl: fixture.baseUrl,
        client: httpClient,
        random: Random(55),
      );
      final service = ContactService(
        deviceContacts: _StaticGateway(const [
          DeviceContact(displayName: 'Hazır Hesap', phoneNumber: readyPhone),
          DeviceContact(
            displayName: 'Anahtarsız Hesap',
            phoneNumber: keylessPhone,
          ),
        ]),
        api: api,
        database: db,
        session: SessionStore(
          userId: '123e4567-e89b-42d3-a456-426614174999',
          accessToken: 'access-token',
        ),
      );

      // 1. Sağlıklı an: yalnızca Olm anahtarlı hesap eşleşir, anahtarsız görünmez.
      final first = await service.importAndDiscover(force: true);
      expect(first.map((c) => c.id), [readyUserId]);
      expect(await db.contacts.getById(readyUserId), isNotNull);
      expect(await db.contacts.getById(keylessUserId), isNull);

      // 2. Sunucuda anahtar sorgusu geçici hata veriyor -> HttpRoutes.kt:461 503 döner.
      fixture.keyQueryUnavailable = true;
      await expectLater(
        service.importAndDiscover(force: true),
        throwsA(
          isA<PrivateDirectoryException>().having(
            (e) => e.statusCode,
            'statusCode',
            HttpStatus.serviceUnavailable,
          ),
        ),
      );

      // Geçerli kişi silinmemiş olmalı, anahtarsız hesap görünmemeli.
      expect(await db.contacts.getById(readyUserId), isNotNull);
      expect(await db.contacts.getById(keylessUserId), isNull);
      expect(await db.contacts.getRegisteredCount(), 1);

      // 3. Geçici hata düzelince eşleme normal şekilde tamamlanır.
      fixture.keyQueryUnavailable = false;
      final recovered = await service.importAndDiscover(force: true);
      expect(recovered.map((c) => c.id), [readyUserId]);
      expect(await db.contacts.getById(keylessUserId), isNull);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

const _keyId = 'pAQTBRUi6bA5OuUPgZTrhWj6E0WI5AcjUXe5StNKSXo';
const _modulusHex =
    'abc4d4aadcc4d22e9f1b2064015439d849c212a7278529944feee70764d09f23914af5c3d825db6694fc0f19f8d13924fe1337f8b0c079ce52bea2c0ff560733da8d284dd06fe6ab473df07118dce68c521707d9ffa03a2da8d7c76d378805897be15bdad3a43e10342685fa64b64d19f563ae2979c9a4e818228be79cdf7bba4eca3fe7eb53b2297957a20b79106107eebc81ae98f8f19f21785ee78cb004d6414c335c9d99dcda6b8288889cbb61e8c8d3062c1f4a86282838b3c836898690cf7564b1964a6c735e2c17b70b073a4a40065a25008c48b730b20a1b9134857404036ff8511de60fdfd294d496bb4e77b00817ca8179b2146a3123fbc95740194e9f96579496d73fafe1532146f202f052c789eb8c6b867f3a809be8dfc0061ce46504796205abd543e8be279cc566823eb2a27e1efc2ee59ea5eb9863e93c7ba6c1eb87cd8fa5bbc2e1b40f83baf572a0305fa4eaa794c6636ab960fe6bab811592b94d07689a08c6458418cc25c815d34af1d3629904a3958e93b06e74a533';
const _privateExponentHex =
    '17f27797209df212f237551de17a381c4ee02c90904d1b8864027c6ec69fe2929206df84ffcffb556dba471d5f029afdc221b4cbca51f3496560d2e3a70026933f4a2f0f20dafba4efbd936ace7011abb37ad1809387bcef5bb045a094e834f96a18ccf6664b94ced683c91453d129fba4a9fd2b26cc60336ec0a0e7ad5d1242085fb5bc24235adde1b46ad0eafe726b54332f6898f1700ce2f230ad05d60e693e839ca4dcb6099936a43ab117c4ca0d805e11e8b9d8be7915191ea61af05e74516857791918ad92f5176006ebfdbdf365f2c38b2564a2dbfb1bf4782231da5072bfb9402c5bef6bd9017020819589696cc9c9cb9f492aca4b2f66f77debad0f2644523933e386e853c15cceff8f91dac9639142789351738134b3038bb0b192bd02f501db14dbc66f91792237c5b6e632fba98c64c6f8b9c9c2715ed8e3d6b677aa4315245ff3948c62eb29978ab3c85cfac614da2bb3c6caa3139a5b7d79215f0a994841bdf7d018409e4b89744c9729d3aa0e064318d890d53bb51b95f701';

class _TransientFailureDirectoryFixture {
  _TransientFailureDirectoryFixture._(this.server, this._readyEntry);

  final HttpServer server;
  final Map<String, String> _readyEntry;
  final BigInt modulus = BigInt.parse(_modulusHex, radix: 16);
  final BigInt privateExponent = BigInt.parse(_privateExponentHex, radix: 16);
  bool keyQueryUnavailable = false;

  String get baseUrl => 'http://${server.address.address}:${server.port}';

  static Future<_TransientFailureDirectoryFixture> start({
    required String readyHash,
    required String readyUserId,
  }) async {
    final modulus = BigInt.parse(_modulusHex, radix: 16);
    final privateExponent = BigInt.parse(_privateExponentHex, radix: 16);
    final readyEntry = await _sealEntry(
      readyHash,
      readyUserId,
      modulus,
      privateExponent,
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fixture = _TransientFailureDirectoryFixture._(server, readyEntry);
    server.listen(fixture._handle);
    return fixture;
  }

  Future<void> close() => server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    request.response.headers.contentType = ContentType.json;
    try {
      switch ('${request.method} ${request.uri.path}') {
        case 'GET /api/v1/directory/config':
          request.response.write(
            jsonEncode({
              'version': 'elcim-directory-oprf-v1',
              'keyId': _keyId,
              'modulus': _encode(_toBytes(modulus, 384)),
              'exponent': 'AQAB',
              'batchSize': 256,
            }),
          );
          break;
        case 'POST /api/v1/directory/evaluate':
          final body =
              (jsonDecode(await utf8.decoder.bind(request).join()) as Map)
                  .cast<String, Object?>();
          final blinded = (body['blinded'] as List).cast<String>();
          final evaluated = blinded
              .map(
                (v) => _encode(
                  _toBytes(
                    _fromBytes(_decode(v)).modPow(privateExponent, modulus),
                    384,
                  ),
                ),
              )
              .toList(growable: false);
          request.response.write(
            jsonEncode({'keyId': _keyId, 'evaluated': evaluated}),
          );
          break;
        case 'GET /api/v1/directory/snapshot':
          if (keyQueryUnavailable) {
            request.response.statusCode = HttpStatus.serviceUnavailable;
            request.response.write(
              jsonEncode({'error': 'directory_temporarily_unavailable'}),
            );
            break;
          }
          request.response.write(
            jsonEncode({
              'keyId': _keyId,
              'entries': [_readyEntry],
            }),
          );
          break;
        default:
          request.response.statusCode = HttpStatus.notFound;
          request.response.write(jsonEncode({'error': 'not_found'}));
      }
    } finally {
      await request.response.close();
    }
  }

  static Future<Map<String, String>> _sealEntry(
    String phoneHash,
    String userId,
    BigInt modulus,
    BigInt privateExponent,
  ) async {
    final point = _fullDomainPoint(phoneHash, modulus);
    final evaluated = point.modPow(privateExponent, modulus);
    final token = crypto.sha256.convert([
      ...ascii.encode('elcim-directory-token-v1\x00'),
      ..._toBytes(evaluated, 384),
    ]).bytes;
    final label = _encode(
      crypto.sha256.convert([
        ...ascii.encode('elcim-directory-label-v1\x00'),
        ...token,
      ]).bytes,
    );
    final key = crypto.sha256.convert([
      ...ascii.encode('elcim-directory-entry-key-v1\x00'),
      ...token,
    ]).bytes;
    final nonce = List<int>.generate(12, (i) => i + 7);
    final aad = [
      ...ascii.encode('elcim-directory-entry-aad-v1\x00'),
      ...ascii.encode(_keyId),
      0,
      ...ascii.encode(label),
    ];
    final box = await AesGcm.with256bits().encrypt(
      utf8.encode(userId),
      secretKey: SecretKey(key),
      nonce: nonce,
      aad: aad,
    );
    return {
      'label': label,
      'sealedUserId': _encode([
        ...box.nonce,
        ...box.cipherText,
        ...box.mac.bytes,
      ]),
    };
  }

  static BigInt _fullDomainPoint(String phoneHash, BigInt modulus) {
    final phoneDomain = ascii.encode('elcim-directory-phone-v1\x00');
    for (var attempt = 0; attempt <= 255; attempt++) {
      final seed = crypto.sha256.convert([
        ...phoneDomain,
        ...ascii.encode(phoneHash),
        ..._int32(attempt),
      ]).bytes;
      final expanded = <int>[];
      var counter = 0;
      while (expanded.length < 400) {
        expanded.addAll(
          crypto.sha256.convert([...seed, ..._int32(counter++)]).bytes,
        );
      }
      final candidate =
          (_fromBytes(expanded) % (modulus - BigInt.one)) + BigInt.one;
      if (candidate > BigInt.one && candidate.gcd(modulus) == BigInt.one) {
        return candidate;
      }
    }
    throw StateError('test point mapping failed');
  }
}

class _StaticGateway implements DeviceContactsGateway {
  _StaticGateway(this._contacts);

  final List<DeviceContact> _contacts;

  @override
  Future<List<DeviceContact>> getAllContacts() async => _contacts;

  @override
  Future<bool> openAddContact({required String phone, String name = ''}) async =>
      false;

  @override
  Future<bool> requestPermission() async => true;
}

BigInt _fromBytes(List<int> bytes) {
  var result = BigInt.zero;
  for (final byte in bytes) {
    result = (result << 8) | BigInt.from(byte);
  }
  return result;
}

Uint8List _toBytes(BigInt value, int width) {
  final result = Uint8List(width);
  var remaining = value;
  for (var index = width - 1; index >= 0; index--) {
    result[index] = (remaining & BigInt.from(255)).toInt();
    remaining >>= 8;
  }
  return result;
}

Uint8List _int32(int value) {
  final bytes = ByteData(4)..setUint32(0, value, Endian.big);
  return bytes.buffer.asUint8List();
}

String _encode(List<int> bytes) => base64UrlEncode(bytes).replaceAll('=', '');

List<int> _decode(String value) => base64Url.decode(base64Url.normalize(value));
