import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../services/identity_recovery_status.dart';
import '../../storage/secure_chat_database.dart';
import '../../storage/storage_entities.dart';
import 'vodozemac_protocol_store.dart';

/// Olm acik anahtarlarini yayinlama yetenegi.
///
/// `AuthCoordinator` ve arka plan bakimi yalniz bu davranisa ihtiyac
/// duyuyor. Somut sinif native kutuphane, veritabani ve HTTP istemcisi
/// istiyor; kayit akisi testlerinin ucunu da kurmasi gerekmesin diye
/// bagimlilik arayuz uzerinden veriliyor.
abstract interface class OlmKeyPublisher {
  Future<void> publishIfNeeded();
}

/// Hesap kurtarmanin istemci tarafi kripto ihtiyaclari: vodozemac Ed25519
/// kimligi, kurtarma kaniti imzasi, devam eden kurtarma kaydi, ve kurtarma
/// sonrasi Olm anahtar yayini (`publishIfNeeded`).
///
/// [OlmKeyPublisher]'i genisletir ki `AuthCoordinator` kurtarma
/// koordinatorune TEK bagimlilik gecebilsin. Uretimde `OlmPreKeyPublisher`
/// uygular (store'a delege eder); testler kendi sahtesini verir.
abstract interface class RecoveryIdentity implements OlmKeyPublisher {
  /// base64 Ed25519 imzalama acik anahtari, ya da hesap yoksa null.
  Future<String?> recoverySigningPublicKey();

  /// Cihazda Olm hesabi yoksa olusturur ve Ed25519 imzalama anahtarini
  /// doner. Cikis hesabi siler; uygulama yeniden baslamadan yapilan e-posta
  /// kurtarmasi yeni cihaz gibi kimlik uretmeli (QA 2026-10-13 T10).
  Future<String> ensureRecoverySigningKey();

  /// Kurtarma kanitini hesabin Ed25519 anahtariyla imzalar (base64).
  Future<String> signRecoveryProof(String message);

  Future<String?> readPendingRecovery();
  Future<void> writePendingRecovery(String record);
  Future<void> clearPendingRecovery();

  /// Sunucu bu hesabin Olm anahtarlarini sildikten sonra (kurtarmada kimlik
  /// degisimi) kimligi + taze anahtarlari YENIDEN yayinlar. Duz
  /// [publishIfNeeded] yerel "zaten yayinlandi" bilgisine guvenip hic
  /// yuklemeyebilir.
  Future<void> republishAfterIdentityReset();

  /// Cikista / hesap degisiminde yerel kripto durumunu siler: Olm hesabi,
  /// oturumlar, pinler ve devam eden kurtarma kaydi. Silinmezse sonraki
  /// hesap oncekinin Olm kimligini kullanir ve yarim kalmis bir kurtarma
  /// yetkisi cihazda kalir. Mesaj/sohbet verisi KORUNUR.
  Future<void> clearLocalCryptoState();
}

/// Hesabin Olm acik anahtarlarini sunucuya yayinlar.
///
/// libsignal tarafindaki `PreKeyManager` + `PreKeyMaintenanceService`
/// ciftinin karsiligi, ama Olm'un uc farkiyla:
///
///  * **Kimlik iki anahtardir.** Curve25519 oturum kurar, Ed25519 imzalar;
///    karsi taraf ikisini BIRLIKTE pinler. Biri olmadan digeri gonderilmez.
///  * **Signed prekey yok, fallback key var.** Tek kullanimlik havuz
///    bosaldiginda oturum kurulumu fallback ile surer. Bu yol olmasa havuz
///    bosken bundle bos doner ve gonderen hic oturum kuramaz.
///  * **`registrationId` yok.** Olm'da karsiligi olmayan bir kavram.
class OlmPreKeyPublisher implements OlmKeyPublisher, RecoveryIdentity {
  OlmPreKeyPublisher({
    required SecureChatDatabase database,
    required VodozemacProtocolStore store,
    required Uri apiBaseUrl,
    required HttpClient httpClient,
    required Future<String?> Function() accessTokenProvider,
    Future<String?> Function()? refreshAccessToken,
    void Function(String operation, Object error, StackTrace stackTrace)?
    onFailure,
    this.createAccountIfMissing = false,
    this.targetOneTimeKeys = 50,
    this.replenishThreshold = 20,
    this.fallbackRotationInterval = const Duration(days: 7),
    DateTime Function()? now,
  }) : _database = database,
       _store = store,
       _apiBaseUrl = apiBaseUrl,
       _httpClient = httpClient,
       _accessTokenProvider = accessTokenProvider,
       _refreshAccessToken = refreshAccessToken,
       _onFailure = onFailure,
       _now = now ?? DateTime.now;

