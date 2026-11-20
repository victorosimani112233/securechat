import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show mapEquals, setEquals;
import 'package:flutter_securechat/src/background/background_scheduler.dart';
import 'package:flutter_securechat/src/background/scheduled_message_service.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/olm_pre_key_publisher.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/securechat_crypto_ffi.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_protocol_store.dart';
import 'package:flutter_securechat/src/domain/send_message_use_case.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

class _Scheduler extends Fake implements BackgroundScheduler {
  @override
  Future<void> scheduleMessage(ScheduledMessageEntity message) async {}

  @override
  Future<void> cancelScheduledMessage(String id) async {}
}

void main() {
  final masterKey = List<int>.generate(32, (i) => i + 1);
  final crypto = LocalAeadCryptoService(SecretKey(masterKey));
  late File file;
  late SecureChatDatabase database;

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('elcim_audit_');
    addTearDown(() => directory.delete(recursive: true));
    file = File('${directory.path}/store');
    database = await SecureChatDatabase.open(file: file, crypto: crypto);
    addTearDown(database.close);
  });

  test('key publication retries the same pending public keys', () async {
    final extension = Platform.isMacOS ? 'dylib' : 'so';
    final library = File(
      'native/securechat_crypto/target/release/libsecurechat_crypto.$extension',
    );
    final store = VodozemacProtocolStore(
      database: database,
      crypto: SecureChatCrypto.open(libraryPath: library.absolute.path),
      pickleKey: await VodozemacProtocolStore.derivePickleKey(masterKey),
    );
    await store.withAccount((_) {});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final signingKeys = <String>[];
    final batches = <Map<String, String>>[];
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      signingKeys.add(body['olmSigningKey'] as String);
      batches.add({
        for (final key in body['olmOneTimeKeys'] as List)
          key['keyId'] as String: key['publicKey'] as String,
      });
      request.response.statusCode = batches.length == 1
          ? HttpStatus.serviceUnavailable
          : HttpStatus.ok;
      request.response.write('{"status":"ok"}');
      await request.response.close();
    });
    final httpClient = HttpClient();
    addTearDown(() => httpClient.close(force: true));
    final publisher = OlmPreKeyPublisher(
      database: database,
      store: store,
      apiBaseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
      httpClient: httpClient,
      accessTokenProvider: () async => 'test',
    );
    await expectLater(
      publisher.publishIfNeeded(),
      throwsA(isA<OlmPreKeyPublishException>()),
    );
    await publisher.publishIfNeeded();
    expect(batches, hasLength(2));
    expect(batches.first.isNotEmpty, isTrue);
    expect(signingKeys.first == signingKeys.last, isTrue);
    expect(
      setEquals(batches.first.keys.toSet(), batches.last.keys.toSet()),
      isTrue,
    );
    expect(
      mapEquals(batches.first, batches.last),
      isTrue,
      reason: 'The same identity must retry the same pending key material.',
    );
  });

  test('two workers dispatch one occurrence once', () async {
    var now = DateTime(2026, 11, 20, 10);
    final second = await SecureChatDatabase.open(file: file, crypto: crypto);
    addTearDown(second.close);
    final session = SessionStore(userId: 'sender', accessToken: 'test')
      ..scheduledMessagesEnabled = true;
    final signaling = InMemorySignalingService();
    addTearDown(signaling.dispose);
    await signaling.connect(
      userId: 'sender',
      url: 'ws://local.invalid',
      accessToken: 'test',
    );
    ScheduledMessageService worker(SecureChatDatabase db) =>
        ScheduledMessageService(
          dao: db.scheduledMessages,
          sender: SendMessageUseCase(
            database: db,
            signaling: signaling,
            session: session,
            crypto: crypto,
          ),
          signaling: signaling,
          session: session,
          scheduler: _Scheduler(),
          now: () => now,
        );
    await database.conversations.insert(
      const ConversationEntity(
        id: 'peer',
        peerId: 'peer',
        peerName: 'Test',
        peerPhone: '',
      ),
    );
    final foreground = worker(database);
    final background = worker(second);
    final plan = await foreground.save(
      const ScheduledMessageDraft(
        content: 'test',
        recipients: ['peer'],
        recipientNames: ['Test'],
        hour: 11,
        minute: 0,
      ),
    );
    now = now.add(const Duration(hours: 2));
    await Future.wait([
      foreground.processPlan(plan.id, onlyWhenDue: true),
      background.processPlan(plan.id, onlyWhenDue: true),
    ]);
    expect(
      signaling.sentMessages.whereType<EncryptedSignalMessage>().length,
      1,
    );
  });
}
