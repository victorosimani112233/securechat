import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Karsi tarafla kurulmus Signal oturumu artik kullanilamaz durumda.
///
/// Pratikte en sik sebep, karsi tarafin uygulamayi silip yeniden kurmasi:
/// yeni kimlik anahtariyla birlikte bizim sakladigimiz ratchet durumu olur.
/// Bu tip firlatildiginda cagiran taraf oturumu sifirlayip X3DH'i tazelemeli;
/// aksi halde o sohbet kalici olarak sessizce olur.
class SignalSessionUnusableException implements Exception {
  const SignalSessionUnusableException({
    required this.peerId,
    required this.cause,
  });

  final String peerId;
  final Object cause;

  @override
  String toString() =>
      'SignalSessionUnusableException(peer hash gizli, cause: '
      '${cause.runtimeType})';
}

/// Bozuk peer oturumunu atip yeniden kurabilen kripto servisleri.
///
/// Ayri bir arayuz cunku yalniz gercek Signal Protocol implementasyonu bunu
/// saglayabilir; yerel test/AEAD servisleri oturum durumu tutmaz.
abstract interface class PeerSessionRecovery {
  /// Peer ile olan tum oturum durumunu siler. Sonraki gonderim yeni bir
  /// prekey bundle cekip X3DH'i bastan kurar.
  Future<void> resetPeerSession(String peerId);

  /// Oturumu atip hemen yeniden kurar. Karsi tarafin kimligi degismisse
  /// yeniden kurma fail-closed olur; yeni kimlik kullanici onayi veya
  /// key-transparency kaniti olmadan kabul edilmez.
  Future<bool> rebuildPeerSession(String peerId);

  /// Var olan oturumlari SILMEDEN yeni bir giden oturum kurar; sonraki
  /// gonderim bu oturumla PreKey mesaji olarak gider. Karsi taraf bu mesaji
  /// cozunce ayni oturumu en yeni sayar ve cevaplarini onunla sifreler.
  /// Cozulemeyen mesaj alan taraf baglantiyi boyle kendisi onarir.
  Future<bool> openFreshSession(String peerId);
}

/// Karsi tarafin Signal kimlik anahtari degistiginde cagrilir.
///
/// Kullaniciya "guvenlik numarasi degisti" benzeri gorunur bir uyari
/// gosterilir. Bu callback bildirimdir, guven karari degildir: degisikligin
/// kabul edilip edilmedigini [IdentityApprovalPolicy] belirler ve uyari her
/// iki durumda da yazilir.
/// [blocked] true ise degisiklik kabul EDILMEDI: o sohbet kullanici
/// parmak izlerini karsilastirip onaylayana kadar calismaz ve uyarinin
/// kullaniciya nereye gidecegini soylemesi gerekir.
typedef PeerIdentityRotationHandler =
    Future<void> Function(String peerId, {required bool blocked});

/// Kimlik degisiminin kullanici onayi olmadan kabul edilip edilemeyecegi.
///
/// `true` donerse degisiklik fail-closed kalir: oturum kurulmaz ve kullanici
/// parmak izlerini karsilastirip onaylayana kadar o sohbet calismaz. Karar
/// kullanicinin o kisiyi DAHA ONCE bizzat dogrulayip dogrulamadigina ve
/// "kimlik degisiminde her zaman engelle" ayarina bakar.
typedef IdentityApprovalPolicy = Future<bool> Function(String peerId);

abstract interface class CryptoService {
  Future<String> encryptDirect({
    required String recipientId,
    required String plaintext,
  });

  Future<String> decryptDirect({
    required String senderId,
    required String envelope,
  });

  Future<String> encryptGroup({
    required String senderId,
    required String groupId,
    required String plaintext,
  });

  Future<String> decryptGroup({
    required String senderId,
    required String groupId,
    required String envelope,
  });
}

/// Grup kriptosu yetenegi.
///
/// Bu arayuz BILEREK `CryptoService`'ten ayri. Cagrilan uc nokta daha once
/// `crypto is SignalProtocolCryptoService` ile kapilaniyordu; somut sinifa
/// bakmak, ikinci bir uygulama (vodozemac) geldiginde grup mesajlarinin
/// sessizce gonderilmemesine yol aciyordu — tip kontrolu basarisiz olunca
/// `group_sender_key_distribution` hicbir sey yapmadan donuyor ve hata
/// gorunmuyordu. Yetenek artik somut sinif yerine arayuzle sorulur.
///
/// `CryptoService`'i GENISLETIR ve bu zorunlu: grup anahtarini dagitmak
/// `encryptDirect` gerektiriyor (dagitim zarfi her alici icin ayri direct
/// kanaldan gider). Ayrica Dart tip yukseltmesi yalniz ALT TIPE calisir;
/// bagimsiz bir arayuz olsaydi `crypto is GroupCryptoService` kontrolunden
/// sonra `encryptDirect` cagrilamazdi.
abstract interface class GroupCryptoService implements CryptoService {
  /// Grup icin sender-key dagitim zarfi uretir.
  Future<String> createSenderKeyDistribution({
    required String groupId,
    required String senderId,
  });