  /// Hesap yoksa olusturulsun mu.
  ///
  /// Varsayilan `false` ve bu KRITIK. `withAccount` hesap yoksa sessizce
  /// yenisini uretir; yayinci iki ayri isolate'den (on plan ve arka plan
  /// gorevi) cagriliyor ve her isolate'in kendi veritabani anlik goruntusu
  /// var. Ikisi de yaratabilseydi birbirlerinin hesabini ezer, her yayin
  /// FARKLI bir kimlik gonderir ve sunucu —dogru olarak— "Explicit identity
  /// recovery required" ile reddederdi. Kimligin sessizce degismesi zaten
  /// reddedilmesi gereken bir sey.
  ///
  /// libsignal yolu bu tuzaktan kimligi yalniz kayitta uretip bakimi
  /// salt anahtar ekleme ile sinirlayarak kaciniyordu. Ayni ayrim burada
  /// da korunuyor: hesabi YALNIZ on plan yolu yaratir.
  final bool createAccountIfMissing;

  /// Havuz bu sayiya kadar doldurulur.
  final int targetOneTimeKeys;

  /// Havuz bu sayinin altina dusunce tamamlama yapilir.
  ///
  /// Her yayinda tamamlamak gereksiz yazma uretir; hic tamamlamamak havuzu
  /// tuketir ve karsi taraf fallback'e duser.
  final int replenishThreshold;

  /// Fallback anahtari bu araliktan once YENIDEN URETILMEZ.
  ///
  /// `generate_fallback_key` mevcut anahtari dondurur. Her yayinda cagirmak,
  /// onbelleginde eski bir bundle tutan gonderenin artik gecerli olmayan bir
  /// anahtarla oturum kurmaya calismasi demektir — fallback'in varlik sebebi
  /// olan teslim guvencesini bizzat bozar.
  final Duration fallbackRotationInterval;

  final SecureChatDatabase _database;
  final VodozemacProtocolStore _store;
  final Uri _apiBaseUrl;

  /// Sunucu cihaz kimligini reddettiginde yazilan isaret; basarili yayinda
  /// silinir. Sohbet listesi buna bakarak kurtarma seridini gosterir.
  static const identityRecoveryRequiredKey = 'olm_identity_recovery_required';

  final HttpClient _httpClient;
  final Future<String?> Function() _accessTokenProvider;
  final Future<String?> Function()? _refreshAccessToken;

  /// Yayin hatasinin bildirilecegi yer.
  ///
  /// Bu kanal ZORUNLU olmali gibi gorunmese de kritik: cagiran taraf
  /// (`AppLifecycleCoordinator._runMaintenance`) butun hatalari
  /// `catch (_) {}` ile yutuyor. Yayinci yalniz firlatirsa, anahtarlar hic
  /// yuklenmez, hicbir iz kalmaz ve hesaba kimse mesaj gonderemez. Hata
  /// gorunur olmak zorunda.
  final void Function(String operation, Object error, StackTrace stackTrace)?
  _onFailure;
  final DateTime Function() _now;

  /// Gerekiyorsa anahtar uretir ve yukler.
  ///
  /// Yukleme basarisiz olursa hicbir sey "yayinlandi" olarak isaretlenmez;
  /// cagri yeniden denendiginde ayni anahtarlar tekrar gonderilir. Sunucu
  // RecoveryIdentity: kurtarma kriptosunu sahip olunan store'a delege eder.
  // Kurtarma kimligi mesaj kriptosuyla AYNI Olm hesabi oldugu icin ayri bir
  // kimlik tutulmaz.
  @override
  Future<String?> recoverySigningPublicKey() =>
      _store.recoverySigningPublicKey();

