import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../../storage/secure_chat_database.dart';
import '../../storage/storage_entities.dart';
import 'group_replay_window.dart';
import '../incoming_delivery.dart';
import 'securechat_crypto_ffi.dart';

/// vodozemac durumunu sifreli yerel veritabaninda tutar.
///
/// NEDEN KAPANIS TABANLI API: vodozemac'ta hem anahtar uretimi hem her
/// `encrypt`/`decrypt` cagrisi durumu ILERLETIR ve degisen durum pickle'a
/// yazilmazsa kaybolur. Kaybin sonuclari sessiz ve yikicidir: sunucuya
/// yuklenen tek kullanimlik anahtarin yerel karsiligi olmaz, ya da ayni
/// mesaj anahtari ikinci kez kullanilir.
///
/// libsignal bu sorumlulugu store callback'leriyle kendisi tasiyordu.
/// Burada cagirana birakilsa "pickle'lamayi unutma" yazili bir kural olurdu;
/// bunun yerine [withAccount] ve [withSession] islem bittiginde yeniden
/// pickle'lamayi KENDISI yapar. Cagiran unutamaz.
class VodozemacProtocolStore {
  VodozemacProtocolStore({
    required SecureChatDatabase database,
    required SecureChatCrypto crypto,
    required Uint8List pickleKey,
  }) : _database = database,
       _crypto = crypto,
       _pickleKey = pickleKey {
    if (pickleKey.length != 32) {
      throw ArgumentError.value(
        pickleKey.length,
        'pickleKey',
        'pickle anahtari tam 32 bayt olmali',
      );
    }
  }

  final SecureChatDatabase _database;
  final SecureChatCrypto _crypto;
  final Uint8List _pickleKey;