  /// Karsi taraftan gelen dagitim zarfini kabul eder.
  Future<void> processSenderKeyDistribution({
    required String senderId,
    required String plaintext,
  });

  /// Grup mesajini kabloda tasinacak zarfa cevirir.
  Future<String> encryptGroupWire({
    required String senderId,
    required String groupId,
    required String plaintext,
  });

  /// Yerel gonderen anahtarini sifirlar; sonraki dagitim yenisini uretir.
  ///
  /// Rotasyon yolunun bunu arayuzden cagirabilmesi gerekiyor. Somut sinifa
  /// bakan bir kontrolun ardinda kalmasi, vodozemac devreye girdiginde
  /// rotasyonun sessizce yanlis dala sapmasina yol acmisti.
  Future<void> resetLocalSenderKey(String groupId, String senderId);
}

class GroupMembershipChanged implements Exception {
  const GroupMembershipChanged();
}

/// Implemented by the production group store, which can read the latest
/// committed membership even when a background engine changed it.
abstract interface class GroupRecipientGuard {
  Future<void> checkGroupRecipients(
    String groupId,
    String senderId,
    Iterable<String> recipients,
  );
}

/// Produces the opaque, stable group routing token used by wire envelopes.
///
/// Group identifiers are expected to be cryptographically random UUIDs. The
/// token prevents the identifier and the human-readable group name from being
/// exposed in queued per-recipient envelopes. It is deliberately centralized
/// so production Signal and local test crypto cannot drift.
Future<String> groupRoutingToken(String groupId) async =>
    base64UrlEncode((await Sha256().hash(utf8.encode(groupId))).bytes);

/// Creates an unlinkable, high-entropy routing nonce for one live operation.
String newOpaqueRoutingNonce() {
  final random = Random.secure();
  return base64UrlEncode(
    List<int>.generate(32, (_) => random.nextInt(256)),
  ).replaceAll('=', '');
}

/// Resolves the remote key label used only by the deterministic local AEAD
/// backend. Production Signal sessions always authenticate by sender.
String directDecryptionPeer({
  required String envelope,
  required String authenticatedSenderId,
  required String localRecipientId,
}) => envelope.startsWith('E2EE:v1:LOCAL_AES_GCM:')
    ? localRecipientId
    : authenticatedSenderId;

/// Reads an opaque group token without exposing or guessing the underlying
/// group identifier.
///
/// Three formats are accepted: MEGOLM is the vodozemac group ratchet,
/// GROUPSK is the legacy libsignal SenderKey envelope: still routed so a
/// message from a pre-vodozemac client is attributed to the right group,
/// but no longer decryptable here. GROUPMETA is used by local integration
/// tests.
String? groupRoutingTokenFromEnvelope(String envelope) {
  final prefix = envelope.startsWith('MEGOLM:v1:')
      ? 'MEGOLM:v1:'
      : envelope.startsWith('GROUPSK:v2:')
      ? 'GROUPSK:v2:'
      : envelope.startsWith('GROUPMETA:v1:')
      ? 'GROUPMETA:v1:'
      : null;
  if (prefix == null) return null;
  final rest = envelope.substring(prefix.length);
  final separator = rest.indexOf(':');
  if (separator < 1) return null;
  return rest.substring(0, separator);
}

class LocalAeadCryptoService implements CryptoService {
  LocalAeadCryptoService(this._masterKey);

  final SecretKey _masterKey;
  final AesGcm _aead = AesGcm.with256bits();
  final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  static List<int> newMasterKeyBytes() {
    final random = Random.secure();
    return List<int>.generate(32, (_) => random.nextInt(256));
  }

  @override
  Future<String> encryptDirect({
    required String recipientId,
    required String plaintext,
  }) async {
    return _encryptWire(
      prefix: 'E2EE:v1:LOCAL_AES_GCM',
      context: 'direct:$recipientId',
      plaintext: plaintext,
    );
  }

