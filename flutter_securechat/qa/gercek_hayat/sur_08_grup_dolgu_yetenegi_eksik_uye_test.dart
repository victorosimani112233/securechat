import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/crypto/plaintext_padding.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_crypto_service.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_protocol_store.dart';
import 'package:flutter_securechat/src/media/peer_capabilities.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/vodozemac_test_crypto.dart';

/// SUR-08: Grupta bir üye dolgu yeteneği (`pad-v1`) bildirmemiş.
/// Beklenen: Mesaj dolgusuz gider, tüm üyeler okur.
void main() {
  final libraryPath = resolveVodozemacLibrary();

  test(
    'SUR-08: group message omits padding when one member lacks pad-v1 and all members read exact plaintext',
    () async {
      if (libraryPath == null) {
        fail('Vodozemac native library not built');
      }
      final root = await Directory.systemTemp.createTemp('sur_08_group_pad_');
      addTearDown(() => root.delete(recursive: true));

      final directory = OlmBundleDirectory();
      Future<
        ({
          SecureChatDatabase db,
          VodozemacProtocolStore store,
          VodozemacCryptoService crypto,
          PeerCapabilities caps,
        })
      >
      openMember(String id, int seed) async {
        final key = List<int>.generate(32, (i) => i + seed);
        final db = await SecureChatDatabase.open(
          file: File('${root.path}/$id.db'),
          crypto: LocalAeadCryptoService(SecretKey(key)),
        );
        addTearDown(db.close);
        final store = await openTestVodozemacStore(db, key, libraryPath);
        directory.register(id, store);
        final policies = paddingPolicies(db, () => id);
        final crypto = VodozemacCryptoService(
          database: db,
          store: store,
          preKeyBundles: directory,
          padDirectFor: policies.direct,
          padGroupFor: policies.group,
        );
        return (
          db: db,
          store: store,
          crypto: crypto,
          caps: PeerCapabilities(db.cryptoState),
        );
      }

      final alice = await openMember('alice', 11);
      final bob = await openMember('bob', 41);
      final carol = await openMember('carol', 71);

      const groupId = 'group-sur-08';
      const groupRow = ConversationEntity(
        id: groupId,
        peerId: groupId,
        peerName: 'Karisik Surum Grubu',
        peerPhone: '',
        isGroup: true,
        groupMembers: 'alice,bob,carol',
      );
      await alice.db.conversations.insert(groupRow);
      await bob.db.conversations.insert(groupRow);
      await carol.db.conversations.insert(groupRow);

      // Bob yeni surum (`pad-v1` bildirdi), Carol eski surum (bildirmedi).
      await alice.caps.record('bob', localPeerCapabilities);

      // Gonderen anahtari her iki uyeye dagitilir.
      final skdm = await alice.crypto.createSenderKeyDistribution(
        groupId: groupId,
        senderId: 'alice',
      );
      await bob.crypto.processSenderKeyDistribution(
        senderId: 'alice',
        plaintext: skdm,
      );
      await carol.crypto.processSenderKeyDistribution(
        senderId: 'alice',
        plaintext: skdm,
      );

      const text = 'evet';
      final envelope = await alice.crypto.encryptGroup(
        senderId: 'alice',
        groupId: groupId,
        plaintext: text,
      );

      // 1) Yeni surum Bob normal decryptGroup ile okur.
      final bobPlain = await bob.crypto.decryptGroup(
        senderId: 'alice',
        groupId: groupId,
        envelope: envelope,
      );
      expect(bobPlain, text);

      // 2) Eski surum Carol dolgu sokucu (`unpadPlaintext`) olmadan ham Megolm
      // duz metnini okur: `\u0000P1:` basligi ya da NUL dolgu OLMAMALI.
      final parts = envelope.substring(VodozemacCryptoService.groupPrefix.length).split(':');
      final carolRawBytes = await carol.store.decryptGroupMessage(
        groupId: groupId,
        senderId: 'alice',
        sessionId: parts[1],
        message: parts[2],
      );
      final carolRawText = utf8.decode(carolRawBytes);
      expect(
        carolRawText,
        text,
        reason: 'Eski surum uye dolgusuz tam duz metni gormeli',
      );
      expect(carolRawText.contains('\u0000'), isFalse);

      // 3) Kontrol: Carol da `pad-v1` bildirince artik dolgu devreye girer.
      await alice.caps.record('carol', localPeerCapabilities);
      final paddedEnvelope = await alice.crypto.encryptGroup(
        senderId: 'alice',
        groupId: groupId,
        plaintext: text,
      );
      final paddedParts = paddedEnvelope
          .substring(VodozemacCryptoService.groupPrefix.length)
          .split(':');
      final paddedRaw = utf8.decode(
        await carol.store.decryptGroupMessage(
          groupId: groupId,
          senderId: 'alice',
          sessionId: paddedParts[1],
          message: paddedParts[2],
        ),
      );
      expect(paddedRaw.startsWith('\u0000P1:'), isTrue);
      expect(unpadPlaintext(paddedRaw), text);
    },
  );
}
