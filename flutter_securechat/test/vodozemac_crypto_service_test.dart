import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/contacts/contact_service.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/crypto/incoming_delivery.dart';
import 'package:flutter_securechat/src/groups/private_group_route.dart';
import 'package:flutter_securechat/src/incoming/incoming_message_handler.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/securechat_crypto_ffi.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_crypto_service.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_protocol_store.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/peer_identity_review_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

/// Iki gercek taraf arasinda uctan uca akisi dogrular: bundle cekme, oturum
/// kurma, direct ve grup mesajlasma, kimlik pinleme ve bozuk oturumdan
/// kurtulma.
void main() {
  final libraryPath = _resolveHostLibrary();
  if (libraryPath == null) {
    test('vodozemac servisi (atlandi: native kutuphane derlenmemis)', () {
      markTestSkipped(
        'Derlemek icin: cd native/securechat_crypto && cargo build --release',
      );
    }, skip: true);
    return;
  }

  late _Party alice;
  late _Party bob;

  setUp(() async {
    final crypto = SecureChatCrypto.open(libraryPath: libraryPath);
    alice = await _Party.create('alice', crypto);
    bob = await _Party.create('bob', crypto);
    // Her taraf digerinin bundle'ini cekebilsin.
    alice.directory['bob'] = bob;
    bob.directory['alice'] = alice;
    addTearDown(() async {
      await alice.dispose();
      await bob.dispose();
    });
  });

  Future<VodozemacCryptoService> otherRuntime() async {
    final masterKey = List<int>.generate(32, (i) => i + alice.id.length);
    final otherDb = await SecureChatDatabase.open(
      file: File('${alice.directoryRef.path}/database.securejson'),
      crypto: LocalAeadCryptoService(SecretKey(masterKey)),
    );
    addTearDown(otherDb.close);
    return VodozemacCryptoService(
      database: otherDb,
      store: VodozemacProtocolStore(
        database: otherDb,
        crypto: SecureChatCrypto.open(libraryPath: libraryPath),
        pickleKey: await VodozemacProtocolStore.derivePickleKey(masterKey),
      ),
      preKeyBundles: _DirectoryBundleProvider(alice.directory),
    );
  }

  test(
    'redelivery after interrupted receive persists one message and then acknowledges',
    () async {
      final signaling = InMemorySignalingService();
      addTearDown(signaling.dispose);
      await signaling.connect(
        userId: 'alice',
        url: 'ws://local',
        accessToken: 'test',
      );
      IncomingMessageHandler listen(
        VodozemacCryptoService crypto, {
        ContactIdentityResolver? resolver,
      }) => IncomingMessageHandler(
        signaling: signaling,
        crypto: crypto,
        database: alice.database,
        session: SessionStore(userId: 'alice', accessToken: 'test'),
        identityResolver: resolver,
        onAsyncFailure: (_, _, _) {},
      )..start();
      final interrupted = listen(
        alice.service,
        resolver: _UnavailableResolver(),
      );
      addTearDown(interrupted.close);
      final signal = EncryptedSignalMessage(
        senderId: 'bob',
        recipientId: 'alice',
        timestamp: DateTime.now(),
        deliveryToken: 'A' * 43,
        envelope: await bob.service.encryptDirect(
          recipientId: 'alice',
          plaintext: 'MSGID:after-restart:private test body',
        ),
      );
      signaling.addIncoming(signal);
      await interrupted.waitForIdle();
      expect(await alice.database.messages.getById('after-restart'), isNull);
      expect(
        signaling.sentMessages.whereType<DeliveryTransportAckSignal>(),
        isEmpty,
      );
      final pending = await alice.database.cryptoState.getByPrefix(
        IncomingDelivery.prefix,
      );
      expect(pending.length, 1);
      expect(pending.values.single.contains('private test body'), isFalse);
      await interrupted.close();

      final resumed = listen(await otherRuntime());
      addTearDown(resumed.close);
      for (var i = 0; i < 2; i++) {
        signaling.addIncoming(signal);
        await resumed.waitForIdle();
      }
      expect(
        (await alice.database.messages.getById('after-restart'))?.content,
        'private test body',
      );
      expect(
        (await alice.database.conversations.getById('bob'))?.unreadCount,
        1,
      );
      expect(
        signaling.sentMessages.whereType<DeliveryTransportAckSignal>().length,
        2,
      );
      expect(
        await alice.database.cryptoState.getByPrefix(IncomingDelivery.prefix),
        isEmpty,
      );
    },
  );

  test(
    'a group envelope delivered before its sender key resumes after restart',
    () async {
      await alice.database.conversations.insert(
        const ConversationEntity(
          id: 'group',
          peerId: 'group',
          peerName: 'Group',
          peerPhone: '',
          isGroup: true,
          groupMembers: 'alice,bob',
        ),
      );
      final distribution = await bob.service.createSenderKeyDistribution(
        groupId: 'group',
        senderId: 'bob',
      );
      final inner = await bob.service.encryptGroup(
        senderId: 'bob',
        groupId: 'group',
        plaintext: 'MSGID:delayed-group:after sender key',
      );
      final signal = EncryptedSignalMessage(
        senderId: 'bob',
        recipientId: 'alice',
        timestamp: DateTime.now(),
        deliveryToken: 'B' * 43,
        envelope: await bob.service.encryptDirect(
          recipientId: 'alice',
          plaintext: encodePrivateGroupRoute(
            groupId: 'group',
            groupEnvelope: inner,
          ),
        ),
      );
      final signaling = InMemorySignalingService();
      addTearDown(signaling.dispose);
      await signaling.connect(
        userId: 'alice',
        url: 'ws://local',
        accessToken: 'test',
      );
      IncomingMessageHandler listen(VodozemacCryptoService service) =>
          IncomingMessageHandler(
            signaling: signaling,
            crypto: service,
            database: alice.database,
            session: SessionStore(userId: 'alice', accessToken: 'test'),
            onAsyncFailure: (_, _, _) {},
          )..start();
      final first = listen(alice.service);
      addTearDown(first.close);
      signaling.addIncoming(signal);
      await first.waitForIdle();
      expect(
        signaling.sentMessages.whereType<DeliveryTransportAckSignal>(),
        isEmpty,
      );
      await first.close();
      final second = listen(await otherRuntime());
      addTearDown(second.close);
      signaling.addIncoming(signal);
      await second.waitForIdle();
      expect(await alice.database.messages.getById('delayed-group'), isNull);
      signaling.addIncoming(
        EncryptedSignalMessage(
          senderId: 'bob',
          recipientId: 'alice',
          timestamp: DateTime.now(),
          deliveryToken: 'D' * 43,
          envelope: await bob.service.encryptDirect(
            recipientId: 'alice',
            plaintext: distribution,
          ),
        ),
      );
      await second.waitForIdle();
      expect(
        (await alice.database.messages.getById('delayed-group'))?.content,
        'after sender key',
      );
      expect(
        signaling.sentMessages.whereType<DeliveryTransportAckSignal>().length,
        2,
      );
      expect(
        await alice.database.cryptoState.getByPrefix(IncomingDelivery.prefix),
        isEmpty,
      );
    },
  );

  test('two receiving engines retain both initial prekey messages', () async {
    final other = await otherRuntime();
    final first = await bob.service.encryptDirect(
      recipientId: 'alice',
      plaintext: 'one',
    );
    final second = await bob.service.encryptDirect(
      recipientId: 'alice',
      plaintext: 'two',
    );
    expect(
      await Future.wait([
        alice.service.decryptDirect(senderId: 'bob', envelope: first),
        other.decryptDirect(senderId: 'bob', envelope: second),
      ]),
      ['one', 'two'],
    );
  });

  test('two receiving engines retain both incoming group indexes', () async {
    final distribution = await bob.service.createSenderKeyDistribution(
      groupId: 'g',
      senderId: 'bob',
    );
    await alice.service.processSenderKeyDistribution(
      senderId: 'bob',
      plaintext: distribution,
    );
    final other = await otherRuntime();
    // Delay index 0 so both later indexes must remain in the out-of-order set.
    await bob.service.encryptGroup(
      senderId: 'bob',
      groupId: 'g',
      plaintext: 'delayed',
    );
    final first = await bob.service.encryptGroup(
      senderId: 'bob',
      groupId: 'g',
      plaintext: 'one',
    );
    final second = await bob.service.encryptGroup(
      senderId: 'bob',
      groupId: 'g',
      plaintext: 'two',
    );
    expect(
      await Future.wait([
        alice.service.decryptGroup(
          senderId: 'bob',
          groupId: 'g',
          envelope: first,
        ),
        other.decryptGroup(senderId: 'bob', groupId: 'g', envelope: second),
      ]),
      ['one', 'two'],
    );
    final row = await alice.database.vodozemacInboundGroupSessions.get(
      'g',
      'bob',
      first.split(':')[3],
    );
    expect(row!.highestMessageIndex, -1);
    expect(row.seenMessageIndexes, containsAll([1, 2]));
  });

  group('direct mesajlar', () {
    test('two runtimes can encrypt on the same established session', () async {
      final first = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'first',
      );
      await bob.service.decryptDirect(senderId: 'alice', envelope: first);
      final reply = await bob.service.encryptDirect(
        recipientId: 'alice',
        plaintext: 'reply',
      );
      await alice.service.decryptDirect(senderId: 'bob', envelope: reply);

      final other = await otherRuntime();
      final encrypted = await Future.wait([
        alice.service.encryptDirect(recipientId: 'bob', plaintext: 'message'),
        other.encryptDirect(recipientId: 'bob', plaintext: 'receipt'),
      ]);
      final decrypted = [
        for (final envelope in encrypted)
          await bob.service.decryptDirect(
            senderId: 'alice',
            envelope: envelope,
          ),
      ];
      expect(decrypted, ['message', 'receipt']);
    });

    test('oturum kurulur ve mesaj iki yonlu tasinir', () async {
      final envelope = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'merhaba bob',
      );

      expect(envelope, startsWith(VodozemacCryptoService.directPrefix));
      expect(
        await bob.service.decryptDirect(senderId: 'alice', envelope: envelope),
        'merhaba bob',
      );

      // Ters yon: Bob cevap verir.
      final reply = await bob.service.encryptDirect(
        recipientId: 'alice',
        plaintext: 'merhaba alice',
      );
      expect(
        await alice.service.decryptDirect(senderId: 'bob', envelope: reply),
        'merhaba alice',
      );
    });

    test('cevap gelene kadar PreKey tipi surer, sonra normale doner', () async {
      // Olm, karsi taraftan BIR MESAJ GELENE kadar PreKey tipi uretmeye
      // devam eder: oturumun kuruldugunu ancak bir cevap kanitlar. Bu
      // protokol davranisi, servisin tekrar teslim mantigini da etkiliyor.
      final first = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'bir',
      );
      await bob.service.decryptDirect(senderId: 'alice', envelope: first);
      final second = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'iki',
      );
      expect(first, startsWith('OLM:v1:0:'));
      expect(second, startsWith('OLM:v1:0:'));

      // Bob cevap verir ve Alice onu cozer: oturum artik onaylandi.
      final reply = await bob.service.encryptDirect(
        recipientId: 'alice',
        plaintext: 'cevap',
      );
      await bob.service.decryptDirect(senderId: 'alice', envelope: second);
      await alice.service.decryptDirect(senderId: 'bob', envelope: reply);

      final third = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'uc',
      );
      expect(third, startsWith('OLM:v1:1:'));
    });

    test('ayni plaintext farkli ciphertext uretir', () async {
      final first = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'ayni',
      );
      final second = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'ayni',
      );

      expect(first, isNot(second));
    });

    test('tekrar teslim edilen cerceve oturumu YOK ETMEZ', () async {
      final first = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'bir',
      );
      await bob.service.decryptDirect(senderId: 'alice', envelope: first);
      final second = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'iki',
      );
      await bob.service.decryptDirect(senderId: 'alice', envelope: second);

      // Ayni cerceve tekrar gelirse cozulemez, ama oturum ayakta kalmali:
      // aksi halde tekrar oynatilan tek bir cerceve oturumu yok etmenin
      // yolu olurdu.
      await expectLater(
        bob.service.decryptDirect(senderId: 'alice', envelope: second),
        throwsA(isA<SecureChatCryptoException>()),
      );
      expect(await bob.store.sessionIdsForPeer('alice'), isNotEmpty);

      // Oturum gercekten calisiyor: yeni mesaj hala cozuluyor.
      final third = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'uc',
      );
      expect(
        await bob.service.decryptDirect(senderId: 'alice', envelope: third),
        'uc',
      );
    });

    // QA 2026-10-13 T16: tek bir bozuk ya da eski cerceve (sunucu tasir)
    // saglam oturumu siliyordu; her yeniden baglantida tekrar teslim edilen
    // eski bir mesaj konusmayi yeniden kopariyordu.
    test('bozuk ciphertext cozulemez ama oturumu silmez', () async {
      final envelope = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'bir',
      );
      await bob.service.decryptDirect(senderId: 'alice', envelope: envelope);
      final next = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'iki',
      );
      // Govdeyi boz: MAC dogrulanmaz.
      final tampered = '${next.substring(0, next.length - 8)}AAAAAAAA';

      await expectLater(
        bob.service.decryptDirect(senderId: 'alice', envelope: tampered),
        throwsA(isA<SignalSessionUnusableException>()),
      );
      expect(await bob.store.sessionIdsForPeer('alice'), isNotEmpty);
      expect(
        await bob.service.decryptDirect(senderId: 'alice', envelope: next),
        'iki',
      );
    });

    test(
      'silinmis eski oturumdan gec gelen mesaj yeni oturumu bozmaz',
      () async {
        final first = await alice.service.encryptDirect(
          recipientId: 'bob',
          plaintext: 'eski-1',
        );
        await bob.service.decryptDirect(senderId: 'alice', envelope: first);
        // Eski oturumla sifrelenmis ama gec teslim edilecek mesaj.
        final late = await alice.service.encryptDirect(
          recipientId: 'bob',
          plaintext: 'eski-2',
        );
        // Iki taraf eski oturumu birakir; Alice yeni oturum kurar.
        await bob.service.resetPeerSession('alice');
        expect(await alice.service.rebuildPeerSession('bob'), isTrue);
        final fresh = await alice.service.encryptDirect(
          recipientId: 'bob',
          plaintext: 'yeni-1',
        );
        expect(
          await bob.service.decryptDirect(senderId: 'alice', envelope: fresh),
          'yeni-1',
        );

        await expectLater(
          bob.service.decryptDirect(senderId: 'alice', envelope: late),
          throwsA(isA<SignalSessionUnusableException>()),
        );

        final after = await alice.service.encryptDirect(
          recipientId: 'bob',
          plaintext: 'yeni-2',
        );
        expect(
          await bob.service.decryptDirect(senderId: 'alice', envelope: after),
          'yeni-2',
        );
      },
    );

    // QA 2026-10-13 T14: oturumu kaybeden taraf, karsi tarafin bir sey
    // yapmasina gerek kalmadan baglantiyi yeni oturumla kendisi onarir.
    test('cozemeyen taraf yeni oturum acinca karsi taraf ona gecer', () async {
      final hello = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'merhaba',
      );
      await bob.service.decryptDirect(senderId: 'alice', envelope: hello);
      final reply = await bob.service.encryptDirect(
        recipientId: 'alice',
        plaintext: 'cevap',
      );
      await alice.service.decryptDirect(senderId: 'bob', envelope: reply);
      // Bob oturumu kaybeder (yeniden kurulum, bozuk durum...).
      await bob.store.deleteSessionsForPeer('alice');
      final lost = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'kayip',
      );
      await expectLater(
        bob.service.decryptDirect(senderId: 'alice', envelope: lost),
        throwsA(isA<SignalSessionUnusableException>()),
      );

      expect(await bob.service.openFreshSession('alice'), isTrue);
      final reset = await bob.service.encryptDirect(
        recipientId: 'alice',
        plaintext: 'sifirla',
      );
      expect(
        await alice.service.decryptDirect(senderId: 'bob', envelope: reset),
        'sifirla',
      );

      final after = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'onarildi',
      );
      expect(
        await bob.service.decryptDirect(senderId: 'alice', envelope: after),
        'onarildi',
      );
    });

    test('yeni oturum acmak var olan oturumlari silmez', () async {
      await alice.service.ensureSession('bob');
      final before = await alice.store.sessionIdsForPeer('bob');
      expect(await alice.service.openFreshSession('bob'), isTrue);
      final after = await alice.store.sessionIdsForPeer('bob');
      expect(after, hasLength(before.length + 1));
      expect(after.skip(1), containsAll(before));
    });

    // macOS 2026-10-15: ayni milisaniyede acilan oturumlar esit damga
    // aliyordu ve taze oturum her zaman en basta degildi. Ayni durum saat
    // geri alindiginda da olur: eski oturumun damgasi "simdi"den buyuk.
    test('taze oturum, damgasi ilerideki oturumlarin da onune gecer', () async {
      await alice.service.ensureSession('bob');
      final [old] = await alice.database.vodozemacSessions.forPeer('bob');
      final ahead = DateTime.now().millisecondsSinceEpoch + 60000;
      await alice.database.vodozemacSessions.upsert(
        old.copyWith(lastUsedAt: ahead),
      );

      for (var round = 0; round < 3; round++) {
        final before = await alice.store.sessionIdsForPeer('bob');
        expect(await alice.service.openFreshSession('bob'), isTrue);
        final after = await alice.store.sessionIdsForPeer('bob');
        expect(after.skip(1), orderedEquals(before), reason: 'tur $round');
      }
    });

    test('desteklenmeyen zarf reddedilir', () {
      expect(
        () => bob.service.decryptDirect(
          senderId: 'alice',
          envelope: 'E2EE:v1:PREKEY:1:AAAA',
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('bundle yoksa oturum kurulamaz ve mesaj gonderilmez', () async {
      expect(await alice.service.ensureSession('kimse'), isFalse);
      await expectLater(
        alice.service.encryptDirect(
          recipientId: 'kimse',
          plaintext: 'gitmemeli',
        ),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('kimlik pinleme', () {
    test('ilk oturumda kimlik pinlenir', () async {
      await alice.service.ensureSession('bob');

      final pinned = await alice.database.identities.get('bob');
      expect(pinned, isNotNull);
      // ed25519 || curve25519 = 64 bayt. Yalniz birini pinlemek digerini
      // degistirilebilir birakirdi.
      expect(pinned!.identityKey, hasLength(64));
      expect(pinned.trustLevel, TrustLevel.trustedUnverified);
    });

    test(
      'dogrulanmis kimlik degisirse oturum kurulmaz — fail closed',
      () async {
        await alice.service.ensureSession('bob');
        // Alice parmak izini bizzat karsilastirip onaylamis.
        final review = await alice.service.reviewPeerIdentity('bob');
        await alice.service.approvePeerIdentity(review);
        // Bob cihaz degistirir: yeni hesap, yeni kimlik.
        await bob.replaceIdentity();

        await expectLater(
          alice.service.rebuildPeerSession('bob'),
          throwsA(isA<PeerIdentityChangedException>()),
        );
        // Uyari, sohbetin DURDUGUNU soylemek zorunda: yalniz "numara degisti"
        // demek kullaniciyi mesajlarin neden gitmedigini bilmeden birakiyordu.
        expect(alice.rotationNotices, ['bob (engelli)']);
      },
    );

    // Eski davranis her kimlik degisiminde fail-closed idi ve cikis yolu
    // yalniz sohbet bilgi ekranindaki onaydi. Kisi telefon degistirdiginde
    // ya da uygulamayi yeniden kurdugunda sohbet kullanici o ekrani
    // bulana kadar KALICI olarak oluyordu (2026-11-04 cihaz testi).
    test(
      'dogrulanmamis kimlik degisimi kabul edilir ama uyari yazilir',
      () async {
        await alice.service.ensureSession('bob');
        final before = await alice.database.identities.get('bob');
        await bob.replaceIdentity();

        expect(await alice.service.rebuildPeerSession('bob'), isTrue);
        expect(alice.rotationNotices, ['bob']);
        final after = await alice.database.identities.get('bob');
        expect(after!.identityKey, isNot(before!.identityKey));
        // Kabul guven DEGIL: pin dogrulanmamis kalir.
        expect(after.trustLevel, TrustLevel.trustedUnverified);
      },
    );

    test('ayar acikken dogrulanmamis kimlik degisimi de engellenir', () async {
      await alice.service.ensureSession('bob');
      alice.requiresIdentityApproval = true;
      await bob.replaceIdentity();

      await expectLater(
        alice.service.rebuildPeerSession('bob'),
        throwsA(isA<PeerIdentityChangedException>()),
      );
    });

    test('yeniden kurulan karsi tarafin mesaji cozulur', () async {
      // Iki yon de kurulu: alice bob'a, bob alice'e yaziyor.
      await alice.service.ensureSession('bob');
      final warmup = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'merhaba',
      );
      await bob.service.decryptDirect(senderId: 'alice', envelope: warmup);

      // Bob uygulamayi yeniden kurar: yeni kimlik, yeni oturum. Alice'in
      // pini eski kimlikte kalir.
      await bob.replaceIdentity();
      await bob.service.openFreshSession('alice');
      final fresh = await bob.service.encryptDirect(
        recipientId: 'alice',
        plaintext: 'yeni cihazdan',
      );

      expect(
        await alice.service.decryptDirect(senderId: 'bob', envelope: fresh),
        'yeni cihazdan',
      );
      expect(alice.rotationNotices, ['bob']);
    });

    test('inceleme ve onay yeni kimligi kabul eder', () async {
      await alice.service.ensureSession('bob');
      await bob.replaceIdentity();

      final review = await alice.service.reviewPeerIdentity('bob');
      expect(review.previousIdentity, isNotNull);
      expect(review.currentIdentity, isNot(review.previousIdentity));

      await alice.service.approvePeerIdentity(review);

      final pinned = await alice.database.identities.get('bob');
      expect(pinned!.trustLevel, TrustLevel.trustedVerified);
      // Onay sonrasi yeni oturum kurulabilir.
      expect(await alice.service.ensureSession('bob'), isTrue);
    });

    test('ayni inceleme iki kez onaylanamaz', () async {
      await alice.service.ensureSession('bob');
      await bob.replaceIdentity();
      final review = await alice.service.reviewPeerIdentity('bob');
      await alice.service.approvePeerIdentity(review);

      await expectLater(
        alice.service.approvePeerIdentity(review),
        throwsA(isA<PeerIdentityReviewStaleException>()),
      );
    });
  });

  group('uzunluk gizleyen dolgu', () {
    test('kisa mesajlar ayni boyutta sifreli metin uretir', () async {
      alice.padsOutgoing = true;
      final short = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'evet',
      );
      final longer = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'aksam yedide kapinin onunde bulusalim, gec kalma',
      );
      expect(longer.length, short.length);
      expect(
        await bob.service.decryptDirect(senderId: 'alice', envelope: short),
        'evet',
      );
      expect(
        await bob.service.decryptDirect(senderId: 'alice', envelope: longer),
        'aksam yedide kapinin onunde bulusalim, gec kalma',
      );
    });

    test('yetenek bildirmeyen aliciya dolgu eklenmez', () async {
      final short = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'evet',
      );
      final longer = await alice.service.encryptDirect(
        recipientId: 'bob',
        plaintext: 'aksam yedide kapinin onunde bulusalim, gec kalma',
      );
      expect(longer.length, greaterThan(short.length));
    });

    test('grup mesaji da dolgulu gider ve acilir', () async {
      alice.padsOutgoing = true;
      final distribution = await alice.service.createSenderKeyDistribution(
        groupId: 'grup-pad',
        senderId: 'alice',
      );
      await bob.service.processSenderKeyDistribution(
        senderId: 'alice',
        plaintext: distribution,
      );
      final a = await alice.service.encryptGroup(
        senderId: 'alice',
        groupId: 'grup-pad',
        plaintext: 'x',
      );
      final b = await alice.service.encryptGroup(
        senderId: 'alice',
        groupId: 'grup-pad',
        plaintext: 'x' * 150,
      );
      expect(a.length, b.length);
      expect(
        await bob.service.decryptGroup(
          senderId: 'alice',
          groupId: 'grup-pad',
          envelope: b,
        ),
        'x' * 150,
      );
    });
  });

  group('grup mesajlari', () {
    test('two runtimes can send to the same group concurrently', () async {
      final distribution = await alice.service.createSenderKeyDistribution(
        groupId: 'group',
        senderId: 'alice',
      );
      await bob.service.processSenderKeyDistribution(
        senderId: 'alice',
        plaintext: distribution,
      );
      final other = await otherRuntime();
      final envelopes = await Future.wait([
        alice.service.encryptGroup(
          senderId: 'alice',
          groupId: 'group',
          plaintext: 'one',
        ),
        other.encryptGroup(
          senderId: 'alice',
          groupId: 'group',
          plaintext: 'two',
        ),
      ]);
      expect(
        [
          for (final envelope in envelopes)
            await bob.service.decryptGroup(
              senderId: 'alice',
              groupId: 'group',
              envelope: envelope,
            ),
        ],
        ['one', 'two'],
      );
    });

    test('dagitim, sifreleme ve cozme', () async {
      final distribution = await alice.service.createSenderKeyDistribution(
        groupId: 'grup-1',
        senderId: 'alice',
      );
      await bob.service.processSenderKeyDistribution(
        senderId: 'alice',
        plaintext: distribution,
      );

      final envelope = await alice.service.encryptGroup(
        senderId: 'alice',
        groupId: 'grup-1',
        plaintext: 'gruba merhaba',
      );

      expect(envelope, startsWith(VodozemacCryptoService.groupPrefix));
      expect(
        await bob.service.decryptGroup(
          senderId: 'alice',
          groupId: 'grup-1',
          envelope: envelope,
        ),
        'gruba merhaba',
      );
    });

    test('zarf grup kimligini acik tasimaz', () async {
      final envelope = await alice.service.encryptGroup(
        senderId: 'alice',
        groupId: 'gizli-grup-kimligi',
        plaintext: 'x',
      );

      expect(envelope, isNot(contains('gizli-grup-kimligi')));
      // Sunucu yalnizca opak yonlendirme jetonunu gorur.
      expect(
        groupRoutingTokenFromEnvelope(envelope),
        await groupRoutingToken('gizli-grup-kimligi'),
      );
    });

    test('dagitim almayan uye cozemez', () async {
      final envelope = await alice.service.encryptGroup(
        senderId: 'alice',
        groupId: 'grup-1',
        plaintext: 'gizli',
      );

      await expectLater(
        bob.service.decryptGroup(
          senderId: 'alice',
          groupId: 'grup-1',
          envelope: envelope,
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('sira disi gelen grup mesajlari kaybolmaz', () async {
      // Eski kontrol "indeks <= gorulen en yuksek" ise reddediyordu: 2'den
      // sonra gelen MESRU 1 replay sayilip sessizce dusuyordu. Offline kuyruk
      // ve es zamanli gonderimde gercek bir mesaj kaybiydi.
      final distribution = await alice.service.createSenderKeyDistribution(
        groupId: 'grup-1',
        senderId: 'alice',
      );
      await bob.service.processSenderKeyDistribution(
        senderId: 'alice',
        plaintext: distribution,
      );
      final envelopes = [
        for (final text in ['sifir', 'bir', 'iki'])
          await alice.service.encryptGroup(
            senderId: 'alice',
            groupId: 'grup-1',
            plaintext: text,
          ),
      ];

      final received = <String>[];
      for (final index in [2, 0, 1]) {
        received.add(
          await bob.service.decryptGroup(
            senderId: 'alice',
            groupId: 'grup-1',
            envelope: envelopes[index],
          ),
        );
      }
      expect(received, ['iki', 'sifir', 'bir']);

      // Sira disi kabul replay korumasini gevsetmez: her biri yalniz bir kez.
      for (final envelope in envelopes) {
        await expectLater(
          bob.service.decryptGroup(
            senderId: 'alice',
            groupId: 'grup-1',
            envelope: envelope,
          ),
          throwsA(isA<StateError>()),
        );
      }
    });

    test('replay reddedilir', () async {
      final distribution = await alice.service.createSenderKeyDistribution(
        groupId: 'grup-1',
        senderId: 'alice',
      );
      await bob.service.processSenderKeyDistribution(
        senderId: 'alice',
        plaintext: distribution,
      );
      final envelope = await alice.service.encryptGroup(
        senderId: 'alice',
        groupId: 'grup-1',
        plaintext: 'bir kez',
      );
      await bob.service.decryptGroup(
        senderId: 'alice',
        groupId: 'grup-1',
        envelope: envelope,
      );

      await expectLater(
        bob.service.decryptGroup(
          senderId: 'alice',
          groupId: 'grup-1',
          envelope: envelope,
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('replay'),
          ),
        ),
      );
    });

    test('sifirlanan oturum sonrasi eski dagitim ise yaramaz', () async {
      final first = await alice.service.createSenderKeyDistribution(
        groupId: 'grup-1',
        senderId: 'alice',
      );
      await bob.service.processSenderKeyDistribution(
        senderId: 'alice',
        plaintext: first,
      );

      // Uye cikarilir: giden oturum atilir, yeni anahtar uretilir.
      await alice.service.resetLocalSenderKey('grup-1', 'alice');
      final envelope = await alice.service.encryptGroup(
        senderId: 'alice',
        groupId: 'grup-1',
        plaintext: 'yeni anahtarla',
      );

      // Eski dagitimi tutan taraf yeni mesaji cozemez.
      await expectLater(
        bob.service.decryptGroup(
          senderId: 'alice',
          groupId: 'grup-1',
          envelope: envelope,
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('yonlendirme jetonu uyusmazsa reddedilir', () async {
      final envelope = await alice.service.encryptGroup(
        senderId: 'alice',
        groupId: 'grup-1',
        plaintext: 'x',
      );

      expect(
        () => bob.service.decryptGroup(
          senderId: 'alice',
          groupId: 'baska-grup',
          envelope: envelope,
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}

/// Kendi veritabani, deposu ve servisi olan bir taraf.
class _Party {
  _Party._({
    required this.id,
    required this.database,
    required this.store,
    required this.directory,
    required this.directoryRef,
  });

  static Future<_Party> create(String id, SecureChatCrypto crypto) async {
    final directory = await Directory.systemTemp.createTemp('vodozemac-$id');
    final masterKey = List<int>.generate(32, (index) => index + id.length);
    final database = await SecureChatDatabase.open(
      file: File('${directory.path}/database.securejson'),
      crypto: LocalAeadCryptoService(SecretKey(masterKey)),
    );
    final store = VodozemacProtocolStore(
      database: database,
      crypto: crypto,
      pickleKey: await VodozemacProtocolStore.derivePickleKey(masterKey),
    );
    final party = _Party._(
      id: id,
      database: database,
      store: store,
      directory: {},
      directoryRef: directory,
    );
    party.service = VodozemacCryptoService(
      database: database,
      store: store,
      preKeyBundles: _DirectoryBundleProvider(party.directory),
      onPeerIdentityRotated: (peerId, {required blocked}) async =>
          party.rotationNotices.add(blocked ? '$peerId (engelli)' : peerId),
      requireIdentityApproval: (_) async => party.requiresIdentityApproval,
      padDirectFor: (_) async => party.padsOutgoing,
      padGroupFor: (_) async => party.padsOutgoing,
    );
    return party;
  }

  final String id;
  final SecureChatDatabase database;
  final VodozemacProtocolStore store;

  /// Bu tarafin bundle cekebilecegi diger taraflar.
  final Map<String, _Party> directory;
  final Directory directoryRef;
  final rotationNotices = <String>[];

  /// "Kimlik degisiminde her zaman engelle" ayari.
  bool requiresIdentityApproval = false;
  late final VodozemacCryptoService service;

  /// Karsi taraf dolgu yetenegi bildirmis gibi davran.
  bool padsOutgoing = false;

  /// Bu tarafin yayinlayacagi bundle: kimlik + taze tek kullanimlik anahtar.
  Future<OlmPreKeyBundle> publishBundle() => store.withAccount((account) {
    final keys = account.identityKeys();
    final oneTime = account.generateOneTimeKeys(1);
    account.markKeysAsPublished();
    return OlmPreKeyBundle(
      identityKey: keys['curve25519']!,
      signingKey: keys['ed25519']!,
      oneTimeKey: oneTime.values.single,
    );
  });

  /// Cihaz degisimini taklit eder: hesap silinir, yeni kimlik dogar.
  Future<void> replaceIdentity() async {
    await database.vodozemacAccount.delete();
    await store.withAccount((account) => account.identityKeys());
  }

  Future<void> dispose() async {
    await database.close();
    await directoryRef.delete(recursive: true);
  }
}

/// Testte sunucu yerine gecen bundle saglayicisi.
class _DirectoryBundleProvider implements OlmPreKeyBundleProvider {
  _DirectoryBundleProvider(this._directory);

  final Map<String, _Party> _directory;

  @override
  Future<OlmPreKeyBundle?> fetch(String recipientId) async =>
      _directory[recipientId]?.publishBundle();
}

String? _resolveHostLibrary() {
  for (final candidate in const [
    'native/securechat_crypto/target/release/libsecurechat_crypto.so',
    'native/securechat_crypto/target/release/libsecurechat_crypto.dylib',
    'native/securechat_crypto/target/debug/libsecurechat_crypto.so',
    'native/securechat_crypto/target/debug/libsecurechat_crypto.dylib',
  ]) {
    if (File(candidate).existsSync()) return File(candidate).absolute.path;
  }
  return null;
}

class _UnavailableResolver extends Fake implements ContactIdentityResolver {
  @override
  Future<ContactIdentity> resolve(String userId) =>
      throw StateError('local read interrupted');
}