  @override
  Future<String> decryptDirect({
    required String senderId,
    required String envelope,
  }) async {
    return _decryptWire(
      expectedPrefix: 'E2EE:v1:LOCAL_AES_GCM',
      context: 'direct:$senderId',
      envelope: envelope,
    );
  }

  @override
  Future<String> encryptGroup({
    required String senderId,
    required String groupId,
    required String plaintext,
  }) async {
    final encrypted = await _encryptWire(
      prefix: 'GROUPSK:v1:LOCAL_AES_GCM',
      context: 'group:$groupId:$senderId',
      plaintext: plaintext,
    );
    final routingToken = await groupRoutingToken(groupId);
    return 'GROUPMETA:v1:$routingToken:$encrypted';
  }

  @override
  Future<String> decryptGroup({
    required String senderId,
    required String groupId,
    required String envelope,
  }) async {
    var encrypted = envelope;
    if (envelope.startsWith('GROUPMETA:v1:')) {
      final rest = envelope.substring('GROUPMETA:v1:'.length);
      final separator = rest.indexOf(':');
      if (separator < 1) throw const FormatException('Missing group metadata');
      final routingToken = rest.substring(0, separator);
      final expectedToken = await groupRoutingToken(groupId);
      if (routingToken != expectedToken) {
        throw const FormatException('Encrypted group metadata does not match');
      }
      encrypted = rest.substring(separator + 1);
    }
    return _decryptWire(
      expectedPrefix: 'GROUPSK:v1:LOCAL_AES_GCM',
      context: 'group:$groupId:$senderId',
      envelope: encrypted,
    );
  }

  Future<String> encryptStorageJson(String plaintext) {
    return _encryptWire(
      prefix: 'STORE:v1:LOCAL_AES_GCM',
      context: 'local-store',
      plaintext: plaintext,
    );
  }

  Future<String> decryptStorageJson(String envelope) {
    return _decryptWire(
      expectedPrefix: 'STORE:v1:LOCAL_AES_GCM',
      context: 'local-store',
      envelope: envelope,
    );
  }

  Future<String> _encryptWire({
    required String prefix,
    required String context,
    required String plaintext,
  }) async {
    final key = await _deriveKey(context);
    final nonce = _randomBytes(12);
    final secretBox = await _aead.encrypt(
      utf8.encode(plaintext),
      secretKey: key,
      nonce: nonce,
    );
    return [
      prefix,
      base64Encode(secretBox.nonce),
      base64Encode(secretBox.mac.bytes),
      base64Encode(secretBox.cipherText),
    ].join(':');
  }

  Future<String> _decryptWire({
    required String expectedPrefix,
    required String context,
    required String envelope,
  }) async {
    final parts = envelope.split(':');
    if (parts.length != 6 || parts.take(3).join(':') != expectedPrefix) {
      throw FormatException('Unsupported encrypted envelope format', envelope);
    }
    final key = await _deriveKey(context);
    final box = SecretBox(
      base64Decode(parts[5]),
      nonce: base64Decode(parts[3]),
      mac: Mac(base64Decode(parts[4])),
    );
    final bytes = await _aead.decrypt(box, secretKey: key);
    return utf8.decode(bytes);
  }

  /// SQLCipher veritabani anahtari (32 bayt ham anahtar).
  ///
  /// JSON zarf anahtarindan AYRI turetilir. Ayni anahtar materyalini iki
  /// farkli sifreleme semasinda kullanmak, birinde bulunan bir zayifligin
  /// digerine tasinmasi anlamina gelir; HKDF baglami ve info degeri farkli
  /// verilerek alan ayrimi saglanir.
  Future<List<int>> deriveDatabaseKey() async {
    final key = await _hkdf.deriveKey(
      secretKey: _masterKey,
      nonce: utf8.encode('sqlcipher-store'),
      info: utf8.encode('securechat.flutter.sqlcipher.v1'),
    );
    return key.extractBytes();
  }

  /// Medya kabi anahtari (bkz MediaVault). Diger anahtarlardan HKDF
  /// baglami ve info degeriyle ayrilir.
  Future<List<int>> deriveMediaKeyBytes() async {
    final key = await _hkdf.deriveKey(
      secretKey: _masterKey,
      nonce: utf8.encode('media-at-rest'),
      info: utf8.encode('securechat.flutter.media-vault.v1'),
    );
    return key.extractBytes();
  }

  Future<SecretKey> _deriveKey(String context) {
    return _hkdf.deriveKey(
      secretKey: _masterKey,
      nonce: utf8.encode(context),
      info: utf8.encode('securechat.flutter.local-aead.v1'),
    );
  }

  List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }
}
