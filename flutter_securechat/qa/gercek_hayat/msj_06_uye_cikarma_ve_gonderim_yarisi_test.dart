import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_crypto_service.dart';
import 'package:flutter_securechat/src/domain/send_message_use_case.dart';
import 'package:flutter_securechat/src/groups/group_management_service.dart';
import 'package:flutter_securechat/src/groups/private_group_route.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/vodozemac_test_crypto.dart';

/// Ilk grup mesajinin kontrol cercevesi gonderilirken (ag gecikmesi sirasinda)
/// eszamanli uye cikarma isleminin araya girmesini deterministik bicimde
/// koordine eden bellek ici sinyal kanali.
class _CoordinatedSignaling extends InMemorySignalingService {
  Completer<void>? firstSendEntered;
  Completer<void>? resumeFirstSend;
  bool _intercepted = false;

  @override
  Future<bool> send(SignalMessage message) async {
    if (!_intercepted && firstSendEntered != null && resumeFirstSend != null) {
      _intercepted = true;
      firstSendEntered!.complete();
      await resumeFirstSend!.future;
    }
    return super.send(message);
  }
}

void main() {
  final libraryPath = resolveVodozemacLibrary();

  test(
    'uye cikarma ile gonderim ayni anda calistiginda cikarilan uye sonraki mesaji okuyamaz',
    () async {
      expect(
        libraryPath,
        isNotNull,
        reason: 'Vodozemac native kutuphanesi derlenmis olmali',
      );
      final dir = await Directory.systemTemp.createTemp('msj06_');
      addTearDown(() => dir.delete(recursive: true));

      final bundleDirectory = OlmBundleDirectory();

      Future<({
        SecureChatDatabase db,
        VodozemacCryptoService crypto,
      })> createParty(String userId, int seed) async {
        final key = List<int>.generate(32, (i) => i + seed);
        final db = await SecureChatDatabase.open(
          file: File('${dir.path}/$userId.db'),
          crypto: LocalAeadCryptoService(SecretKey(key)),
        );
        addTearDown(db.close);
        final store = await openTestVodozemacStore(db, key, libraryPath!);
        bundleDirectory.register(userId, store);
        final crypto = VodozemacCryptoService(
          database: db,
          store: store,
          preKeyBundles: bundleDirectory,
        );
        return (db: db, crypto: crypto);
      }

      final admin = await createParty('admin', 11);
      final bob = await createParty('bob', 31);
      final eve = await createParty('eve', 51);

      const groupId = 'grp-msj06';
      await admin.db.conversations.insert(
        const ConversationEntity(
          id: groupId,
          peerId: groupId,
          peerName: 'Gizli Ekip',
          peerPhone: '',
          isGroup: true,
          groupMembers: 'admin,bob,eve',
          groupAdmins: 'admin',
        ),
      );

      final signaling = _CoordinatedSignaling();
      addTearDown(signaling.dispose);
      await signaling.connect(
        userId: 'admin',
        url: 'ws://local.invalid',
        accessToken: 'test',
      );
      final session = SessionStore(userId: 'admin', accessToken: 'test');

      final sendUseCase = SendMessageUseCase(
        database: admin.db,
        signaling: signaling,
        session: session,
        crypto: admin.crypto,
      );
      final groupManagement = GroupManagementService(
        database: admin.db,
        session: session,
        signaling: signaling,
        crypto: admin.crypto,
      );

      // Once normal bir grup mesaji gonderilsin ki ilk Megolm oturumu kurulmus olsun.
      final initialOutcome = await sendUseCase(
        const SendMessageRequest(
          conversationId: groupId,
          content: 'baslangic mesaji',
        ),
      );
      expect(initialOutcome, SendMessageOutcome.sent);

      // Eve ilk dagitimi isler.
      var initialDistributionsForEve = 0;
      for (final msg
          in signaling.sentMessages.whereType<EncryptedSignalMessage>()) {
        if (msg.recipientId != 'eve') continue;
        final plain = await eve.crypto.decryptDirect(
          senderId: 'admin',
          envelope: msg.envelope,
        );
        if (plain.startsWith(VodozemacCryptoService.distributionPrefix)) {
          await eve.crypto.processSenderKeyDistribution(
            senderId: 'admin',
            plaintext: plain,
          );
          initialDistributionsForEve++;
        }
      }
      expect(initialDistributionsForEve, 1);
      final beforeRaceCount = signaling.sentMessages.length;

      // Simdi gonderim ile uye cikarma ayni anda baslatilir:
      // 1) Gonderim uye listesini okuduktan sonra ilk kontrol paketinde bekler,
      // 2) Bu esnada removeMember('eve') calisip uyeyi cikarir ve anahtari sifirlar,
      // 3) Gonderim devam edip tamamlanir.
      signaling.firstSendEntered = Completer<void>();
      signaling.resumeFirstSend = Completer<void>();

      final inFlightSend = sendUseCase(
        const SendMessageRequest(
          conversationId: groupId,
          content: 'yaris sirasindaki mesaj',
        ),
      );
      await signaling.firstSendEntered!.future;

      await groupManagement.removeMember(groupId, 'eve');
      signaling.resumeFirstSend!.complete();
      await inFlightSend;

      // Yari sira gonderiminden Eve'e giden her cerceveyi Eve isler
      // (ornegin saldirgan cikarilmadan hemen once veya yaris sirasinda gelen
      // her paketi dinliyor).
      final duringRaceSignals = signaling.sentMessages
          .skip(beforeRaceCount)
          .whereType<EncryptedSignalMessage>()
          .toList();
      for (final msg in duringRaceSignals) {
        if (msg.recipientId != 'eve') continue;
        final plain = await eve.crypto.decryptDirect(
          senderId: 'admin',
          envelope: msg.envelope,
        );
        if (plain.startsWith(VodozemacCryptoService.distributionPrefix)) {
          await eve.crypto.processSenderKeyDistribution(
            senderId: 'admin',
            plaintext: plain,
          );
        }
      }

      // Artik Eve gruptan tamamen cikarilmis durumda.
      final updatedGroup = await admin.db.conversations.getById(groupId);
      expect(updatedGroup!.groupMembers!.split(','), isNot(contains('eve')));

      final beforeAfterMessageCount = signaling.sentMessages.length;

      // Yonetici Eve cikarildiktan SONRA yeni bir grup mesaji gonderir.
      final afterOutcome = await sendUseCase(
        const SendMessageRequest(
          conversationId: groupId,
          content: 'cikarilma sonrasi gizli mesaj',
        ),
      );
      expect(afterOutcome, SendMessageOutcome.sent);

      // Bob'a giden sonraki mesajin icindeki grup zarfi (Megolm ciphertext)
      // ele gecirilse dahi cikarilan Eve bunu cozememeli!
      final afterSignals = signaling.sentMessages
          .skip(beforeAfterMessageCount)
          .whereType<EncryptedSignalMessage>()
          .toList();

      // Eve'e bu sonraki mesaj icin hic cerceve gitmemeli.
      expect(
        afterSignals.where((m) => m.recipientId == 'eve'),
        isEmpty,
      );

      String? postRemovalGroupEnvelope;
      for (final msg in afterSignals.where((m) => m.recipientId == 'bob')) {
        final plain = await bob.crypto.decryptDirect(
          senderId: 'admin',
          envelope: msg.envelope,
        );
        if (plain.startsWith(VodozemacCryptoService.distributionPrefix)) {
          await bob.crypto.processSenderKeyDistribution(
            senderId: 'admin',
            plaintext: plain,
          );
        } else if (isPrivateGroupRoute(plain)) {
          final route = await decodePrivateGroupRoute(plain);
          postRemovalGroupEnvelope = route.groupEnvelope;
        }
      }
      expect(postRemovalGroupEnvelope, isNotNull);
      // Kalan uye Bob bu mesaji okuyabilmeli (saglama).
      final bobDecrypted = await bob.crypto.decryptGroup(
        senderId: 'admin',
        groupId: groupId,
        envelope: postRemovalGroupEnvelope!,
      );
      expect(bobDecrypted, contains('cikarilma sonrasi gizli mesaj'));

      // Beklenen: cikarilan Eve sonraki grup mesajini OKUYAMAZ.
      await expectLater(
        () => eve.crypto.decryptGroup(
          senderId: 'admin',
          groupId: groupId,
          envelope: postRemovalGroupEnvelope!,
        ),
        throwsA(anything),
        reason:
            'Uye cikarma ile gonderim yaristiginda cikarilan uye yeni grup anahtarini alip sonraki mesaji cozememeli',
      );
    },
  );
}
