import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/crypto/vodozemac/vodozemac_migration.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/vodozemac_test_crypto.dart';

/// SUR-07: Şifreleme geçişi ortasında süreç duruyor.
/// Beklenen: Yeniden açılışta geçiş tamamlanır, hesap anahtarı tek kalır.
void main() {
  final libraryPath = resolveVodozemacLibrary();

  test(
    'SUR-07: interrupted migration finishes on restart and preserves a single Olm account identity',
    () async {
      if (libraryPath == null) {
        fail('Vodozemac native library not built');
      }
      final root = await Directory.systemTemp.createTemp('sur_07_migration_');
      addTearDown(() => root.delete(recursive: true));

      final masterKey = List<int>.generate(32, (i) => i + 61);
      final storageCrypto = LocalAeadCryptoService(SecretKey(masterKey));
      final dbFile = File('${root.path}/securechat.db');

      // --- 1. Surec: Eski libsignal verisi + sohbet verisi varken gecis yarida kesilir.
      // `clearCryptoProtocolState` calisip `markDone` yazilmadan once (veya kismi temizlikte)
      // surec durmus gibi simule edilir.
      var db = await SecureChatDatabase.open(
        file: dbFile,
        crypto: storageCrypto,
      );
      await db.conversations.insert(
        const ConversationEntity(
          id: 'alice',
          peerId: 'alice',
          peerName: 'Alice',
          peerPhone: '+90500',
        ),
      );
      await db.messages.insert(
        const MessageEntity(
          id: 'm1',
          conversationId: 'alice',
          senderId: 'alice',
          content: 'Eski sohbet mesaji',
          contentType: StorageMessageContentType.text,
          timestamp: 1000,
          status: StorageMessageStatus.read,
          isOutgoing: false,
        ),
      );
      await db.identities.insert(
        const IdentityEntity(
          addressName: 'alice',
          identityKey: [1, 2, 3],
          trustLevel: TrustLevel.trustedUnverified,
        ),
      );
      await db.preKeys.insert(const PreKeyEntity(id: 1, record: [4, 5, 6]));
      await db.sessions.insert(
        const SessionEntity(id: 'alice:1', record: [7, 8, 9]),
      );
      await db.cryptoState.put('local_identity_key_pair_v1', 'legacy-blob');

      // Kesinti noktasi A: temizlik basladi (sadece bir tablo silindi), isaret yazilmadan surec durdu.
      await db.preKeys.delete(1);
      expect(await VodozemacMigration(db).isPending(), isTrue);
      await db.close();

      // --- 2. Surec (yeniden acilis): gecis tamamlanir ve Olm hesap anahtari olusturulur.
      db = await SecureChatDatabase.open(file: dbFile, crypto: storageCrypto);
      expect(await VodozemacMigration(db).runIfNeeded(), isTrue);
      expect(await VodozemacMigration(db).isPending(), isFalse);
      expect(await db.identities.get('alice'), isNull);
      expect(await db.sessions.get('alice:1'), isNull);
      expect(await db.cryptoState.get('local_identity_key_pair_v1'), isNull);
      expect((await db.messages.getById('m1'))?.content, 'Eski sohbet mesaji');

      final store1 = await openTestVodozemacStore(db, masterKey, libraryPath);
      final identityAfterFirstBoot = await store1.withAccount(
        (account) => Map<String, String>.from(account.identityKeys()),
      );

      // Kesinti noktasi B: Olm hesabi yazildiktan sonra isaret eksik kalsaydi bile
      // (ornegin bir onceki acilista yazilamadiysa), yeniden acilista mevcut Olm
      // hesabi SILINMEMELI ve ayni tek kimlik korunmali.
      await db.cryptoState.delete(VodozemacMigration.markerKey);
      await db.close();

      // --- 3. Surec (tekrar acilis): isaret eksik ama Olm hesabi zaten var.
      db = await SecureChatDatabase.open(file: dbFile, crypto: storageCrypto);
      addTearDown(db.close);
      expect(await VodozemacMigration(db).isPending(), isTrue);
      expect(await VodozemacMigration(db).runIfNeeded(), isFalse);
      expect(await VodozemacMigration(db).isPending(), isFalse);

      final store2 = await openTestVodozemacStore(db, masterKey, libraryPath);
      final identityAfterSecondBoot = await store2.readAccount(
        (account) async => Map<String, String>.from(account.identityKeys()),
      );

      expect(identityAfterSecondBoot, identityAfterFirstBoot);
      expect((await db.messages.getById('m1'))?.content, 'Eski sohbet mesaji');
    },
  );
}