  @override
  Future<String> ensureRecoverySigningKey() async {
    // Ilk withAccount cagrisi hesabi olusturup saklar.
    await _store.withAccount((_) {});
    final key = await _store.recoverySigningPublicKey();
    if (key == null) throw StateError('Olm hesabi olusturulamadi');
    return key;
  }

  @override
  Future<String> signRecoveryProof(String message) =>
      _store.signRecoveryProof(message);

  @override
  Future<String?> readPendingRecovery() => _store.readPendingRecovery();

  @override
  Future<void> writePendingRecovery(String record) =>
      _store.writePendingRecovery(record);

  @override
  Future<void> clearPendingRecovery() => _store.clearPendingRecovery();

  @override
  Future<void> clearLocalCryptoState() => _database.clearCryptoProtocolState();

  @override
  Future<void> republishAfterIdentityReset() => _publishReporting(reset: true);

  @override
  Future<void> publishIfNeeded() => _publishReporting(reset: false);

  Future<void> _publishReporting({required bool reset}) async {
    try {
      await _publish(reset: reset);
    } catch (error, stackTrace) {
      _onFailure?.call('olm-prekey-publish', error, stackTrace);
      rethrow;
    }
  }

  Future<void> _publish({required bool reset}) async {
    var token = reset ? null : await _accessTokenProvider();
    if (!reset && (token == null || token.isEmpty)) {
      if (createAccountIfMissing && !await _store.hasAccount()) {
        await _store.withAccount((_) {});
      }
      return;
    }
    final now = _now().millisecondsSinceEpoch;
    final body = await _database.writeProtocol((tx) {
      final old = tx.account;
      if (old == null && !createAccountIfMissing) return null;
      if (!reset && old?.pendingUpload != null) return old!.pendingUpload;
      final lastRotation = old?.fallbackPublishedAt;
      final migrating =
          old != null && old.publication == 0 && lastRotation != null;
      final rotate =
          reset ||
          migrating ||
          lastRotation == null ||
          now - lastRotation >= fallbackRotationInterval.inMilliseconds;
      final sequence = (old?.publication ?? 0) + 1;
      final batch = _store.updateAccount(tx, (account) {
        if (reset || migrating) {
          account.markKeysAsPublished();
          account.generateOneTimeKeys(targetOneTimeKeys);
        } else if (account.storedOneTimeKeyCount < replenishThreshold) {
          account.generateOneTimeKeys(
            targetOneTimeKeys - account.storedOneTimeKeyCount,
          );
        }
        final keys = account.unpublishedOneTimeKeys();
        if (!rotate && keys.isEmpty) return null;
        final identity = account.identityKeys();
        final fallback = rotate
            ? account.generateFallbackKey().values.single
            : null;
        return jsonEncode({
          'olmPublication': sequence,
          'olmIdentityKey': identity['curve25519']!,
          'olmSigningKey': identity['ed25519']!,
          'olmOneTimeKeys': [
            for (final key in keys.entries)
              {'keyId': key.key, 'publicKey': key.value},
          ],
          if (fallback != null) 'olmFallbackKey': fallback,
          if (fallback != null)
            'olmFallbackKeySignature': account.sign(
              base64Decode(base64.normalize(fallback)),
            ),
        });
      });
      if (batch != null) {
        tx.saveAccount(
          VodozemacAccountEntity(
            pickle: tx.account!.pickle,
            fallbackPublishedAt: reset ? null : lastRotation,
            publication: sequence,
            pendingUpload: batch,
          ),
        );
      }
      return batch;
    });
    if (body == null) return;
    // A recovered identity must have a durable pending batch even if obtaining
    // the new access token fails. Normal maintenance reuses this exact batch.
    if (reset) token = await _accessTokenProvider();
    if (token == null || token.isEmpty) return;
    if (!await _upload(body, token)) return;
    final committed = await _database.writeProtocol((tx) {
      final row = tx.account;
      // An older reply cannot acknowledge a recovery, a logout or a later batch.
      if (row == null || row.pendingUpload != body) return false;
      _store.updateAccount(tx, (account) => account.markKeysAsPublished());
      final rotated = (jsonDecode(body) as Map).containsKey('olmFallbackKey');
      tx.saveAccount(
        VodozemacAccountEntity(
          pickle: tx.account!.pickle,
          fallbackPublishedAt: rotated ? now : row.fallbackPublishedAt,
          publication: row.publication,
        ),
      );
      tx.removeState(identityRecoveryRequiredKey);
      return true;
    });
    if (committed) {
      identityRecoveryNeeded.value = false;
      debugPrint('SC-PREKEY published');
    }
  }