  /// Pickle anahtarini cihaz master key'inden AMAC AYRIMIYLA turetir.
  ///
  /// Depolama anahtarinin kendisi kullanilmaz: ayni anahtari iki farkli amac
  /// icin kullanmak, birinin sizmasini digerinin de sizmasi yapar. Sunucu
  /// tarafindaki `PRIVACY_INDEX_KEY` / `OFFLINE_QUEUE_ENCRYPTION_KEY`
  /// ayrimiyla ayni gerekce.
  static Future<Uint8List> derivePickleKey(List<int> masterKey) async {
    final derived = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: SecretKey(masterKey),
      info: utf8.encode('securechat/vodozemac-pickle/v1'),
      nonce: const <int>[],
    );
    return Uint8List.fromList(await derived.extractBytes());
  }

  /// Hesap var mi. Yoksa [withAccount] ilk cagrida olusturur.
  Future<bool> hasAccount() => _database.vodozemacAccount.exists();

  /// Hesabi acar, [action]'i kosar, SONRA yeniden pickle'layip saklar.
  ///
  /// Hesap yoksa olusturulur. [action] firlatirsa durum YAZILMAZ: yarim
  /// kalmis bir anahtar uretimi diske gecmez.
  Future<T> withAccount<T>(T Function(OlmAccount account) action) =>
      _database.writeProtocol((tx) => updateAccount(tx, action));

  T updateAccount<T>(ProtocolWrite tx, T Function(OlmAccount account) action) {
    final row = tx.account;
    final account = row == null
        ? _crypto.createAccount()
        : _crypto.accountFromPickle(row.pickle, _pickleKey);
    try {
      final result = action(account);
      if (result is Future)
        throw StateError('Olm mutations must be synchronous');
      final pickle = account.pickle(_pickleKey);
      tx.saveAccount(
        row?.withPickle(pickle) ?? VodozemacAccountEntity(pickle: pickle),
      );
      return result;
    } finally {
      account.dispose();
    }
  }

  void saveSession(ProtocolWrite tx, String peer, OlmSession session) =>
      tx.saveSession(peer, session.sessionId, session.pickle(_pickleKey));

  /// Hesabi yalniz OKUR; durum degismediginden yeniden pickle'lanmaz.
  ///
  /// Anahtar ureten veya tuketen bir cagri icin bunu KULLANMA: uretilen
  /// anahtarlar kaybolur. Sadece identity anahtari, sayac okuma ve imza
  /// gibi durumu degistirmeyen islemler icindir.
  Future<T> readAccount<T>(
    Future<T> Function(OlmAccount account) action,
  ) async {
    final pickle = await _database.vodozemacAccount.readPickle();
    if (pickle == null) {
      throw StateError('vodozemac hesabi henuz olusturulmadi');
    }
    final account = _crypto.accountFromPickle(pickle, _pickleKey);
    try {
      return await action(account);
    } finally {
      account.dispose();
    }
  }

  /// Hesabin Ed25519 imzalama acik anahtari (base64, ham 32 bayt), ya da
  /// hesap yoksa null.
  ///
  /// Hesap kurtarma kimligi ARTIK bu anahtar: sunucu `users.signing_public_key`
  /// olarak pinler ve kurtarma kanitini bu anahtarla dogrular. Mesaj kriptosu
  /// zaten ayni Olm hesabini kullandigi icin kurtarma icin ayri bir kimlik
  /// uretilmez. Durum degismez, bu yuzden [readAccount].
  ///
  /// KANONIK dolgulu base64 doner. vodozemac dolgusuz uretir; sunucu ise
  /// `b64(key)` (dolgulu) ile karsilastirir ve kurtarma imzasinin preimage'i
  /// bu metni icerir. Bicim tek yerde, burada sabitlenir.
  Future<String?> recoverySigningPublicKey() async {
    if (!await hasAccount()) return null;
    return readAccount(
      (account) async => base64Encode(
        base64Decode(base64.normalize(account.identityKeys()['ed25519']!)),
      ),
    );
  }

  /// Kurtarma kanitini hesabin Ed25519 anahtariyla imzalar.
  ///
  /// vodozemac standart Ed25519 uretir; sunucu JDK Ed25519 ile dogrular.
  /// Cikti KANONIK dolgulu base64: vodozemac dolgusuz verir, sunucu testi ise
  /// JDK'nin dolgulu ciktisini sinar. Sunucuya giden bicim sinanan bicimle
  /// ayni olsun. Imzalama durumu ilerletmez, bu yuzden [readAccount].
  Future<String> signRecoveryProof(String message) => readAccount(
    (account) async => base64Encode(
      base64Decode(base64.normalize(account.sign(utf8.encode(message)))),
    ),
  );

  /// Devam eden kurtarma kaydi (sifreli yerel JSON). Depolama saf
  /// `cryptoState` slotu; libsignal store'daki eski karsiliginla AYNI anahtar,
  /// boylece kurtarma istemci kriptosundan bagimsiz tutulur.
  static const recoveryPendingKey = 'account_recovery_pending_v1';

  Future<String?> readPendingRecovery() =>
      _database.cryptoState.get(recoveryPendingKey);

  Future<void> writePendingRecovery(String record) =>
      _database.cryptoState.put(recoveryPendingKey, record);

  Future<void> clearPendingRecovery() =>
      _database.cryptoState.delete(recoveryPendingKey);

  /// Bir peer icin kayitli oturumlari en son kullanilandan baslayarak doner.
  ///
  /// Olm ayni peer icin birden fazla oturuma izin verir; karsi taraf eski bir
  /// prekey ile yeni bir oturum baslatabilir. Cozme denemesi bu sirayla
  /// yapilmali.
  Future<List<String>> sessionIdsForPeer(String peerId) async {
    final sessions = await _database.vodozemacSessions.forPeer(peerId);
    return sessions.map((session) => session.sessionId).toList(growable: false);
  }

  /// Oturumu acar, [action]'i kosar, SONRA yeniden pickle'layip saklar.
  ///
  /// Ratchet'i ilerleten her islem bundan gecmeli. [action] firlatirsa durum
  /// yazilmaz; basarisiz bir cozme denemesi ratchet'i tuketmis gibi
  /// kaydedilmez.
  Future<T> withSession<T>(
    String peerId,
    String sessionId,
    T Function(OlmSession session) action,
  ) async {
    late T result;
    // The foreground and background runtimes have separate in-memory locks.
    // Both must advance the ratchet under the same database transaction.
    await _database.vodozemacSessions.updatePickle(peerId, sessionId, (pickle) {
      final session = _crypto.sessionFromPickle(pickle, _pickleKey);
      try {
        result = action(session);
        if (result is Future)
          throw StateError('Olm session actions must be synchronous');
        return session.pickle(_pickleKey);
      } finally {
        session.dispose();
      }
    });
    return result;
  }

  Future<Uint8List> decryptWithSession(
    String peer,
    String id,
    OlmEnvelope message,
    IncomingDelivery? delivery,
  ) => decryptIncoming(delivery, group: false, (tx) {
    return decryptStored(tx, peer, id, message);
  });

  Uint8List decryptStored(
    ProtocolWrite tx,
    String peer,
    String id,
    OlmEnvelope message,
  ) {
    final saved = tx.session(peer, id);
    if (saved == null) throw StateError('Olm session not found');
    final session = _crypto.sessionFromPickle(saved.pickle, _pickleKey);
    try {
      final bytes = session.decrypt(message);
      saveSession(tx, peer, session);
      return bytes;
    } finally {
      session.dispose();
    }
  }

  Future<Uint8List> decryptIncoming(
    IncomingDelivery? delivery,
    List<int> Function(ProtocolWrite) decrypt, {
    required bool group,
  }) => _database.writeProtocol(
    (tx) => Uint8List.fromList(
      delivery == null
          ? decrypt(tx)
          : delivery.resume(tx, _pickleKey, group, () => decrypt(tx)),
    ),
  );

  /// Yeni kurulmus bir oturumu saklar. Oturum cagirana ait kalir.
  Future<void> persistNewSession(String peerId, OlmSession session) => _database
      .vodozemacSessions
      .saveNew(peerId, session.sessionId, session.pickle(_pickleKey));

  /// Bir peer ile butun oturumlari siler. Kimlik degisiminde kullanilir.
  Future<void> deleteSessionsForPeer(String peerId) =>
      _database.vodozemacSessions.deleteForPeer(peerId);

  // -------------------------------------------------------------------------
  // Megolm — grup oturumlari
  // -------------------------------------------------------------------------

  /// Grup icin giden oturumu acar, [action]'i kosar, SONRA yeniden
  /// pickle'layip saklar. Oturum yoksa olusturulur.
  ///
  /// Her `encrypt` mesaj indeksini ilerletir ve yazilmazsa ayni indeks tekrar
  /// kullanilir; o yuzden kaydetme burada, cagirana birakilmadan yapilir.
  Future<T> withGroupSession<T>(
    String groupId,
    T Function(MegolmGroupSession session) action,
  ) async {
    late T result;
    await _database.vodozemacGroupSessions.update(groupId, (pickle) {
      final session = pickle == null
          ? _crypto.createGroupSession()
          : _crypto.groupSessionFromPickle(pickle, _pickleKey);
      try {
        result = action(session);
        if (result is Future)
          throw StateError('Megolm session actions must be synchronous');
        return VodozemacGroupSessionEntity(
          groupId: groupId,
          sessionId: session.sessionId,
          pickle: session.pickle(_pickleKey),
        );
      } finally {
        session.dispose();
      }
    });
    return result;
  }

  /// Grubun giden oturumunu siler; sonraki [withGroupSession] yenisini kurar.
  /// Uye cikarmada kullanilir: ayrilan uye yeni mesajlari cozememeli.
  Future<void> resetGroupSession(String groupId) =>
      _database.vodozemacGroupSessions.delete(groupId);

  /// Bir gonderenden gelen oturum anahtarini kaydeder.
  ///
  /// libsignal'daki `processSenderKeyDistribution` karsiligi.
  Future<void> acceptGroupSessionKey({
    required String groupId,
    required String senderId,
    required String sessionKey,
  }) async {
    final session = _crypto.inboundGroupSession(sessionKey);
    try {
      await _database.writeProtocol((tx) {
        if (tx.inboundGroup(groupId, senderId, session.sessionId) != null)
          return;
        tx.saveInboundGroup(
          VodozemacInboundGroupSessionEntity(
            groupId: groupId,
            senderId: senderId,
            sessionId: session.sessionId,
            pickle: session.pickle(_pickleKey),
            highestMessageIndex: -1,
          ),
        );
      });
    } finally {
      session.dispose();
    }
  }

  /// Grup mesajini cozer ve REPLAY'i reddeder.
  ///
  /// Megolm bir oturumda her plaintext'i tek bir indeksle sifreler, yani ayni
  /// indeksin ikinci kez gorulmesi tekrar oynatmadir. vodozemac bunu kendisi
  /// takip etmiyor; pencere ([GroupReplayWindow]) saklanir ve burada kontrol
  /// edilir. Sira disi gelen MESRU mesajlar kabul edilir. Kontrolu cagirana
  /// birakmak, unutuldugunda sessizce replay'e acik bir sistem verirdi.
  ///
  /// @throws StateError oturum bilinmiyorsa veya mesaj replay ise.
  Future<Uint8List> decryptGroupMessage({
    required String groupId,
    required String senderId,
    required String sessionId,
    required String message,
    IncomingDelivery? delivery,
  }) async {
    return decryptIncoming(delivery, group: true, (tx) {
      final stored = tx.inboundGroup(groupId, senderId, sessionId);
      if (stored == null) {
        throw MissingInboundGroupSession();
      }
      final session = _crypto.inboundGroupSessionFromPickle(
        stored.pickle,
        _pickleKey,
      );
      try {
        final decrypted = session.decrypt(message);
        final window = GroupReplayWindow(
          watermark: stored.highestMessageIndex,
          seen: stored.seenMessageIndexes,
        );
        if (window.isReplay(decrypted.messageIndex)) {
          throw StateError(
            'replay reddedildi: indeks ${decrypted.messageIndex}, '
            'filigran ${stored.highestMessageIndex}',
          );
        }
        final next = window.accept(decrypted.messageIndex);
        tx.saveInboundGroup(
          stored.copyWith(
            pickle: session.pickle(_pickleKey),
            highestMessageIndex: next.watermark,
            seenMessageIndexes: next.seen,
          ),
        );
        return decrypted.plaintext;
      } finally {
        session.dispose();
      }
    });
  }

  /// Bir grubun butun gelen oturumlarini siler.
  Future<void> deleteGroupSessions(String groupId) async {
    await _database.vodozemacGroupSessions.delete(groupId);
    await _database.vodozemacInboundGroupSessions.deleteForGroup(groupId);
  }
}
