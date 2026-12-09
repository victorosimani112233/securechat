import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/network/network_resilience.dart';
import 'package:flutter_securechat/src/network/socket_diagnostics.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/storage_at_rest.dart';

void main() {
  test('ICE config retries a 401 before falling back to STUN', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final authorization = <String?>[];
    server.listen((request) async {
      final token = request.headers.value(HttpHeaders.authorizationHeader);
      authorization.add(token);
      if (token == 'Bearer fresh') {
        request.response.write(
          '{"iceServers":[{"urls":"turns:relay.invalid:5349","username":"u",'
          '"credential":"c"}]}',
        );
      } else {
        request.response.statusCode = HttpStatus.unauthorized;
      }
      await request.response.close();
    });
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final provider = HttpIceServerProvider(
      apiBaseUrl: 'http://127.0.0.1:${server.port}',
      accessTokenProvider: () async => 'expired',
      refreshAccessToken: () async => 'fresh',
      client: client,
    );

    final servers = await provider.fetch();
    expect(servers.single.urls, ['turns:relay.invalid:5349']);
    expect(authorization, ['Bearer expired', 'Bearer fresh']);
  });

  test('bulk frames are paced without delaying interactive signals', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final events = <SignalMessage>[];
    final allReceived = Completer<void>();
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      addTearDown(socket.close);
      socket.listen((event) {
        events.add(SignalMessage.decode(event as String));
        if (events.length == 7 && !allReceived.isCompleted) {
          allReceived.complete();
        }
      });
    });
    final signaling = WebSocketSignalingService();
    addTearDown(signaling.dispose);
    await signaling.connect(
      userId: 'me',
      url: 'ws://${server.address.address}:${server.port}',
      accessToken: 'token',
    );
    FileTransferSignal chunk(int index, {String data = 'opaque'}) =>
        FileTransferSignal(
          senderId: 'me',
          recipientId: 'peer',
          timestamp: DateTime.now(),
          fileName: 'attachment.bin',
          mimeType: 'application/octet-stream',
          fileSize: 6,
          data: data,
          transferId: 'transfer',
          chunkIndex: index,
          totalChunks: 6,
        );
    final clock = Stopwatch()..start();
    final pending = List.generate(6, (index) => signaling.send(chunk(index)));
    expect(
      await signaling.send(
        TypingIndicatorSignal(
          senderId: 'me',
          recipientId: 'peer',
          timestamp: DateTime.now(),
          isTyping: true,
        ),
      ),
      isTrue,
    );
    expect(await Future.wait(pending), everyElement(isTrue));
    expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(240));
    await allReceived.future.timeout(const Duration(seconds: 5));
    expect(
      events.indexWhere((event) => event is TypingIndicatorSignal),
      lessThan(5),
    );
    expect(
      events.whereType<FileTransferSignal>().map((event) => event.chunkIndex),
      [0, 1, 2, 3, 4, 5],
    );
    expect(
      await signaling.send(chunk(0, data: 'x' * SignalMessage.maxEncodedBytes)),
      isFalse,
    );
    final stale = signaling.send(chunk(0));
    await signaling.disconnect();
    expect(await stale, isFalse);
    expect(events, hasLength(7));
  });

  test(
    'offline queue persists encrypted signals and flushes in order',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final signaling = InMemorySignalingService();
      final queue = OfflineMessageQueue(
        database: fixture.database,
        signaling: signaling,
      )..start();
      addTearDown(queue.close);

      final signal = EncryptedSignalMessage(
        senderId: 'me',
        recipientId: 'alice',
        timestamp: DateTime.fromMillisecondsSinceEpoch(100),
        envelope: 'ciphertext-only',
      );
      expect(await queue.sendOrQueue(signal), isFalse);
      expect(await queue.getPendingCount(), 1);
      expect(
        await storageAtRest(fixture.file),
        isNot(contains('ciphertext-only')),
      );

      await signaling.connect(
        userId: 'me',
        url: 'ws://local',
        accessToken: 'token',
      );
      final result = await queue.flushQueue();
      expect(result.remaining, 0);
      expect(signaling.sentMessages.single.toJson(), signal.toJson());
    },
  );

  test(
    'a burst of frames is paced instead of tripping the server limit',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final received = <int>[];
      final arrivals = <int>[];
      final clock = Stopwatch()..start();
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        addTearDown(socket.close);
        socket.listen((event) {
          final signal = SignalMessage.decode(event as String);
          if (signal is EncryptedSignalMessage) {
            received.add(int.parse(signal.envelope));
            arrivals.add(clock.elapsedMilliseconds);
          }
        });
      });
      // Kucuk sinirlarla: 5 cerceve hemen, sonra saniyede 50.
      final signaling = WebSocketSignalingService(
        frameBurst: 5,
        framesPerSecond: 50,
      );
      addTearDown(signaling.dispose);
      await signaling.connect(
        userId: 'me',
        url: 'ws://${server.address.address}:${server.port}',
        accessToken: 'token',
      );
      clock.reset();
      // Buyuk bir gruba tek mesaj: her uyeye ayri cerceve.
      final sends = [
        for (var index = 0; index < 30; index++)
          signaling.send(
            EncryptedSignalMessage(
              senderId: 'me',
              recipientId: 'member-$index',
              timestamp: DateTime.now(),
              envelope: '$index',
            ),
          ),
      ];
      expect(await Future.wait(sends), everyElement(isTrue));
      // 25 cerceve kovanin dolmasini bekler: en az ~0,5 sn.
      expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(450));
      for (var attempt = 0; attempt < 50 && received.length < 30; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(received, List.generate(30, (index) => index));
      // Hicbir 100 ms'lik dilimde kovanin izin verdiginden fazlasi yok.
      for (final start in arrivals) {
        final inWindow = arrivals
            .where((time) => time >= start && time < start + 100)
            .length;
        expect(inWindow, lessThanOrEqualTo(5 + 5 + 1));
      }
    },
  );

  test('offline queue refuses non-encrypted transient signals', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    final queue = OfflineMessageQueue(
      database: fixture.database,
      signaling: InMemorySignalingService(),
    );

    expect(
      () => queue.sendOrQueue(
        TypingIndicatorSignal(
          senderId: 'me',
          recipientId: 'alice',
          timestamp: DateTime.now(),
          isTyping: true,
        ),
      ),
      throwsArgumentError,
    );
  });

  test('reliable outbox survives socket send until an E2EE receipt', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    final signaling = InMemorySignalingService();
    await signaling.connect(
      userId: 'me',
      url: 'ws://local',
      accessToken: 'token',
    );
    final queue = OfflineMessageQueue(
      database: fixture.database,
      signaling: signaling,
    );
    addTearDown(queue.close);
    await fixture.database.conversations.insert(
      const ConversationEntity(
        id: 'alice',
        peerId: 'alice',
        peerName: 'Alice',
        peerPhone: '',
      ),
    );
    await fixture.database.messages.insert(
      const MessageEntity(
        id: 'message-1',
        conversationId: 'alice',
        senderId: 'me',
        content: 'text',
        contentType: StorageMessageContentType.text,
        timestamp: 100,
        status: StorageMessageStatus.sent,
        isOutgoing: true,
      ),
    );
    final signal = EncryptedSignalMessage(
      senderId: 'me',
      recipientId: 'alice',
      timestamp: DateTime.fromMillisecondsSinceEpoch(100),
      envelope: 'ciphertext-only',
      deliveryId: List.filled(43, 'A').join(),
    );

    expect(await queue.sendReliably(signal, messageId: 'message-1'), isTrue);
    expect(await queue.getPendingCount(), 1);
    expect((await queue.flushQueue()).remaining, 1);

    await queue.acknowledgeReceipt('message-1', 'alice');
    expect(await queue.getPendingCount(), 0);
  });

  test(
    'offline message keeps its first connected alert time and never retries a deleted or misaddressed message',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      final db = fixture.database;
      await db.conversations.insert(
        const ConversationEntity(
          id: 'chat',
          peerId: 'alice',
          peerName: 'Alice',
          peerPhone: '',
        ),
      );
      const row = MessageEntity(
        id: 'm',
        conversationId: 'chat',
        senderId: 'me',
        content: 'hello',
        contentType: StorageMessageContentType.text,
        timestamp: 100,
        status: StorageMessageStatus.sent,
        isOutgoing: true,
      );
      await db.messages.insert(row);
      final signaling = InMemorySignalingService();
      final start = DateTime.now();
      var clock = start;
      final queue = OfflineMessageQueue(
        database: db,
        signaling: signaling,
        now: () => clock,
      );
      addTearDown(queue.close);
      EncryptedSignalMessage packet(String peer, String id) =>
          EncryptedSignalMessage(
            senderId: 'me',
            recipientId: peer,
            timestamp: start,
            envelope: 'opaque',
            deliveryId: id * 43,
            soundTag: 'S' * 43,
          );
      await queue.sendReliably(packet('alice', 'A'), messageId: 'm');
      await queue.sendReliably(packet('other', 'B'), messageId: 'm');
      expect(signaling.sentMessages, isEmpty);
      clock = start.add(const Duration(days: 2));
      await signaling.connect(
        userId: 'me',
        url: 'ws://local',
        accessToken: 'token',
      );
      await queue.flushQueue();
      expect(signaling.sentMessages, hasLength(1));
      final first = signaling.sentMessages.single as EncryptedSignalMessage;
      expect(first.recipientId, 'alice');
      expect(first.alertStartedAt, clock.millisecondsSinceEpoch);
      clock = clock.add(const Duration(days: 1));
      await queue.flushQueue();
      expect(
        (signaling.sentMessages.last as EncryptedSignalMessage).alertStartedAt,
        first.alertStartedAt,
      );
      await db.messages.delete('m');
      clock = clock.add(const Duration(days: 1));
      await queue.flushQueue();
      expect(signaling.sentMessages, hasLength(2));
      expect(await queue.getPendingCount(), 0);
    },
  );

  test('a retry drops expired messages and departed group members before the socket write', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    final db = fixture.database;
    final now = DateTime.now();
    await db.conversations.insert(const ConversationEntity(
      id: 'g', peerId: 'g', peerName: 'Group', peerPhone: '', isGroup: true, groupMembers: 'me,bob',
    ));
    final parent = MessageEntity(id: 'g-msg', conversationId: 'g', senderId: 'me',
      content: 'hello', contentType: StorageMessageContentType.text, timestamp: now.millisecondsSinceEpoch,
      status: StorageMessageStatus.sent, isOutgoing: true, receiptRecipients: const ['alice', 'bob']);
    await db.messages.insert(parent);
    final signaling = InMemorySignalingService();
    final queue = OfflineMessageQueue(database: db, signaling: signaling, now: () => now);
    addTearDown(queue.close);
    for (final peer in ['alice', 'bob']) {
      await queue.sendReliably(EncryptedSignalMessage(senderId: 'me', recipientId: peer,
        timestamp: now, envelope: 'opaque', deliveryId: peer[0] * 43), messageId: parent.id);
    }
    await signaling.connect(userId: 'another', url: 'ws://local', accessToken: 'other');
    expect((await queue.flushQueue()).sent, 0);
    expect(signaling.sentMessages, isEmpty);
    await signaling.connect(userId: 'me', url: 'ws://local', accessToken: 'token');
    expect((await queue.flushQueue()).sent, 1);
    expect(signaling.sentMessages.single.recipientId, 'bob');
    await db.messages.insert(parent.copyWith(expiresAt: now.millisecondsSinceEpoch));
    expect((await queue.flushQueue()).remaining, 0);
    expect(signaling.sentMessages, hasLength(1));
  });

  test(
    'expired reliable outbox is bounded and marks undelivered message failed',
    () async {
      final fixture = await _openFixture();
      addTearDown(fixture.close);
      await fixture.database.messages.insert(
        const MessageEntity(
          id: 'expired-message',
          conversationId: 'alice',
          senderId: 'me',
          content: 'local plaintext',
          contentType: StorageMessageContentType.text,
          timestamp: 1,
          status: StorageMessageStatus.sent,
          isOutgoing: true,
        ),
      );
      await fixture.database.pendingSignals.put(
        PendingSignalEntity(
          id: List.filled(43, 'E').join(),
          encodedSignal: '{}',
          createdAt: DateTime.now()
              .subtract(const Duration(days: 31))
              .millisecondsSinceEpoch,
          messageId: 'expired-message',
          recipientId: 'alice',
          retainUntilReceipt: true,
        ),
      );
      final queue = OfflineMessageQueue(
        database: fixture.database,
        signaling: InMemorySignalingService(),
      );
      addTearDown(queue.close);

      final result = await queue.flushQueue();

      expect(result.remaining, 0);
      expect(
        (await fixture.database.messages.getById('expired-message'))?.status,
        StorageMessageStatus.failed,
      );
    },
  );

  test('stuck sending messages are marked failed after timeout', () async {
    final fixture = await _openFixture();
    addTearDown(fixture.close);
    const nowMs = 100000;
    await fixture.database.messages.insert(
      const MessageEntity(
        id: 'old',
        conversationId: 'alice',
        senderId: 'me',
        content: 'old encrypted payload',
        contentType: StorageMessageContentType.text,
        timestamp: 1000,
        status: StorageMessageStatus.sending,
        isOutgoing: true,
      ),
    );
    await fixture.database.messages.insert(
      const MessageEntity(
        id: 'new',
        conversationId: 'alice',
        senderId: 'me',
        content: 'new encrypted payload',
        contentType: StorageMessageContentType.text,
        timestamp: 90000,
        status: StorageMessageStatus.sending,
        isOutgoing: true,
      ),
    );

    await fixture.database.messages.insert(
      const MessageEntity(
        id: 'resumable',
        conversationId: 'alice',
        senderId: 'me',
        content: '',
        contentType: StorageMessageContentType.file,
        timestamp: 1000,
        status: StorageMessageStatus.sending,
        isOutgoing: true,
      ),
    );
    final recovered =
        await StuckMessageRecovery(
          fixture.database,
          hasPendingAttachment: (id) async => id == 'resumable',
        ).recoverStuckMessages(
          timeout: const Duration(seconds: 30),
          now: DateTime.fromMillisecondsSinceEpoch(nowMs),
        );
    expect(recovered, 1);
    expect(
      (await fixture.database.messages.getById('resumable'))?.status,
      StorageMessageStatus.sending,
    );
    expect(
      (await fixture.database.messages.getById('old'))?.status,
      StorageMessageStatus.failed,
    );
    expect(
      (await fixture.database.messages.getById('new'))?.status,
      StorageMessageStatus.sending,
    );
  });

  test('a second connect while the first is in flight still connects', () async {
    // Sahada gorulen kilitlenme: VoIP uyandirmasi, acilis yolu daha
    // baglanirken `connect()` cagiriyordu. Soket kapanip kusak artiyor ama
    // durum `connecting` kaliyordu; sonraki her `_open` "zaten baglaniyor"
    // deyip cikiyor ve baglanti BIR DAHA kurulmuyordu.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    // Yukseltme geciktirilir ki ilk deneme `connecting` durumundayken
    // ikincisi devreye girsin; sahadaki yaris tam boyle olusuyor.
    server.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await WebSocketTransformer.upgrade(request);
    });

    final signaling = WebSocketSignalingService();
    addTearDown(signaling.disconnect);
    final url = 'ws://${server.address.address}:${server.port}';
    final first = signaling.connect(
      userId: 'me',
      url: url,
      accessToken: 'access-1',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      signaling.currentStatus.state,
      SignalingConnectionState.connecting,
      reason: 'yaris kurulamadi; ilk deneme ucusta olmali',
    );
    final second = signaling.connect(
      userId: 'me',
      url: url,
      accessToken: 'access-1',
    );
    await Future.wait([first, second]);

    expect(
      await signaling.ensureConnected(timeout: const Duration(seconds: 5)),
      isTrue,
    );
    expect(signaling.currentStatus.isConnected, isTrue);
  });

  test('a network change during an in-flight open opens no second socket', () async {
    // Saha kaydi: `open dialing` 0.7 ms arayla IKI kez. `_open` ilk
    // `await`'inden once durumu `connecting` yazmadigi icin ikinci cagri
    // kontrolu geciyordu. Sunucu tek oturum kuraliyla birini dusurur, yerelde
    // oteki "superseded" olup mesajlari atilir: kuyruktan cekilmis
    // `sdp_offer` boylece kayboluyordu.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final live = <WebSocket>[];
    var peak = 0;
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      live.add(socket);
      if (live.length > peak) peak = live.length;
      socket.listen((_) {}, onDone: () => live.remove(socket));
    });

    final signaling = WebSocketSignalingService();
    addTearDown(signaling.dispose);
    final url = 'ws://${server.address.address}:${server.port}';
    // Yavas jeton saglayici, sahadaki yarisi acan pencereyi genisletir.
    final first = signaling.connect(
      userId: 'me',
      url: url,
      accessToken: 'access-1',
      tokenProvider: () async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        return 'access-1';
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final second = signaling.onNetworkChanged(isAvailable: true);
    await Future.wait([first, second]);
    expect(
      await signaling.ensureConnected(timeout: const Duration(seconds: 5)),
      isTrue,
    );

    expect(peak, 1, reason: 'ayni anda ikinci soket acilmamali');
  });

  // Cihaz olcumu (2026-11-04): iOS'ta `connectivity_plus` soket KURULDUKTAN
  // 13 ms sonra "ag yok" bildirdi. Eski kod calisan soketi kapatiyor ve
  // yeniden cevirmeyi yasakliyordu; kurtulus yalnizca eklentinin fikrini
  // degistirmesine kaliyordu ve bu 10 dakika surdu. O pencerede gelen arama
  // kabul edilemedi: "accept finished; accepted=false".
  test('a false offline report keeps a live socket usable', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final sent = <String>[];
    final delivered = Completer<void>();
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((Object? frame) {
        sent.add('$frame');
        if (!delivered.isCompleted) delivered.complete();
      });
    });

    final signaling = WebSocketSignalingService();
    addTearDown(signaling.dispose);
    await signaling.connect(
      userId: 'me',
      url: 'ws://${server.address.address}:${server.port}',
      accessToken: 'access-1',
    );
    expect(await signaling.ensureConnected(), isTrue);

    await signaling.onNetworkChanged(isAvailable: false);

    expect(
      signaling.currentStatus.isConnected,
      isTrue,
      reason: 'ipucu kanit degil; calisan soket kapatilmamali',
    );
    expect(
      await signaling.send(
        CallControlSignal(
          senderId: 'me',
          recipientId: 'peer',
          timestamp: DateTime.fromMillisecondsSinceEpoch(1),
          action: 'accept',
        ),
      ),
      isTrue,
      reason: 'kabul gidebilmeli',
    );
    await delivered.future.timeout(const Duration(seconds: 5));
    expect(sent.single, contains('call_control'));
  });

  test('a connect while the network reports offline still dials', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) {});
    });

    final signaling = WebSocketSignalingService();
    addTearDown(signaling.dispose);
    // Acilisin tam durumu: ilk anlik goruntu "ag yok" diyor.
    await signaling.onNetworkChanged(isAvailable: false);

    await signaling.connect(
      userId: 'me',
      url: 'ws://${server.address.address}:${server.port}',
      accessToken: 'access-1',
    );

    expect(
      await signaling.ensureConnected(timeout: const Duration(seconds: 5)),
      isTrue,
      reason: 'cevirmenin kendisi tek guvenilir test',
    );
  });

  test('retrying a connected socket restores the ability to send', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    var upgrades = 0;
    final received = Completer<Object?>();
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      upgrades++;
      socket.listen((frame) {
        if (!received.isCompleted) received.complete(frame);
      });
    });
    final signaling = WebSocketSignalingService();
    addTearDown(signaling.dispose);
    await signaling.connect(
      userId: 'me',
      url: 'ws://127.0.0.1:${server.port}',
      accessToken: 'access',
    );
    await signaling.retryConnection();
    expect(upgrades, 2);
    final message = PresenceSubscribeSignal(
      senderId: 'me',
      recipientId: 'peer',
      timestamp: DateTime.now(),
    );
    expect(await signaling.send(message), isTrue);
    expect(
      await received.future.timeout(const Duration(seconds: 3)),
      message.encode(),
    );
  });

  // Cihaz olcumu (2026-11-05): uyandirma yolu `connect()` ile soket aciyor,
  // sunucu cevrimdisi kuyrugu ONA bosaltip Redis'ten siliyor, ve tam o anda
  // uygulamanin kendi acilis yolu ikinci bir `connect()` cagirip o soketi
  // kapatiyordu. Teklif kalici olarak kayboluyor: telefon caliyor, kabul
  // ediliyor, Dart'ta arama hic kurulmuyor.
  test('a second connect for the same user keeps the flushed socket', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    var upgrades = 0;
    var flushed = false;
    server.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final socket = await WebSocketTransformer.upgrade(request);
      upgrades++;
      // Gercek sunucu gibi: kuyruk YALNIZ bir kez gonderilir.
      if (!flushed) {
        flushed = true;
        socket.add(
          PresenceUpdateSignal(
            senderId: 'server',
            recipientId: 'me',
            timestamp: DateTime.fromMillisecondsSinceEpoch(1),
            isOnline: true,
            lastSeen: null,
          ).encode(),
        );
      }
      socket.listen((_) {});
    });

    final signaling = WebSocketSignalingService();
    addTearDown(signaling.dispose);
    final received = signaling.incoming.first;
    final url = 'ws://${server.address.address}:${server.port}';

    // Uyandirma yolu.
    final wake = signaling.connect(
      userId: 'me',
      url: url,
      accessToken: 'access-1',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      signaling.currentStatus.state,
      SignalingConnectionState.connecting,
      reason: 'yaris kurulamadi; cevirme ucusta olmali',
    );
    // Uygulamanin kendi acilis yolu, ayni kullanici ve adres.
    final startup = signaling.connect(
      userId: 'me',
      url: url,
      accessToken: 'access-1',
    );
    await Future.wait([wake, startup]);

    expect(
      await received.timeout(const Duration(seconds: 5)),
      isA<PresenceUpdateSignal>(),
      reason: 'sunucunun bosalttigi cerceve atilmamali',
    );
    expect(upgrades, 1, reason: 'ikinci bir soket acilmamali');
  });

  test('a network change does not discard a socket the server flushed to', () async {
    // Saha olcumu (2026-11-04): sunucu baglantiyi kabul edip cevrimdisi
    // kuyrugunu ONA bosaltti ve Redis'ten sildi; 3 ms sonra istemci ayni
    // soketi "superseded" diyerek kapatti. Sekiz mesaj, `sdp_offer` dahil,
    // kalici olarak kayboldu ve arama hic kurulmadi.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    var flushed = false;
    server.listen((request) async {
      // Yukseltme geciktirilir: sahadaki ag bildirimi, cevirme BASLADIKTAN
      // sonra ama el sikismasi bitmeden geliyor. Tetikleyici pencere bu.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final socket = await WebSocketTransformer.upgrade(request);
      // Gercek sunucu gibi: kuyruk baglanti kurulur kurulmaz bosaltilir ve
      // Redis'ten SILINIR, yani yalnizca BIR kez gonderilir. Her baglantida
      // yeniden gondermek sahadaki kalici kaybi gizler.
      if (flushed) {
        socket.listen((_) {});
        return;
      }
      flushed = true;
      socket.add(
        PresenceUpdateSignal(
          senderId: 'server',
          recipientId: 'me',
          timestamp: DateTime.fromMillisecondsSinceEpoch(1),
          isOnline: true,
          lastSeen: null,
        ).encode(),
      );
      socket.listen((_) {});
    });

    final signaling = WebSocketSignalingService();
    addTearDown(signaling.dispose);
    final received = signaling.incoming.first;
    final url = 'ws://${server.address.address}:${server.port}';
    final connect = signaling.connect(
      userId: 'me',
      url: url,
      accessToken: 'access-1',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      signaling.currentStatus.state,
      SignalingConnectionState.connecting,
      reason: 'yaris kurulamadi; cevirme ucusta olmali',
    );
    // Sahadaki tetikleyici: el sikismasi surerken gelen ag bildirimi.
    final network = signaling.onNetworkChanged(isAvailable: true);
    await Future.wait([connect, network]);

    expect(
      await received.timeout(const Duration(seconds: 5)),
      isA<PresenceUpdateSignal>(),
      reason: 'sunucunun bosalttigi cerceve atilmamali',
    );
  });

  test('websocket signaling sends auth and exchanges typed messages', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final requestSeen = Completer<HttpRequest>();
    final receivedByServer = Completer<String>();
    late WebSocket serverSocket;
    server.listen((request) async {
      if (!requestSeen.isCompleted) requestSeen.complete(request);
      serverSocket = await WebSocketTransformer.upgrade(request);
      serverSocket.listen((event) {
        if (event is String && !receivedByServer.isCompleted) {
          receivedByServer.complete(event);
        }
      });
      serverSocket.add(
        PresenceUpdateSignal(
          senderId: 'server',
          recipientId: 'me',
          timestamp: DateTime.fromMillisecondsSinceEpoch(1),
          isOnline: true,
          lastSeen: DateTime.fromMillisecondsSinceEpoch(1),
        ).encode(),
      );
    });

    final telemetry = WebSocketTelemetry();
    final signaling = WebSocketSignalingService(telemetry: telemetry);
    addTearDown(signaling.disconnect);
    final incoming = signaling.incoming.first;
    await signaling.connect(
      userId: 'me',
      url: 'ws://${server.address.address}:${server.port}',
      accessToken: 'access-1',
    );

    final request = await requestSeen.future;
    expect(request.uri.queryParameters['userId'], 'me');
    expect(
      request.headers.value(HttpHeaders.authorizationHeader),
      'Bearer access-1',
    );
    expect(
      request.headers.value(WebSocketSignalingService.callCapabilityHeader),
      'true',
    );
    expect(signaling.currentStatus.isConnected, isTrue);
    expect(telemetry.current.connects, 1);
    expect(await incoming, isA<PresenceUpdateSignal>());

    final outgoing = TypingIndicatorSignal(
      senderId: 'me',
      recipientId: 'alice',
      timestamp: DateTime.fromMillisecondsSinceEpoch(2),
      isTyping: true,
    );
    expect(await signaling.send(outgoing), isTrue);
    expect(
      SignalMessage.decode(await receivedByServer.future).toJson(),
      outgoing.toJson(),
    );
    await signaling.disconnect();
    expect(telemetry.current.disconnects, 1);
    expect(telemetry.current.lastWasNormalClose, isTrue);
    await serverSocket.close();
  });

  test(
    'headless message socket declares no call handler across reconnects',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      final headers = <String?>[];
      server.listen((request) async {
        headers.add(
          request.headers.value(WebSocketSignalingService.callCapabilityHeader),
        );
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        socket.listen((_) {});
      });
      final signaling = WebSocketSignalingService(callCapable: false);
      addTearDown(() async {
        await signaling.dispose();
        for (final socket in sockets) {
          await socket.close();
        }
        await server.close(force: true);
      });
      for (var i = 0; i < 2; i++) {
        await signaling.connect(
          userId: 'me',
          url: 'ws://${server.address.address}:${server.port}',
          accessToken: 'background-token',
        );
        expect(signaling.currentStatus.isConnected, isTrue);
        await signaling.disconnect();
      }
      expect(headers, ['false', 'false']);
    },
  );

  test(
    'signaling disposal cancels a pending reconnect without delay',
    () async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final telemetry = WebSocketTelemetry();
      final telemetryDone = Completer<void>();
      telemetry.states.listen((_) {}, onDone: telemetryDone.complete);
      final signaling = WebSocketSignalingService(telemetry: telemetry);

      await signaling.connect(
        userId: 'me',
        url: 'ws://127.0.0.1:$port',
        accessToken: 'access',
      );
      expect(signaling.currentStatus.isConnected, isFalse);

      final stopwatch = Stopwatch()..start();
      await signaling.dispose().timeout(const Duration(seconds: 1));
      await signaling.dispose();
      stopwatch.stop();

      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
      await telemetryDone.future;
      expect(
        () => signaling.connect(
          userId: 'me',
          url: 'ws://127.0.0.1:$port',
          accessToken: 'access',
        ),
        throwsStateError,
      );
    },
  );
}

Future<_NetworkFixture> _openFixture() async {
  final directory = await Directory.systemTemp.createTemp(
    'securechat_network_test_',
  );
  final file = File('${directory.path}/storage.securejson');
  final database = await SecureChatDatabase.open(
    file: file,
    crypto: LocalAeadCryptoService(
      SecretKey(List<int>.generate(32, (index) => index + 11)),
    ),
  );
  return _NetworkFixture(directory, file, database);
}

class _NetworkFixture {
  const _NetworkFixture(this.directory, this.file, this.database);

  final Directory directory;
  final File file;
  final SecureChatDatabase database;

  Future<void> close() async {
    await database.close();
    await directory.delete(recursive: true);
  }
}