  Future<bool> _upload(String body, String token) async {
    var response = await _post(body, token);
    var status = response.statusCode;
    if (status == HttpStatus.unauthorized) {
      // Arka plan isolate'i 1 saatlik access token ile 15 dakikada bir
      // uyaniyor; token bayatlamis olabilir. Bir kez yenile.
      final refreshed = await _refreshAccessToken?.call();
      if (refreshed != null &&
          refreshed.isNotEmpty &&
          await _database.writeProtocol(
            (tx) => tx.account?.pendingUpload == body,
          )) {
        token = refreshed;
        response = await _post(body, token);
        status = response.statusCode;
      }
    }

    if (status == HttpStatus.ok) {
      return true;
    }
    if (status == HttpStatus.tooManyRequests) {
      // 429 bir hata degil: sunucu "cok sik" diyor. Anahtarlar zaten
      // yerinde olabilir ve bir sonraki yayin denemesi basarili olur.
      // Istisna firlatmak bunu gercek bir ariza gibi gosterirdi.
      debugPrint('SC-PREKEY rate limited; sonraki yayinda denenecek');
      return false;
    }
    if (status == HttpStatus.conflict &&
        response.body.contains('identity_recovery_required')) {
      // Bu cihazin kimligi hesaptakinden farkli. Sessiz kalirsa hesap mesaj
      // alamaz hale gelir ve kullanici nedenini hic ogrenemez; isaret sohbet
      // listesinde kurtarma seridini acar (QA 2026-10-13 T5 madde 3).
      final current = await _database.writeProtocol((tx) {
        if (tx.account?.pendingUpload != body) return false;
        tx.setState(
          identityRecoveryRequiredKey,
          '${DateTime.now().millisecondsSinceEpoch}',
        );
        return true;
      });
      if (!current) return false;
      identityRecoveryNeeded.value = true;
      throw OlmPreKeyPublishException(
        'Cihaz kimligi hesaptakinden farkli; kurtarma gerekli (409)',
        statusCode: status,
        identityRecoveryRequired: true,
      );
    }
    if (status == HttpStatus.conflict) {
      // Sunucu ayni keyId'yi farkli materyalle gormus ya da havuz dolu.
      // Sessizce basarili saymak, istemcinin yuklendigini sandigi anahtarin
      // karsi tarafa hic gitmemesi demek olurdu.
      throw OlmPreKeyPublishException(
        'Sunucu prekey yuklemesini reddetti (409)',
        statusCode: status,
      );
    }
    throw OlmPreKeyPublishException(
      'Prekey yuklemesi basarisiz: HTTP $status',
      statusCode: status,
    );
  }

  Future<({int statusCode, String body})> _post(
    String body,
    String? token,
  ) async {
    final uri = _apiBaseUrl.resolve('/api/v1/prekeys/upload');
    final request = await _httpClient
        .postUrl(uri)
        .timeout(const Duration(seconds: 15));
    request.headers.contentType = ContentType.json;
    if (token != null && token.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    request.write(body);
    final response = await request.close().timeout(const Duration(seconds: 20));
    // Hata govdesi kucuk; yalniz hata kodunu ayirt etmek icin okunur.
    if (response.statusCode == HttpStatus.conflict) {
      final detail = await utf8
          .decodeStream(response)
          .timeout(const Duration(seconds: 10));
      return (statusCode: response.statusCode, body: detail);
    }
    await response.drain<void>().timeout(const Duration(seconds: 10));
    return (statusCode: response.statusCode, body: '');
  }
}

/// Prekey yuklemesi sunucu tarafindan kabul edilmedi.
class OlmPreKeyPublishException implements Exception {
  const OlmPreKeyPublishException(
    this.message, {
    required this.statusCode,
    this.identityRecoveryRequired = false,
  });

  final String message;
  final int statusCode;

  /// Sunucu bu cihazin kimligini hesaba ait saymiyor; kurtarma gerekli.
  final bool identityRecoveryRequired;

  @override
  String toString() => 'OlmPreKeyPublishException($statusCode): $message';
}
