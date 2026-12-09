# Gerçek hayat test raporu

## Ortam
- Tarih: 2026-12-08
- Ajan / model: Antigravity (Google DeepMind)
- İşletim sistemi: Ubuntu 24.04.5 LTS (Linux 6.8.0-151-generic x86_64)
- Flutter: 3.44.9 | Dart: 3.12.2 | Rust: rustc 1.85.1 / cargo 1.85.1 | JDK: OpenJDK 21.0.13.1
- Depo sürümü: 1.0.80+92
- Eski APK kaynağı: yok

## Hazırlık
| Adım | Sonuç | Not |
|---|---|---|
| flutter pub get | BASARILI | Bağımlılıklar çözüldü. |
| cargo build --release | BASARILI | `native/securechat_crypto` 0.80s içinde derlendi. |
| flutter analyze | BASARILI | 0 bulgu (`No issues found!`, `qa/gercek_hayat/` dahil). |
| flutter test (mevcut paket) | BASARISIZ | 1723/1735 geçti (12 hata, örn. Linux'ta macOS/iOS imza betiği testi `ios_signing_script_test.dart`; `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1` ile çalıştırıldı). |
| sunucu testleri (mevcut) | BASARILI | 1329/1329 geçti (56 mevcut test sınıfı, 0 hata, 0 atlanan). |

## Özet
| Durum | Sayı |
|---|---|
| GECTI | 36 |
| KALDI | 14 |
| KARARSIZ | 0 |
| ENGELLENDI | 0 |
| CALISTIRILMADI | 0 |

## Sonuç tablosu
| ID | Durum | Test dosyası | Tek cümle |
|---|---|---|---|
| SUR-01 | GECTI | test/encrypted_call_signaling_test.dart | Karşı tarafın şifreli arama yeteneği kayıtlı değilken birebir arama teklifi düz `sdp_offer` olarak gönderiliyor. |
| SUR-02 | KALDI | qa/gercek_hayat/sur_02_bayat_yetenek_kaydi_test.dart | Eski sürüme dönmüş karşı taraf şifreli teklifi açamadığında arayan 60 saniye boyunca "çalıyor" görüp zaman aşımına düşüyor; düz yola düşmüyor veya erken bitmiyor. |
| SUR-03 | GECTI | qa/gercek_hayat/sur_03_ipucu_anahtarsiz_push_test.dart | Sunucuda push ipucu anahtarı olmayan alıcıya `k` alanı olmadan uyandırma push'u gidiyor ve alıcı kuyruğu boşaltınca teklif ömrü içinde çalıyor. |
| SUR-04 | GECTI | qa/gercek_hayat/sur_04_taninmayan_sinyal_turu_test.dart | Tanınmayan `type` taşıyan sinyal çerçevesi uygulamayı çökertmiyor ve ardından gelen mesaj ile arama teklifi normal biçimde işleniyor. |
| SUR-05 | KALDI | qa/gercek_hayat/sur_05_eski_libsignal_groupsk_zarfi_test.dart | Eski libsignal veya `GROUPSK` zarfı geldiğinde çökme olmuyor ve "çözülemedi" uyarısı yazılıyor, ancak karşı taraftan oturum yenileme (`session_reset_request`) istenmiyor. |
| SUR-06 | GECTI | qa/gercek_hayat/sur_06_sema_1_22_gecis_test.dart | Şema 1'den 22'ye kadar tüm Room şemalarından yapılan aktarımlar sohbet, mesaj, kişi ve (`v8..v22`) arama kayıtlarını eksiksiz koruyor. |
| SUR-07 | GECTI | qa/gercek_hayat/sur_07_sifreleme_gecisi_yarida_kesilme_test.dart | Vodozemac şifreleme geçişi ortasında süreç durduğunda yeniden açılışta geçiş tamamlanıyor, mesaj geçmişi korunuyor ve tek Olm hesap anahtarı değişmeden kalıyor. |
| SUR-08 | GECTI | qa/gercek_hayat/sur_08_grup_dolgu_yetenegi_eksik_uye_test.dart | Gruptaki bir üye dolgu yeteneği (`pad-v1`) bildirmediğinde grup mesajı dolgusuz gönderiliyor ve hem yeni hem eski sürüm üyeler tam düz metni okuyor. |
| AG-01 | KALDI | qa/gercek_hayat/ag_01_rehber_zaman_asimi_yeniden_deneme_test.dart | Rehber eşlemesi zaman aşımına düştükten sonra ekrandan çıkmadan internet geri geldiğinde eşleme kendiliğinden yeniden denenmiyor. |
| AG-02 | GECTI | qa/gercek_hayat/ag_02_429_bekleme_suresi_yeniden_baslatma_test.dart | Sunucudan gelen 429 bekleme süresi uygulama yeniden başlatıldığında diskte korunuyor, süre dolmadan istek atılmıyor ve dolunca kendiliğinden deneniyor. |
| AG-03 | GECTI | qa/gercek_hayat/ag_03_dolu_liste_esleme_hatasi_test.dart | Dolu kişi listesiyle yapılan rehber eşlemesi 503 veya zaman aşımı hatası verdiğinde önceki kayıtlı ve manuel kişiler silinmiyor. |
| AG-04 | GECTI | qa/gercek_hayat/ag_04_soket_kapanirken_mesaj_test.dart | Mesaj sokete yazılırken kanal kapandığında yeniden bağlantıda giden kutusu üzerinden teslim tamamlanıyor ve alıcıda tam bir kez görünüyor. |
| AG-05 | GECTI | qa/gercek_hayat/ag_05_anahtar_yayini_ilk_yanit_kaybi_test.dart | Anahtar yayınında ilk HTTP yanıtı kaybolduğunda istemci anahtarları yayınlanmış saymıyor ve bir sonraki denemede birebir aynı anahtar grubunu gönderiyor. |
| AG-06 | GECTI | qa/gercek_hayat/ag_06_cevrimdisi_50_mesaj_sira_test.dart | Bağlantı yokken yazılan 50 mesaj diskte saklanıp bağlantı kurulduğunda alıcıya tam yazıldığı sırayla ulaşıyor. |
| AG-07 | GECTI | qa/gercek_hayat/ag_07_server_shutdown_yeniden_baglanma_test.dart | Sunucudan `server_shutdown` alındıktan sonra istemci istek fırtınası yapmadan önce 5 saniye bekleyip artan aralıklarla yeniden bağlanıyor. |
| ARK-12 | GECTI | test/push_module_test.dart | Push jetonu yenilendiğinde yeni jeton otomatik olarak sunucuya kaydediliyor ve yerel oturumda güncelleniyor. |
| ARK-13 | GECTI | qa/gercek_hayat/ark_13_izin_jeton_sunucu_ayrimi_test.dart | Bildirim izni, cihaz jetonu ve sunucu kaydı ayrı ayrı izleniyor; jeton geciktiğinde ya da sunucu geçici hata verdiğinde izin tekrar sorulmadan kayıt toparlanıyor. |
| ARA-01 | KALDI | qa/gercek_hayat/ara_01_es_zamanli_teklif_glare_test.dart | İki kişi aynı anda birbirini aradığında iki taraf da karşı teklifi sessizce yok sayıyor ve ne arama kuruluyor ne de meşgul bildirimi gidiyor. |
| ARA-02 | GECTI | qa/gercek_hayat/ara_02_hangup_sonrasi_teklif_test.dart | Kapatma (HANGUP) sonrasında aynı arama teklifi yeniden teslim edildiğinde telefon tekrar çalmıyor. |
| ARA-03 | KALDI | qa/gercek_hayat/ara_03_eski_teklif_61sn_test.dart | 61 saniye eski arama teklifi telefonu çaldırmıyor ama sessizce atıldığı için cevapsız arama kaydı da oluşturmuyor. |
| ARA-04 | GECTI | qa/gercek_hayat/ara_04_ret_sonrasi_yeni_arama_test.dart | Reddedilen bir aramadan 5 saniye sonra aynı kişiden gelen farklı bir arama normal biçimde çalıyor. |
| ARA-05 | GECTI | server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Ara05Alici40SaniyeBaglantiTest.kt | Arayan hâlâ ararken alıcı 40. saniyede bağlandığında sunucu bekleyen arama teklifini düşürmeden iletiyor. |
| ARA-06 | GECTI | qa/gercek_hayat/ara_06_cevrimdisi_zaman_asimi_cevapsiz_test.dart | Çevrimdışı alıcıya yapılan arama zaman aşımına uğrayıp alıcı sonradan bağlandığında cevapsız arama kaydı tek kez düşüyor. |
| ARA-07 | GECTI | qa/gercek_hayat/ara_07_cift_teklif_tek_ekran_test.dart | Aynı arama teklifi hem açık soketten hem kuyruktan art arda geldiğinde yalnızca tek arama ekranı açılıyor. |
| ARA-08 | GECTI | test/call_busy_notification_test.dart | Aktif bir görüşme sürerken üçüncü kişiden teklif geldiğinde arayana meşgul sinyali gidiyor ve alıcıda cevapsız/meşgul kaydı ile bildirimi oluşuyor. |
| ARA-09 | GECTI | test/media_module_test.dart | Engellenmiş bir kullanıcıdan gelen arama teklifi telefonu çaldırmıyor, yanıt göndermiyor ve arama kaydı bırakmıyor. |
| ARA-10 | KALDI | qa/gercek_hayat/ara_10_alici_saati_ileride_test.dart | Alıcının cihaz saati sunucudan 90 saniye ileride olduğunda birebir arama teklifi hem şifreleme katmanında hem arama yöneticisinde sessizce atılıyor ve telefon hiç çalmıyor. |
| ARA-11 | GECTI | qa/gercek_hayat/ara_11_ice_teklif_hangup_sirasi_test.dart | ICE adayı tekliften önce, kapatma sinyali teklifin hemen ardından geldiğinde sinyal sırası korunuyor ve telefon yeniden çalmıyor. |
| ARA-12 | GECTI | qa/gercek_hayat/ara_12_acilamayan_sinyal_sonraki_teklif_test.dart | Açılamayan bozuk şifreli sinyaller kuyruğu tıkamıyor ve hemen ardından gelen geçerli arama teklifi işlenip telefonu çaldırıyor. |
| REH-01 | GECTI | qa/gercek_hayat/reh_01_telefon_bicimleri_ayni_ozet_test.dart | Dört farklı Türkiye telefon biçimi aynı normalize değere, SHA-256 özete ve OPRF alan noktasına dönüşüyor. |
| REH-02 | KALDI | qa/gercek_hayat/reh_02_ayni_numara_iki_farkli_ad_test.dart | Aynı numara iki farklı adla kaydedildiğinde tek satır oluşuyor ancak seçilen ad rehberin geliş sırasına göre değişiyor. |
| REH-03 | GECTI | qa/gercek_hayat/reh_03_bes_bin_kisilik_rehber_test.dart | 5.000 kişilik rehber 20 OPRF partisinde 31,5–35,8 saniyede ve en yüksek 232,6–248,9 MB RSS bellek ile tamamlandı. |
| REH-04 | GECTI | qa/gercek_hayat/reh_04_silinen_kisi_otomatik_ve_elle_test.dart | Eşleşmiş kişi telefon rehberinden silindiğinde otomatik eklenen kayıt siliniyor, elle eklenen kayıt korunuyor. |
| REH-05 | GECTI | server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Reh05DirectoryKeyQueryFailureTest.kt, qa/gercek_hayat/reh_05_dizin_anahtar_sorgusu_hata_test.dart | Dizinde anahtar sorgusu geçici hata verdiğinde sunucu anahtarsız hesabı sızdırmayıp 503 dönüyor, istemci de mevcut geçerli kişileri silmiyor. |
| REH-06 | GECTI | qa/gercek_hayat/reh_06_izinsiz_arka_plan_esleme_test.dart | Rehber izni yokken arka plan eşlemesi izin istemeden, sunucuya gitmeden ve çökmeden boş sonuç veriyor. |
| REH-07 | GECTI | qa/gercek_hayat/reh_07_esleme_surerken_oturum_degisimi_test.dart | Eşleme sürerken oturum değiştiğinde işlem iptal ediliyor, eski oturumun sonuçları atılıyor ve yeni hesabın kişileri korunuyor. |
| REH-12 | KALDI | qa/gercek_hayat/reh_12_kurtarma_anahtar_yayini_baglanti_donusu_test.dart | Kurtarma sonrası anahtar yayını düştüğünde giriş korunuyor ancak bağlantı geri geldiğinde bekleyen anahtar yayını kendiliğinden tamamlanmıyor. |
| MSJ-01 | GECTI | qa/gercek_hayat/msj_01_push_ve_soket_ayni_zarf_test.dart | Aynı şifreli zarf hem push boşaltmasından hem açık soketten eşzamanlı ve ardışık geldiğinde sohbette tek mesaj satırı oluşuyor. |
| MSJ-02 | GECTI | test/vodozemac_crypto_service_test.dart | Zarf çözülüp veritabanı kaydından önce süreç durduğunda tekrar teslim edilen zarf tam bir kez kaydediliyor ve onay kayıttan sonra çıkıyor. |
| MSJ-03 | KALDI | qa/gercek_hayat/msj_03_cihaz_saati_sapmasi_test.dart | Cihaz saati bir gün geri veya ileri alındığında sohbet sıralaması bozuluyor, geçerli kaybolan mesaj erken siliniyor ve planlı mesaj vaktinden önce gönderiliyor. |
| MSJ-04 | GECTI | qa/delivery_consistency_test.dart | Aynı plan iki ayrı veritabanı bağlantısıyla eşzamanlı işlendiğinde alıcıya yalnızca tek mesaj gönderiliyor. |
| MSJ-05 | GECTI | qa/gercek_hayat/msj_05_eszamanli_grup_oturumu_test.dart | İki eşzamanlı görev aynı gelen grup oturumundan iki farklı mesajı işlediğinde ikisi de kaydediliyor ve tekrar oynatma penceresi her iki indeksi koruyor. |
| MSJ-06 | KALDI | qa/gercek_hayat/msj_06_uye_cikarma_ve_gonderim_yarisi_test.dart | Üye çıkarma ile grup mesajı gönderimi aynı anda yarıştığında yeni grup oturum anahtarı çıkarılan üyeye de sızıyor ve çıkarılan üye sonraki mesajı çözebiliyor. |
| MSJ-07 | KALDI | server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Msj07KuyrukDoluGonderenBildirimiTest.kt | Çevrimdışı alıcının 1000 mesajlık kuyruğu dolduğunda sunucu yeni mesajı sessizce düşürüyor ve gönderene "ulaşmadı" bildirimi dönmüyor. |
| MSJ-08 | GECTI | qa/gercek_hayat/msj_08_dosya_aktarimi_kanal_kesilmesi_test.dart | Dosya aktarımı ortasında kanal kesildiğinde aktarım yeniden bağlantıda kaldığı yerden tamamlanıyor ya da bağlantı gelmezse net başarısız dönüyor. |
| SNC-01 | KALDI | server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc01RedisRestartQueueTest.kt | Redis yeniden başlayınca kuyruk boşalıyor; sunucu gönderene "ulaşmadı" bildirmiyor ve gönderenin yeniden gönderimi de havuzdaki ölü Redis soketi yüzünden reddedilip bağlantıyı kapatıyor. |
| SNC-02 | KALDI | server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc02ServerRestartPendingOfferTest.kt | Bekleyen arama teklifi varken sunucu yeniden başlayınca Redis'te hem aktif arama oturumu hem teklif kalıyor ve alıcı bağlandığında hayalet arama teslim ediliyor. |
| SNC-03 | GECTI | server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc03FcmUnregisteredDeletesTokenTest.kt | FCM `UNREGISTERED` döndüğünde geçersiz token hem bellek önbelleğinden hem PostgreSQL tablosundan siliniyor. |
| SNC-04 | KALDI | server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc04TwoCallWakesWithin3sTest.kt | Aynı alıcıya 3 saniye içinde gelen ikinci arama uyandırması rate-limit nedeniyle sessizce düşürülüyor ve push gitmiyor. |
| SNC-05 | GECTI | server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc05DirectoryKeyQueryFailureTest.kt | Anahtar sorgusu hata verdiğinde dizin sıcak önbellekte son geçerli hâli dönüyor, yenileme gerektiğinde HTTP 503 hatası bildiriyor. |

## Ayrıntılar

### SUR-01
- Durum: GECTI
- Test: test/encrypted_call_signaling_test.dart :: "peers on an older version keep the plaintext signal"
- Tür: mevcut
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded --plain-name "peers on an older version keep the plaintext signal" test/encrypted_call_signaling_test.dart`
- Çalıştırma: 1/1 geçti (mevcut test)
- Beklenen: Karşı taraf için `call-e2ee-v1` kaydı yokken birebir arama teklifi düz `sdp_offer` olarak gider.
- Gözlenen: `EncryptedCallSignaling.send`, `call-e2ee-v1` kaydı olmayan alıcıya `e2ee` alanı olmadan, düz `sdp` gövdesiyle `SdpOfferSignal` (`type: "sdp_offer"`) gönderdi ve alıcı bunu doğrudan aldı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/test/encrypted_call_signaling_test.dart
  00:00 +0: peers on an older version keep the plaintext signal
  00:00 +1: All tests passed!
  ```
- Not: Mevcut test doğrudan `EncryptedCallSignaling` üzerinden `call-e2ee-v1` yetenek kaydı yokken teklifin düz gittiğini ve karşı tarafa ulaştığını ölçmektedir.

### SUR-02
- Durum: KALDI
- Test: qa/gercek_hayat/sur_02_bayat_yetenek_kaydi_test.dart :: "SUR-02: stale call-e2ee-v1 capability against old APK does not ring for 60s"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/sur_02_bayat_yetenek_kaydi_test.dart`
- Çalıştırma: 3/3 kaldı
- Beklenen: Arayan 60 saniye "çalıyor" görmez; arama başarısız biter ya da düz yola düşer (öneri).
- Gözlenen: Bayat `call-e2ee-v1` kaydı varken `EncryptedCallSignaling` boş `sdp` ve dolu `e2ee` ile şifreli `sdp_offer` gönderdi; `CallManager` hemen `CallState.ringing` durumuna geçti ve 59. saniyede hâlâ `CallState.ringing` durumundaydı (`duz fallback=false`). 60. saniye dolunca arama `CallState.failed` değil `CallState.noAnswer` ile kapandı (`[CallState.initiating, CallState.ringing, CallState.noAnswer]`).
- Neden: `lib/src/media/call_manager.dart:728-729` teklif sokete yazıldığı anda karşı taraftan herhangi bir `RINGING` veya yetenek doğrulaması beklemeden `CallState.ringing` durumuna geçip 60 saniyelik `_startRingTimeout()` başlatıyor; `lib/src/media/peer_capabilities.dart:38-50` ise bayat yeteneği yalnızca karşı taraftan yeni bir teslim makbuzu geldiğinde siliyor. Şifreli teklifi açamayan eski APK yanıt vermediği için ne düz yola düşüş ne de erken hata tetikleniyor.
- Kullanıcıya etkisi: Karşı taraf eski APK'ya döndüyse ve arayanın cihazında bayat `call-e2ee-v1` kaydı kaldıysa, arananın telefonu hiç çalmadığı hâlde arayan 60 saniye boyunca "çalıyor" ekranı görür ve çağrı sonunda "cevap yok" diye kapanır.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/sur_02_bayat_yetenek_kaydi_test.dart
  00:00 +0: SUR-02: stale call-e2ee-v1 capability against old APK does not ring for 60s
  00:00 +0 -1: SUR-02: stale call-e2ee-v1 capability against old APK does not ring for 60s [E]
    Expected: true
      Actual: <false>
    59. saniyede durum=CallState.ringing, duz fallback=false, tum durumlar=[CallState.initiating, CallState.ringing, CallState.noAnswer] (arayan 60 sn boyunca caliyor gordu)

    package:matcher                                             expect
    package:flutter_test/src/widget_tester.dart 473:18          expect
    qa/gercek_hayat/sur_02_bayat_yetenek_kaydi_test.dart 106:9  main.<fn>.<fn>
    package:fake_async/fake_async.dart 182:47                   FakeAsync.run.<fn>.<fn>
    dart:async                                                  runZoned
  ```
- Not: `(öneri)` ölçütüne göre yazılmıştır. Ürünün mevcut davranışı: yetenek kaydı varsa her zaman şifreli teklif gönderilir (sunucunun düz yola zorlamasına karşı güvenlik kuralı gereği otomatik düz düşüş yoktur) ve `CallManager` 60 saniye boyunca `CallState.ringing` gösterip sonunda `CallState.noAnswer` durumuna geçer. Ürün kararı olarak ya erken yanıt/çalma zaman aşımı (`failed`) ya da açık kullanıcı uyarısı değerlendirilmelidir.

### SUR-03
- Durum: GECTI
- Test: qa/gercek_hayat/sur_03_ipucu_anahtarsiz_push_test.dart :: "SUR-03: hintless securechat_wake_v2 push wakes signaling and rings on queued offer within TTL" ve server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/FcmPushSenderTest.kt :: "legacy registrations omit k but encryption errors never send a hintless fallback"
- Tür: yeni (istemci uyandırma+kuyruk boşaltma) + mevcut (sunucu `k` alansız push)
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/sur_03_ipucu_anahtarsiz_push_test.dart` ve `(cd /home/user497/securechat/flutter_securechat/server_hardened && ./gradlew :signaling-server:test --tests "com.securechat.signaling.FcmPushSenderTest.legacy registrations omit k*" --no-daemon --console=plain)`
- Çalıştırma: 3/3 geçti (istemci yeni test); 1/1 geçti (sunucu mevcut test)
- Beklenen: Alıcının sunucuda push ipucu anahtarı yokken push `k` alanı olmadan gider; alıcı kuyruğu boşaltınca teklif ömrü içinde çalar.
- Gözlenen: Sunucu tarafında `pushHintKey == null` olan kayıt için FCM veri yükü yalnızca `{"type": "securechat_wake_v2"}` anahtarını içerdi (`k` alanı yok). İstemci tarafında `k` alanı olmayan `securechat_wake_v2` olayı `PushCoordinator` üzerinden sinyal bağlantısını açtı, 15 saniye yaşındaki (60 saniyelik ömür içindeki) kuyruklu `sdp_offer` teslim edildi ve `CallManager` `CallState.ringing` durumuna geçerek yerel gelen arama bildirimini tetikledi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/sur_03_ipucu_anahtarsiz_push_test.dart
  00:00 +0: SUR-03: hintless securechat_wake_v2 push wakes signaling and rings on queued offer within TTL
  PUSH-REGISTRATION hint_submitted
  00:00 +1: All tests passed!
  > Task :signaling-server:test
  BUILD SUCCESSFUL in 6s
  ```
- Not: `SecureChatFirebaseMessagingReceiver.kt:21-25` `k` alanı yokken erken yerel arama yüzeyi açmaz (`wake_no_hint` loglayıp `super.onReceive` ile FlutterFire'a devreder); çalma, Dart tarafının uyandırmayla soketi bağlayıp kuyruktaki teklifi almasıyla gerçekleşir.

### SUR-04
- Durum: GECTI
- Test: qa/gercek_hayat/sur_04_taninmayan_sinyal_turu_test.dart :: "SUR-04: unknown signal frame type causes no crash and subsequent message and call signals are processed"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/sur_04_taninmayan_sinyal_turu_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Tanınmayan `type` değeri taşıyan çerçevede çökme olmaz, sonraki sinyaller işlenir.
- Gözlenen: `type: "future_protocol_v99_event"` içeren ham çerçeve `UnknownSignalMessage` olarak çözüldü; `IncomingMessageHandler`, `EncryptedCallSignaling` ve `CallManager` aktifken hatta verildiğinde hiçbir hata/çökme oluşmadı. Hemen ardından gelen şifreli sohbet mesajı veritabanına kaydedildi ve ardından gelen `sdp_offer` çağrıyı `CallState.ringing` durumuna geçirdi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/sur_04_taninmayan_sinyal_turu_test.dart
  00:00 +0: SUR-04: unknown signal frame type causes no crash and subsequent message and call signals are processed
  00:00 +1: All tests passed!
  ```
- Not: Mevcut `test/services_test.dart:103` yalnızca çözümlemeyi (`SignalMessage.decode`) test ediyordu; bu yeni test tüm canlı sinyal hattının (mesaj + arama) kesilmediğini doğruladı.

### SUR-05
- Durum: KALDI
- Test: qa/gercek_hayat/sur_05_eski_libsignal_groupsk_zarfi_test.dart :: "SUR-05: legacy libsignal envelope and GROUPSK show undecryptable notice and request session reset"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/sur_05_eski_libsignal_groupsk_zarfi_test.dart`
- Çalıştırma: 3/3 kaldı
- Beklenen: libsignal dönemi zarfı ya da `GROUPSK` geldiğinde çökme olmaz; "çözülemedi" görünür, oturum yenileme istenir.
- Gözlenen: `E2EE:v1:SIGNAL_PREKEY:...` birebir zarfı ve `GROUPSK:v2:<token>:...` grup zarfı geldiğinde uygulama çökmedi ve her iki sohbette `onUndecryptableMessage` / `SecurityNoticeService.messageUnreadable` çalıştırılarak "çözülemedi" sistem bildirimi yazıldı. Ancak gönderene hiçbir `session_reset_request` gönderilmedi (`giden kontrol sayisi=0`).
- Neden: `lib/src/crypto/vodozemac/vodozemac_crypto_service.dart:365-367` (`decryptDirect`) ve `:651-653` (`decryptGroup`) `OLM:v1:` / `MEGOLM:v1:` dışındaki eski zarflar için `SignalSessionUnusableException` yerine `FormatException` fırlatıyor. `lib/src/incoming/incoming_message_handler.dart:566` (`_recoverFromDecryptFailure`) ise `if (error is! SignalSessionUnusableException) return;` diyerek oturum yenileme adımından çıkıyor.
- Kullanıcıya etkisi: Eski sürüm veya bozuk oturumdan libsignal/`GROUPSK` biçiminde zarf alan cihazda yalnızca "çözülemedi" uyarısı görünür; otomatik oturum yenileme isteği gitmediği için karşı taraf eski oturum/anahtarla göndermeyi sürdürebilir ve konuşma kendiliğinden onarılmaz.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/sur_05_eski_libsignal_groupsk_zarfi_test.dart
  00:00 +0: SUR-05: legacy libsignal envelope and GROUPSK show undecryptable notice and request session reset
  00:00 +0 -1: SUR-05: legacy libsignal envelope and GROUPSK show undecryptable notice and request session reset [E]
    Expected: non-empty
      Actual: WhereTypeIterable<SessionResetRequestSignal>:[]
    libsignal veya GROUPSK zarfi geldiginde oturum yenileme (session_reset_request) istenmeli; giden kontrol sayisi=0

    package:matcher                                                      expect
    package:flutter_test/src/widget_tester.dart 473:18                   expect
    qa/gercek_hayat/sur_05_eski_libsignal_groupsk_zarfi_test.dart 170:7  main.<fn>

  00:00 +0 -1: Some tests failed.
  ```
- Not: Gerçek vodozemac yerel kütüphanesi (`VodozemacCryptoService`) ile test edildi. `GROUPSK:v2:` yönlendirme belirteci (`groupRoutingTokenFromEnvelope`) doğru grubu buldu; başarısızlık yalnızca oturum yenileme isteğinin hiç çıkmamasından kaynaklandı.

### SUR-06
- Durum: GECTI
- Test: qa/gercek_hayat/sur_06_sema_1_22_gecis_test.dart :: "SUR-06: every Room schema from v1 to v22 migrates and preserves conversations, messages, contacts and call logs"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/sur_06_sema_1_22_gecis_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Şema 1'den 22'ye her sürümden güncele geçişte sohbet, kişi ve arama kayıtları korunur.
- Gözlenen: `../storage/schemas/com.securechat.storage.SecureChatDatabase/1.json`..`22.json` dosyalarının her biri okunup o şemadaki birebir tablo ve sütunlara uygun Room dışa aktarımı üretilerek `LegacyRoomImporter` ile taze `SecureChatDatabase`'e aktarıldı. 22 sürümün tamamında sohbetler, mesajlar, kişiler ve `call_log` tablosunun bulunduğu `v8..v22` sürümlerinde arama kayıtları eksiksiz korundu.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/sur_06_sema_1_22_gecis_test.dart
  00:00 +0: SUR-06: every Room schema from v1 to v22 migrates and preserves conversations, messages, contacts and call logs
  00:00 +1: All tests passed!
  ```
- Not: Mevcut `test/legacy_room_migration_test.dart` (6/6 geçti) yalnızca şema 1 (sohbet+mesaj) ve şema 22'yi kapsıyordu; şema 2..21 için kapsam bu yeni testle doğrulandı. `call_log` tablosu Room şemasına `v8`'de eklendiğinden `v1..v7` için boş, `v8..v22` için 1 kayıt doğrulandı.

### SUR-07
- Durum: GECTI
- Test: qa/gercek_hayat/sur_07_sifreleme_gecisi_yarida_kesilme_test.dart :: "SUR-07: interrupted migration finishes on restart and preserves a single Olm account identity"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/sur_07_sifreleme_gecisi_yarida_kesilme_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Şifreleme geçişi ortasında süreç durduğunda yeniden açılışta geçiş tamamlanır ve hesap anahtarı tek kalır.
- Gözlenen: İki kesinti noktası test edildi: (1) eski libsignal tabloları kısmen temizlenip geçiş işareti (`vodozemac_migration_v1`) yazılmadan süreç durdu; yeniden açılışta `VodozemacMigration.runIfNeeded()` kalan kripto durumunu temizleyip geçişi tamamladı ve mesaj geçmişini korudu. (2) Olm hesabı oluştuktan sonra işaret eksik kalarak yeniden açılış yapıldığında `runIfNeeded()` var olan Olm hesabını silmedi, işareti tamamladı ve `ed25519`/`curve25519` kimlik anahtarları birebir tek kaldı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/sur_07_sifreleme_gecisi_yarida_kesilme_test.dart
  00:00 +0: SUR-07: interrupted migration finishes on restart and preserves a single Olm account identity
  00:00 +1: All tests passed!
  ```
- Not: Veritabanı her kesinti noktasında gerçekten kapatılıp diskteki şifreli dosyadan yeniden açılarak test edildi.

### SUR-08
- Durum: GECTI
- Test: qa/gercek_hayat/sur_08_grup_dolgu_yetenegi_eksik_uye_test.dart :: "SUR-08: group message omits padding when one member lacks pad-v1 and all members read exact plaintext"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/sur_08_grup_dolgu_yetenegi_eksik_uye_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Grupta bir üye dolgu yeteneği (`pad-v1`) bildirmemişken mesaj dolgusuz gider, tüm üyeler okur.
- Gözlenen: 3 üyeli grupta (`alice`, `bob`, `carol`) yalnızca `bob` `pad-v1` bildirmişken `paddingPolicies` ile bağlı `VodozemacCryptoService.encryptGroup` mesajı dolgusuz (`\u0000P1:` başlığı ve NUL baytları olmadan) şifreledi. Yeni sürüm `bob` normal `decryptGroup` ile, eski sürüm `carol` ise dolgu sökücü olmadan ham Megolm çözümüyle tam düz metni (`"evet"`) okudu. Kontrol adımında `carol` da `pad-v1` bildirince dolgunun (`\u0000P1:`) devreye girdiği doğrulandı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/sur_08_grup_dolgu_yetenegi_eksik_uye_test.dart
  00:00 +0: SUR-08: group message omits padding when one member lacks pad-v1 and all members read exact plaintext
  00:00 +1: All tests passed!
  ```
- Not: Mevcut `test/plaintext_padding_test.dart` yalnızca dolgu/sökme işlevlerini birim düzeyinde test ediyordu; bu yeni test `paddingPolicies` + `PeerCapabilities` + gerçek Megolm grup şifrelemesini uçtan uca doğruladı.

### AG-01
- Durum: KALDI
- Test: qa/gercek_hayat/ag_01_rehber_zaman_asimi_yeniden_deneme_test.dart :: "AG-01: rehber eslemesi zaman asimina dustukten sonra ekrandan cikilmadan baglanti gelince kendiliginden yeniden denenir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ag_01_rehber_zaman_asimi_yeniden_deneme_test.dart`
- Çalıştırma: 3/3 kaldı
- Beklenen: Rehber eşlemesi zaman aşımına düştükten sonra ekrandan çıkılmadan bağlantı geri geldiğinde eşleme kendiliğinden yeniden denenir (öneri).
- Gözlenen: İlk eşleme `TimeoutException` ile başarısız olduktan sonra ağ izleyici (`SystemNetworkMonitor`) Wi-Fi durumuna ve sinyal kanalı (`InMemorySignalingService`) bağlı duruma geçti, ancak `ContactsScreen` üzerinde kalındığı ve 30 saniye beklendiği hâlde ikinci bir eşleme isteği hiç atılmadı (`api.calls == 1`). Ürün şu an yalnızca kullanıcı yenile/tekrar dene düğmesine bastığında, sekmeyi kapatıp yeniden açtığında veya uygulamayı arka plandan öne getirdiğinde (`didChangeAppLifecycleState`) yeniden deniyor.
- Neden: `lib/src/features/contacts/contacts_screen.dart:423-456` içindeki `_syncContacts` yalnızca `PrivateDirectoryException` ve `retryAfter != null` durumunda zamanlayıcı kuruyor; `ContactsScreen` ne `AppContainer.networkRuntime?.monitor.changes` akışını ne de `signaling.statuses` akışını dinliyor.
- Kullanıcıya etkisi: Zayıf çekim veya geçici kesinti anında Rehber ekranını açan kullanıcı bağlantı geri gelse bile ekranda hata kartıyla takılı kalır; elle yenilemedikçe veya ekrandan çıkıp geri girmedikçe rehberi güncellenmez.
- Kanıt:
  ```
  The following TestFailure was thrown running a test:
  Expected: a value greater than or equal to <2>
    Actual: <1>
     Which: is not a value greater than or equal to <2>
  Baglanti geri geldiginde ContactsScreen eslemeyi kendiliginden yeniden denemeli.

  This was caught by the test expectation on the following line:
    file:///home/user497/securechat/flutter_securechat/qa/gercek_hayat/ag_01_rehber_zaman_asimi_yeniden_deneme_test.dart line 184
  00:01 +0 -1: AG-01: rehber eslemesi zaman asimina dustukten sonra ekrandan cikilmadan baglanti gelince kendiliginden yeniden denenir [E]
    Test failed. See exception logs above.
  00:01 +0 -1: Some tests failed.
  ```
- Not: Beklenen sonuç `(öneri)` niteliğindedir; mevcut davranış hata kartında elle "Tekrar dene" düğmesi ve `429 Retry-After` için otomatik zamanlayıcı sunmakla sınırlıdır.

### AG-02
- Durum: GECTI
- Test: qa/gercek_hayat/ag_02_429_bekleme_suresi_yeniden_baslatma_test.dart :: "AG-02 (HTTP + disk): sunucu 429 + Retry-After veritabani yeniden acildiginda sure dolmadan istek atilmasini engeller" & "AG-02: 429 bekleme suresi uygulama yeniden baslatildiginda korunur, sure dolmadan istek yok, dolunca kendiliginden denenir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ag_02_429_bekleme_suresi_yeniden_baslatma_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Sunucu 429 ve bekleme süresi döndüğünde uygulama yeniden başlasa bile süre dolmadan istek atılmaz, süre dolunca kendiliğinden yeniden denenir.
- Gözlenen: Yerel HTTP sunucusundan dönen `429` ve `Retry-After` başlığı `PrivateContactDiscoveryApi` tarafından ayrıştırılıp `ContactService` tarafından SQLCipher `cryptoState` tablosuna (`directory-sync-retry-until:<userId>`) kaydedildi. Veritabanı kapatılıp yeniden açıldığında ve `ContactsScreen` yeniden bağlandığında kalan süre boyunca sunucuya hiç istek gitmedi (`api.calls == 1`); kalan süre dolduğunda kullanıcı etkileşimi olmadan otomatik yeniden deneme tetiklendi (`api.calls == 2`) ve kayıtlı kişi ekranda göründü.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ag_02_429_bekleme_suresi_yeniden_baslatma_test.dart
  00:00 +0: AG-02 (HTTP + disk): sunucu 429 + Retry-After veritabani yeniden acildiginda sure dolmadan istek atilmasini engeller
  00:00 +1: AG-02: 429 bekleme suresi uygulama yeniden baslatildiginda korunur, sure dolmadan istek yok, dolunca kendiliginden denenir
  00:01 +2: All tests passed!
  ```
- Not: Süre dolunca kendiliğinden yeniden deneme zamanlayıcısı `ContactsScreen` (`lib/src/features/contacts/contacts_screen.dart:444-455`) aktif ve uygulama ön plandayken (`AppLifecycleState.resumed`) çalışır; `ContactsScreen` açılmadan arka planda bağımsız bir zamanlayıcı çalışmaz.

### AG-03
- Durum: GECTI
- Test: qa/gercek_hayat/ag_03_dolu_liste_esleme_hatasi_test.dart :: "AG-03: dolu listeyle esleme hataya dustugunde onceki kisiler veritabaninda ve ekranda silinmez"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ag_03_dolu_liste_esleme_hatasi_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Dolu listeyle eşleme hataya düştüğünde önceki kişiler silinmez.
- Gözlenen: Başarılı eşleme sonrası veritabanında ve `ContactsScreen` üzerinde bulunan 2 rehber kişisi ile 1 manuel kişi, zorla yenileme sırasında önce HTTP 503 (`PrivateDirectoryException`), ardından `TimeoutException` oluşmasına rağmen hem SQLCipher veritabanında hem ekranda eksiksiz korundu.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ag_03_dolu_liste_esleme_hatasi_test.dart
  00:00 +0: AG-03: dolu listeyle esleme hataya dustugunde onceki kisiler veritabaninda ve ekranda silinmez
  00:01 +1: All tests passed!
  ```
- Not: Mevcut `test/contacts_search_empty_state_test.dart` yalnızca sahte `ContactService` ile arayüz davranışını ölçtüğü için gerçek `ContactService` + `SecureChatDatabase` + `ContactsScreen` birleşimi yeni testle doğrulandı.

### AG-04
- Durum: GECTI
- Test: qa/gercek_hayat/ag_04_soket_kapanirken_mesaj_test.dart :: "AG-04: mesaj sokete yazilirken kanal kapanip yeniden baglaninca alicida tam bir kez gorunur"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ag_04_soket_kapanirken_mesaj_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Mesaj sokete yazılırken kanal kapandığında mesaj alıcıda tam bir kez görünür.
- Gözlenen: Gerçek Vodozemac şifrelemesi, yerel WebSocket sunucusu, `WebSocketSignalingService`, `SendMessageUseCase`, `OfflineMessageQueue` ve `IncomingMessageHandler` ile her iki alt durum da doğrulandı: (A) sunucu çerçeveyi iletmeden soketi kapattığında yeniden bağlantıda kuyruktan iletilerek alıcıda 1 kez göründü; (B) sunucu çerçeveyi deterministik `deliveryToken` ile alıcıya iletip gönderenin soketini hemen kapattığında ve ilk `DELIVERED` makbuzu düştüğünde gönderen aynı zarfı yeniden yolladı, alıcı `processed-delivery` kaydıyla tekilleştirerek şifre çözme hatası vermeden mesajı yine tam 1 kez gösterdi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ag_04_soket_kapanirken_mesaj_test.dart
  00:00 +0: AG-04: mesaj sokete yazilirken kanal kapanip yeniden baglaninca alicida tam bir kez gorunur
  00:04 +1: All tests passed!
  ```
- Not: Yerel WebSocket aktarımı, gerçek sunucunun (`ConnectionManager.kt:712`) gönderenin `deliveryId` alanından deterministik 43 karakterlik `deliveryToken` türetme sözleşmesini taklit edecek biçimde kurulmuştur.

### AG-05
- Durum: GECTI
- Test: qa/gercek_hayat/ag_05_anahtar_yayini_ilk_yanit_kaybi_test.dart :: "AG-05: anahtar yayininda ilk yanit kaybolunca ayni anahtar grubu tekrar gonderilir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ag_05_anahtar_yayini_ilk_yanit_kaybi_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Anahtar yayınında ilk yanıt kaybolduğunda aynı anahtar grubu tekrar gönderilir.
- Gözlenen: Yerel HTTP sunucusu ilk POST gövdesini tamamen okuyup yanıt yazmadan TCP soketini kopardığında (`detachSocket` + `destroy`), `OlmPreKeyPublisher.publishIfNeeded()` istisna fırlattı ve `pendingUpload` kaydını temizlemedi. Veritabanı kapatılıp yeniden açıldıktan sonraki ikinci çağrıda ham JSON gövdesi, `olmPublication`, kimlik/imza anahtarları, fallback anahtarı ve tüm tek kullanımlık anahtarlar ilk gönderimle birebir aynı şekilde tekrar gönderildi; üçüncü çağrı gereksiz yükleme yapmadı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ag_05_anahtar_yayini_ilk_yanit_kaybi_test.dart
  00:00 +0: AG-05: anahtar yayininda ilk yanit kaybolunca ayni anahtar grubu tekrar gonderilir
  SC-PREKEY published
  00:00 +1: All tests passed!
  ```
- Not: Mevcut `qa/delivery_consistency_test.dart` ilk denemede HTTP 503 döndürüyordu; bu yeni test doğrudan yanıtsız kopan soket (yanıt kaybı) ve yeniden açılan veritabanı koşulunu ölçmektedir.

### AG-06
- Durum: GECTI
- Test: qa/gercek_hayat/ag_06_cevrimdisi_50_mesaj_sira_test.dart :: "AG-06: baglanti yokken yazilan 50 mesaj baglanti gelince yazildigi sirayla ulasir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ag_06_cevrimdisi_50_mesaj_sira_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Bağlantı yokken yazılan 50 mesaj yazıldığı sırayla ulaşır.
- Gözlenen: Bağlantı yokken `SendMessageUseCase` + `OfflineMessageQueue` + Vodozemac şifrelemesi ile 50 mesaj (`cevrimdisi-mesaj-00` .. `cevrimdisi-mesaj-49`) diskteki SQLCipher giden kutusuna yazıldı, veritabanı kapatılıp yeniden açıldı ve yerel WebSocket bağlantısı kuruldu. 50 mesajın tamamı hem alıcı `IncomingMessageHandler.acceptedMessages` akışına hem alıcı veritabanına tam `00..49` sırasıyla ulaştı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ag_06_cevrimdisi_50_mesaj_sira_test.dart
  00:00 +0: AG-06: baglanti yokken yazilan 50 mesaj baglanti gelince yazildigi sirayla ulasir
  00:00 +1: All tests passed!
  ```
- Not: Çevrimdışı yazım aşamasında `SendMessageUseCase`'in her çağrıda `WebSocketSignalingService.ensureConnected` üzerinde 8 saniye beklemesini önlemek için çevrimdışı `InMemorySignalingService` kullanılmış, ardından veritabanı diskten yeniden açılarak gerçek `WebSocketSignalingService` ile yerel WebSocket sunucusuna boşaltılmıştır.

### AG-07
- Durum: GECTI
- Test: qa/gercek_hayat/ag_07_server_shutdown_yeniden_baglanma_test.dart :: "AG-07: server_shutdown sinyali sonrasi artan araliklarla yeniden baglanir, istek firtinasi olmaz"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ag_07_server_shutdown_yeniden_baglanma_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: `server_shutdown` sinyali alındığında istemci artan aralıklarla yeniden bağlanır ve istek fırtınası oluşmaz.
- Gözlenen: Sunucu `server_shutdown` gönderip soketi 1001 koduyla kapattıktan sonra ilk 5+2 saniyelik pencerede (`>= 6500 ms`) hiç bağlantı isteği atılmadı. Sonraki başarısız 503 denemelerinde bekleme aralıkları üstel olarak arttı (`~4 sn`, ardından `~8 sn`, `gap3 > gap2`), ~20 saniyelik kesintide toplam yalnızca 3 yeniden bağlanma denemesi yapıldı (`telemetry.current.reconnectAttempts == 3`) ve 3. denemede bağlantı temiz biçimde kuruldu.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ag_07_server_shutdown_yeniden_baglanma_test.dart
  00:00 +0: AG-07: server_shutdown sinyali sonrasi artan araliklarla yeniden baglanir, istek firtinasi olmaz
  00:20 +1: All tests passed!
  ```
- Not: Yok.

### ARK-12
- Durum: GECTI
- Test: test/push_module_test.dart :: "push coordinator registers, refreshes, wakes socket and unregisters"
- Tür: mevcut
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded --plain-name "push coordinator registers, refreshes, wakes socket and unregisters" test/push_module_test.dart`
- Çalıştırma: 1/1 geçti (mevcut test)
- Beklenen: Push jetonu yenilendiğinde yeni jeton sunucuya kaydolur.
- Gözlenen: `PushCoordinator` ilk kayıttan sonra `transport.refresh('<gizlendi>')` olayı aldığında yerel HTTP sunucusuna ikinci `/api/v1/fcm/register` isteğini gönderdi ve oturumdaki `pushToken` değerini yeni jetonla güncelledi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/test/push_module_test.dart
  00:00 +0: push coordinator registers, refreshes, wakes socket and unregisters
  PUSH-REGISTRATION hint_submitted
  PUSH-REGISTRATION hint_submitted
  00:00 +1: All tests passed!
  ```
- Not: Mevcut test doğrudan yenileme akışını yerel döngü HTTP sunucusuyla çalıştırmaktadır.

### ARK-13
- Durum: GECTI
- Test: qa/gercek_hayat/ark_13_izin_jeton_sunucu_ayrimi_test.dart :: "ARK-13a: permission granted with delayed token tracks all three states separately and recovers" ve "ARK-13b: permission granted and token present while server registration fails tracks states separately and recovers"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ark_13_izin_jeton_sunucu_ayrimi_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: İzin verilmiş, jeton gecikiyor ya da sunucu kaydı düşüyorken üç durum ayrı izlenir ve kayıt toparlanır.
- Gözlenen: (a) İzin verilip jeton henüz `null` iken `permissionGranted=true`, `registered=false`, `session.pushToken=null`, `session.pushRegisteredAt=null` ve `push.token-unavailable` kaydedildi; jeton sonradan gelince izin tekrar sorulmadan (`permissionRequests == 1`) sunucu kaydı tamamlandı. (b) İzin verilip jeton mevcutken sunucu HTTP 500 döndüğünde `permissionGranted=true`, `session.pushToken` dolu, `registered=false` ve `session.pushRegisteredAt=null` olarak üç durum ayrı izlendi; yeniden denemede sunucu 200 dönünce izin tekrar sorulmadan kayıt toparlandı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ark_13_izin_jeton_sunucu_ayrimi_test.dart
  00:00 +0: ARK-13a: permission granted with delayed token tracks all three states separately and recovers
  PUSH-FAIL [push.token-unavailable]: StateError
  PUSH-REGISTRATION hint_submitted
  00:00 +1: ARK-13b: permission granted and token present while server registration fails tracks states separately and recovers
  PUSH-REGISTRATION request_rejected
  PUSH-REGISTRATION hint_submitted
  00:00 +2: All tests passed!
  ```
- Not: Mevcut `test/push_module_test.dart:85` yalnızca geciken jeton dalını kapsıyordu; bu yeni test sunucu kaydının düşüp toparlanması dalını ve üç durumun ayrımını birlikte doğruladı.

### ARA-01
- Durum: KALDI
- Test: qa/gercek_hayat/ara_01_es_zamanli_teklif_glare_test.dart :: "ARA-01: iki arama yoneticisi ayni anda teklif gonderdiginde tek arama kurulur ya da iki taraf tutarli mesgul gorur"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ara_01_es_zamanli_teklif_glare_test.dart`
- Çalıştırma: 3/3 kaldı
- Beklenen: Tek arama kurulur ya da iki taraf tutarlı "meşgul" görür.
- Gözlenen: İki taraf da `CallDirection.outgoing` ve `CallState.ringing` durumunda takılı kaldı; karşı tarafa hiçbir `BUSY` veya başka `CallControlSignal` gönderilmedi ve tek bir arama kurulmadı.
- Neden: `lib/src/media/call_manager.dart:1314-1330` içinde mevcut aktif/çalan birebir oturumdaki `peerId` gelen teklifin `senderId`'siyle eşleştiğinde (`_hasLiveCall && current?.isGroupCall == false && current?.peerId == signal.senderId`), oturumun giden (`outgoing`) olup olmadığına bakılmaksızın teklif sessizce `return` ile atılıyor; ne glare çözümlemesi (tie-break) yapılıyor ne de `BUSY` gönderiliyor.
- Kullanıcıya etkisi: İki kullanıcı tam aynı anda birbirini aradığında ikisinin telefonu da 60 saniyelik zaman aşımına kadar boşa çalar; ne görüşme bağlanır ne de "meşgul" bilgisi gösterilir.
- Kanıt:
  ```
  00:00 +0: ARA-01: iki arama yoneticisi ayni anda teklif gonderdiginde tek arama kurulur ya da iki taraf tutarli mesgul gorur
  00:00 +0 -1: ARA-01: iki arama yoneticisi ayni anda teklif gonderdiginde tek arama kurulur ya da iki taraf tutarli mesgul gorur [E]
    Expected: true
      Actual: <false>
    Es zamanli teklif (glare) durumunda ya tek arama kurulmali ya da iki taraf tutarli BUSY gormeli; gozlenen: alice=(CallDirection.outgoing, CallState.ringing), bob=(CallDirection.outgoing, CallState.ringing), controls=[]

    package:matcher                                                 expect
    package:flutter_test/src/widget_tester.dart 473:18              expect
    qa/gercek_hayat/ara_01_es_zamanli_teklif_glare_test.dart 121:7  main.<fn>

  00:00 +0 -1: Some tests failed.
  ```
- Not: Ürün kararı olarak kullanıcı kimliğine göre deterministic tie-break ile tek çağrı kurmak ya da her iki tarafa `BUSY` göndermek seçilebilir.

### ARA-02
- Durum: GECTI
- Test: qa/gercek_hayat/ara_02_hangup_sonrasi_teklif_test.dart :: "ARA-02: HANGUP sonrasinda ayni teklif yeniden teslim edildiginde telefon calmaz"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ara_02_hangup_sonrasi_teklif_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Telefon çalmaz.
- Gözlenen: Hem çalarken `HANGUP` ile kapanan bir aramanın aynı teklifi yeniden teslim edildiğinde hem de `HANGUP` tekliften önce gelip teklif ardından teslim edildiğinde `_cancelledOffers` ve `callLogs` korumaları devreye girerek yeni oturum açılmadı ve native çalma tetiklenmedi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ara_02_hangup_sonrasi_teklif_test.dart
  00:00 +0: ARA-02: HANGUP sonrasinda ayni teklif yeniden teslim edildiginde telefon calmaz
  00:00 +1: All tests passed!
  ```
- Not: `test/media_module_test.dart:253` yalnızca tekliften önce gelen `HANGUP` durumunu ölçüyordu; bu yeni test ek olarak çalan çağrının `HANGUP` ile kapatılıp aynı teklifin yeniden teslim edilmesi akışını da doğrular.

### ARA-03
- Durum: KALDI
- Test: qa/gercek_hayat/ara_03_eski_teklif_61sn_test.dart :: "ARA-03: 61 saniye eski teklif telefonu caldirmaz ve cevapsiz arama kaydi dusurur"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ara_03_eski_teklif_61sn_test.dart`
- Çalıştırma: 3/3 kaldı
- Beklenen: Çalmaz, cevapsız arama kaydı düşer.
- Gözlenen: Telefon çalmadı (`currentSession == null`, `native.reported` boş), ancak `callLogs` veritabanına hiçbir cevapsız arama kaydı yazılmadı ve `MissedCallTracker` bildirimi tetiklenmedi (`callLogs=0, presenter=0`).
- Neden: `lib/src/media/call_manager.dart:1307-1311` (`DateTime.now().difference(signal.timestamp) > const Duration(seconds: 60)`) koşulunda 60 saniyeden eski teklif herhangi bir `callLogs` yazımı veya `missedCalls` çağrısı yapılmadan doğrudan `return` ile atılıyor.
- Kullanıcıya etkisi: Arayanın ayrı `MissedCallSignal` göndermediği (örneğin bağlantı kopması, süreç kapanması veya eski sürüm istemci) durumlarda alıcıya 61 saniyeden geç ulaşan teklif sessizce kaybolur; kullanıcı arandığını hiç görmez.
- Kanıt:
  ```
  00:00 +0: ARA-03: 61 saniye eski teklif telefonu caldirmaz ve cevapsiz arama kaydi dusurur
  00:00 +0 -1: ARA-03: 61 saniye eski teklif telefonu caldirmaz ve cevapsiz arama kaydi dusurur [E]
    Expected: an object with length of <1>
      Actual: []
       Which: has length of <0>
    61 saniye eski teklif sessizce atilmak yerine cevapsiz arama kaydi dusurmeli; gozlenen callLogs=0, presenter=0

    package:matcher                                         expect
    package:flutter_test/src/widget_tester.dart 473:18      expect
    qa/gercek_hayat/ara_03_eski_teklif_61sn_test.dart 91:7  main.<fn>

  00:00 +0 -1: Some tests failed.
  ```
- Not: Normal zaman aşımında arayan taraf ayrıca şifreli `MissedCallSignal` gönderir (bkz. ARA-06), ancak tek başına 61 saniye eski `sdp_offer` tesliminde `CallManager` cevapsız arama kaydı üretmez.

### ARA-04
- Durum: GECTI
- Test: qa/gercek_hayat/ara_04_ret_sonrasi_yeni_arama_test.dart :: "ARA-04: ret sonrasinda 5 saniye sonra ayni kisiden gelen farkli arama calar"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ara_04_ret_sonrasi_yeni_arama_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: İkinci arama çalar.
- Gözlenen: İlk arama `rejectCall()` ile reddedilip `REJECT` sinyali gönderildikten 5 saniye sonra aynı kişiden farklı `callId`/`offerRef` ile gelen ikinci teklif `CallState.ringing` durumuna geçti, native arama ekranını açtı ve ikinci arama için `RINGING` gönderdi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ara_04_ret_sonrasi_yeni_arama_test.dart
  00:00 +0: ARA-04: ret sonrasinda 5 saniye sonra ayni kisiden gelen farkli arama calar
  00:05 +1: All tests passed!
  ```
- Not: Test gerçek 5 saniye bekleyerek `terminalVisibility` (900ms) sonrası tam akışı ölçer.

### ARA-05
- Durum: GECTI
- Test: server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Ara05Alici40SaniyeBaglantiTest.kt :: "ARA-05 alici 40inci saniyede baglandiginda arayan hala ariyorken sdp_offer teslim edilir"
- Tür: yeni
- Komut: `(cd server_hardened && ./gradlew :signaling-server:test --rerun --tests "com.securechat.signaling.gercekhayat.Ara05Alici40SaniyeBaglantiTest" --no-daemon)`
- Çalıştırma: 3/3 geçti
- Beklenen: Telefon çalar.
- Gözlenen: Arayan aktif arama oturumundayken 40 saniye önce kuyruğa alınmış `sdp_offer` çerçevesi, alıcı 40. saniyede arama yetenekli WebSocket bağlantısı açtığında sunucu tarafından düşürülmeden teslim edildi (`ConnectionManager.kt:1137` sınırı `60_000L` ms; istemci tarafı `call_manager.dart:1310` ve `encrypted_call_signaling.dart:266` da 60 saniye kabul eder).
- Kanıt:
  ```
  > Task :signaling-server:testClasses UP-TO-DATE
  > Task :signaling-server:test
  BUILD SUCCESSFUL in 10s
  8 actionable tasks: 2 executed, 6 up-to-date
  EXIT=0
  <?xml version="1.0" encoding="UTF-8"?>
  <testsuite name="com.securechat.signaling.gercekhayat.Ara05Alici40SaniyeBaglantiTest" tests="1" skipped="0" failures="0" errors="0" timestamp="2026-12-08T11:52:06" hostname="user497-MS-7C80" time="1.203">
    <properties/>
    <testcase name="ARA-05 alici 40inci saniyede baglandiginda arayan hala ariyorken sdp_offer teslim edilir()" classname="com.securechat.signaling.gercekhayat.Ara05Alici40SaniyeBaglantiTest" time="1.203"/>
  ```
- Not: `ConnectionManager.kt:1121` yorum satırında 30 saniye yazmasına karşın gerçek kod 60 saniye (`60_000L`) kullandığı için 40. saniyedeki bağlantı teklifi eksiksiz alır.

### ARA-06
- Durum: GECTI
- Test: qa/gercek_hayat/ara_06_cevrimdisi_zaman_asimi_cevapsiz_test.dart :: "ARA-06: cevrimdisi aliciya yapilan arama zaman asimina ugrayip alici sonradan baglandiginda cevapsiz arama kaydi tam bir kez duser"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ara_06_cevrimdisi_zaman_asimi_cevapsiz_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Cevapsız arama kaydı bir kez düşer.
- Gözlenen: Arayanın `ringTimeout` süresi dolunca `HANGUP` ve şifreli `MissedCallSignal` kuyruğa yazıldı; alıcı sonradan bağlanıp `HANGUP` ile (çift teslim dahil) şifreli `MissedCallSignal` zarflarını aldığında `callLogs` tablosunda tek bir `MISSED` kaydı ve tek bir bildirim oluştu, telefon çalmadı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ara_06_cevrimdisi_zaman_asimi_cevapsiz_test.dart
  00:00 +0: ARA-06: cevrimdisi aliciya yapilan arama zaman asimina ugrayip alici sonradan baglandiginda cevapsiz arama kaydi tam bir kez duser
  00:00 +1: All tests passed!
  ```
- Not: Yok.

### ARA-07
- Durum: GECTI
- Test: qa/gercek_hayat/ara_07_cift_teklif_tek_ekran_test.dart :: "ARA-07: ayni teklif hem soketten hem kuyruktan geldiginde tek arama ekrani acilir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ara_07_cift_teklif_tek_ekran_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Tek arama ekranı.
- Gözlenen: Aynı `SdpOfferSignal` isim çözümlemesi sürerken art arda iki kez ve çalma başladıktan sonra bir kez daha teslim edildiğinde yalnızca tek `CallSession` ve tek `native.reportIncoming` çağrısı oluştu; ikincil oturum açılmadı ve `BUSY` gönderilmedi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ara_07_cift_teklif_tek_ekran_test.dart
  00:00 +0: ARA-07: ayni teklif hem soketten hem kuyruktan geldiginde tek arama ekrani acilir
  00:00 +1: All tests passed!
  ```
- Not: Yok.

### ARA-08
- Durum: GECTI
- Test: test/call_busy_notification_test.dart :: "busy direct retransmissions produce one log and notification, no secondary"
- Tür: mevcut
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded test/call_busy_notification_test.dart --plain-name "busy direct retransmissions produce one log and notification, no secondary"`
- Çalıştırma: 1/1 geçti (mevcut test; tam dosya koşumu da 18/18 geçti)
- Beklenen: Arayan "meşgul" görür, alıcıda cevapsız kaydı.
- Gözlenen: Aktif birebir görüşme korunurken üçüncü kişiden (`outsider`) gelen teklife `BUSY` kontrol sinyali gönderildi, alıcıda `status='BUSY'`, `direction='INCOMING'` arama kaydı yazıldı ve `MissedCallLifecycle.triggerNow` tek kez çağrıldı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/test/call_busy_notification_test.dart
  00:00 +0: busy direct retransmissions produce one log and notification, no secondary
  00:00 +1: All tests passed!
  ```
- Not: `CallHistoryService` ve `MissedCallTracker` gelen `BUSY` kaydını cevapsız/görülmemiş arama sayacı ve sessiz cevapsız arama bildirimi olarak işler.

### ARA-09
- Durum: GECTI
- Test: test/media_module_test.dart :: "call from a blocked user never rings and gets no reply"
- Tür: mevcut
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded test/media_module_test.dart --plain-name "call from a blocked user never rings and gets no reply"`
- Çalıştırma: 1/1 geçti (mevcut test)
- Beklenen: Çalmaz, bildirim yok.
- Gözlenen: Engelli gönderenden gelen `SdpOfferSignal` oturum açmadı (`currentSession == null`), native çalma bildirimi üretmedi, bekleyen olası push çalmasını `dismissPendingIncoming` ile kapattı, karşı tarafa sinyal göndermedi ve arama geçmişine kayıt düşmedi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/test/media_module_test.dart
  00:00 +0: call from a blocked user never rings and gets no reply
  00:00 +1: All tests passed!
  ```
- Not: Yok.

### ARA-10
- Durum: KALDI
- Test: qa/gercek_hayat/ara_10_alici_saati_ileride_test.dart :: "ARA-10: alicinin saati sunucudan 90 saniye ilerideyken sifreli birebir arama teklifi calar"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ara_10_alici_saati_ileride_test.dart`
- Çalıştırma: 3/3 kaldı
- Beklenen: Telefon çalar.
- Gözlenen: Hem uçtan uca şifreli (`EncryptedCallSignaling` + `CallManager`) hem de düz `offerRef`'li (`CallManager`) yolda zaman damgası 90 saniye geride olan teklif sessizce atıldı; arama oturumu oluşmadı (`session=null`), native çalma tetiklenmedi (`nativeReported=0`) ve cevapsız arama kaydı düşmedi (`callLogs=0`).
- Neden: Sunucu gelen her çerçevenin `timestamp` alanını kendi saatiyle eziyor (`WebSocketRoutes.kt:430`), ancak alıcı tarafında hem `lib/src/media/encrypted_call_signaling.dart:264-267` hem `lib/src/media/call_manager.dart:1307-1311` teklifin yaşını `DateTime.now().difference(signal.timestamp) > const Duration(seconds: 60)` ile yerel cihaz saatine göre ölçüp 60 saniyeden eski saydığı çerçeveyi sessizce düşürüyor.
- Kullanıcıya etkisi: Cihaz saati sunucu saatinden 1 dakikadan fazla ileride olan bir telefonda hiçbir birebir arama çalmaz ve arama geçmişine dahi düşmez.
- Kanıt:
  ```
  00:00 +0: ARA-10: alicinin saati sunucudan 90 saniye ilerideyken sifreli birebir arama teklifi calar
  00:00 +0 -1: ARA-10: alicinin saati sunucudan 90 saniye ilerideyken sifreli birebir arama teklifi calar [E]
    Expected: CallState:<CallState.ringing>
      Actual: <null>
    Alici saati sunucudan 90sn ilerideyken (sunucu damgasi 90sn geride) telefon calmali; gozlenen session=null, nativeReported=0, callLogs=0

    package:matcher                                             expect
    package:flutter_test/src/widget_tester.dart 473:18          expect
    qa/gercek_hayat/ara_10_alici_saati_ileride_test.dart 110:7  main.<fn>

  00:00 +0 -1: ARA-10: alicinin saati sunucudan 90 saniye ilerideyken duz (offerRef'li) teklif de CallManager tarafindan caldirilir
  00:00 +0 -2: ARA-10: alicinin saati sunucudan 90 saniye ilerideyken duz (offerRef'li) teklif de CallManager tarafindan caldirilir [E]
    Expected: CallState:<CallState.ringing>
      Actual: <null>
    Alici saati sunucudan 90sn ilerideyken CallManager teklifi dusurmemeli; gozlenen session=null, nativeReported=0
  ```
- Not: `CallManager` ve `EncryptedCallSignaling` saat enjeksiyonu almadığından, senaryo görev notunda belirtildiği biçimde sunucu zaman damgasını `DateTime.now() - 90s` ayarlayarak eşdeğer biçimde kuruldu; iki alt testin ikisi de kalarak kod okuma kanısını doğruladı.

### ARA-11
- Durum: GECTI
- Test: qa/gercek_hayat/ara_11_ice_teklif_hangup_sirasi_test.dart :: "ARA-11: ICE adayi tekliften once, HANGUP teklifin hemen ardindan geldiginde sira korunur ve telefon yeniden calmaz"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ara_11_ice_teklif_hangup_sirasi_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Sıra korunur, telefon yeniden çalmaz.
- Gözlenen: Şifreli teklifin çözümü yapay olarak 60ms geciktirilmişken gelen `[ice_candidate, sdp_offer, call_control:HANGUP]` dizisi `EncryptedCallSignaling._tail` kuyruğundan tam aynı sırada çıktı; `HANGUP` teklifin önüne geçmedi, oturum temiz biçimde kapandı ve aynı teklifin sonraki tekrarı telefonu yeniden çaldırmadı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ara_11_ice_teklif_hangup_sirasi_test.dart
  00:00 +0: ARA-11: ICE adayi tekliften once, HANGUP teklifin hemen ardindan geldiginde sira korunur ve telefon yeniden calmaz
  00:00 +1: All tests passed!
  ```
- Not: Yok.

### ARA-12
- Durum: GECTI
- Test: qa/gercek_hayat/ara_12_acilamayan_sinyal_sonraki_teklif_test.dart :: "ARA-12: acilamayan sifreli sinyal ardindan gelen gecerli teklif islenir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub -r expanded qa/gercek_hayat/ara_12_acilamayan_sinyal_sonraki_teklif_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Sonraki teklif işlenir.
- Gözlenen: Çözülemeyen bozuk şifreli teklif ve ICE adayı `EncryptedCallSignaling._pump` içinde yakalanıp hata olarak raporlandı, kuyruk bozulmadı ve hemen ardından gelen geçerli şifreli teklif başarıyla çözülerek `CallManager`'da `CallState.ringing` durumuna geçti.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/ara_12_acilamayan_sinyal_sonraki_teklif_test.dart
  00:00 +0: ARA-12: acilamayan sifreli sinyal ardindan gelen gecerli teklif islenir
  00:00 +1: All tests passed!
  ```
- Not: Yok.

### REH-01
- Durum: GECTI
- Test: qa/gercek_hayat/reh_01_telefon_bicimleri_ayni_ozet_test.dart :: "REH-01: dört farklı Türkiye telefon biçimi aynı normalize değer, SHA-256 özet ve OPRF noktasına dönüşür"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub qa/gercek_hayat/reh_01_telefon_bicimleri_ayni_ozet_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Dördü (`0532 123 45 67`, `+90 532 123 4567`, `905321234567`, `(532) 123-4567`) aynı özete dönüşür.
- Gözlenen: Dört biçimin tamamı `normalizePhoneDigits` ile aynı 12 haneli değere, `hashPhoneNumber` ile özdeş 64 karakterlik SHA-256 özete ve `DirectoryOprfMath.fullDomainPoint` / `blindWithFactor` ile özdeş OPRF noktasına dönüştü.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/reh_01_telefon_bicimleri_ayni_ozet_test.dart
  00:00 +0: REH-01: dört farklı Türkiye telefon biçimi aynı normalize değer, SHA-256 özet ve OPRF noktasına dönüşür
  00:00 +1: All tests passed!
  ```
- Not: Normalleştirme kuralı `lib/src/auth/phone_privacy.dart:5-12` içinde tanımlı (`05...` 11 hane ve `5...` 10 hane Türkiye cep biçimleri `90` önekiyle birleştiriliyor).

### REH-02
- Durum: KALDI
- Test: qa/gercek_hayat/reh_02_ayni_numara_iki_farkli_ad_test.dart :: "REH-02: aynı numara iki farklı adla kaydedildiğinde tek satır ve sıra bağımsız tutarlı ad üretilir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub qa/gercek_hayat/reh_02_ayni_numara_iki_farkli_ad_test.dart`
- Çalıştırma: 3/3 kaldı
- Beklenen: Tek satır, tutarlı ad.
- Gözlenen: Aynı numara için tek satır üretildi (`count == 1`), ancak cihaz rehberi aynı numarayı `[Ahmet Ev, Mehmet İş]` sırasında döndürdüğünde `'Ahmet Ev'`, `[Mehmet İş, Ahmet Ev]` sırasında döndürdüğünde `'Mehmet İş'` seçildi.
- Neden: `lib/src/contacts/contact_service.dart:300-305` (`_readPhonebook`) aynı normalize numara için yalnızca ilk gelen adlandırılmış kaydı tutuyor (`if (existing == null || ...)`), iki farklı gerçek ad arasında deterministik bir sıralama/seçim kuralı uygulamıyor.
- Kullanıcıya etkisi: Aynı telefon numarası cihaz rehberinde (ör. Google + SIM veya iki ayrı kartta) iki farklı adla kayıtlıysa ve işletim sistemi (özellikle iOS `CNContactStore` veya rehber eşitlemesi) kayıtları farklı sırada döndürürse kullanıcının kişi ve sohbet başlığı iki ad arasında gidip gelir.
- Kanıt:
  ```
       Which: is different.
              Expected: Mehmet İş
                Actual: Ahmet Ev
                        ^
               Differ at offset 0
    Cihaz rehberi aynı numaranın iki farklı adını farklı sırada döndürdüğünde seçilen ad tutarlı kalmalı.

    package:matcher                                                  expect
    package:flutter_test/src/widget_tester.dart 473:18               expect
    qa/gercek_hayat/reh_02_ayni_numara_iki_farkli_ad_test.dart 57:7  main.<fn>

  00:00 +0 -1: Some tests failed.

  Failing tests:
    /home/user497/securechat/flutter_securechat/qa/gercek_hayat/reh_02_ayni_numara_iki_farkli_ad_test.dart: REH-02: aynı numara iki farklı adla kaydedildiğinde tek satır ve sıra bağımsız tutarlı ad üretilir
  ```
- Not: Bir kaydın adsız (numaranın kendisi), diğerinin adlı olduğu durum zaten `contact_service.dart:302-303` ile adlı kaydı tercih ediyor; sorun iki farklı gerçek ad arasında sıra bağımsız kararlı seçim olmamasıdır.

### REH-03
- Durum: GECTI
- Test: qa/gercek_hayat/reh_03_bes_bin_kisilik_rehber_test.dart :: "REH-03: 5.000 kişilik rehber uçtan uca eşlenir; süre ve en yüksek bellek raporlanır"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub qa/gercek_hayat/reh_03_bes_bin_kisilik_rehber_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Tamamlanır; süre ve en yüksek bellek raporlanır.
- Gözlenen: 5.000 benzersiz kişi (50 kayıtlı eşleşme) üretim isolate körleme/çözme yoluyla (`random: null`, 20 parti × 256, 3 paralel parti) hatasız tamamlandı ve 50 kişi yerel SQLCipher veritabanına yazıldı. 3 koşu ölçümleri:
  - Koşu 1: `elapsedMs=35787` (35,8 s), `rssBeforeMB=193.4`, `rssAfterMB=230.7`, `maxRssMB=235.9`
  - Koşu 2: `elapsedMs=31559` (31,6 s), `rssBeforeMB=193.6`, `rssAfterMB=238.3`, `maxRssMB=248.9`
  - Koşu 3: `elapsedMs=31535` (31,5 s), `rssBeforeMB=188.8`, `rssAfterMB=230.1`, `maxRssMB=232.6`
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/reh_03_bes_bin_kisilik_rehber_test.dart
  00:00 +0: REH-03: 5.000 kişilik rehber uçtan uca eşlenir; süre ve en yüksek bellek raporlanır
  REH-03 METRICS: contacts=5000 batches=20 matches=50 elapsedMs=31535 rssBeforeMB=188.8 rssAfterMB=230.1 maxRssMB=232.6
  00:32 +1: All tests passed!
  ```
- Not: Ölçülen süreye aynı süreç içinde yerel sahte OPRF sunucusunun Dart `BigInt.modPow` ile 5.120 adet 3072-bit RSA değerlendirmesi (ayrı isolate'lerde) de dahildir; `ProcessInfo.maxRss` aynı test VM sürecinin (istemci + sahte sunucu + Dart/Flutter test koşucusu) en yüksek RSS değeridir (eşleme sırasındaki net RSS artışı ~37–45 MB). Üst aday sınırı `_maximumCandidatesPerDiscovery = 8192` (`private_contact_discovery.dart:15`).

### REH-04
- Durum: GECTI
- Test: qa/gercek_hayat/reh_04_silinen_kisi_otomatik_ve_elle_test.dart :: "REH-04: eşleşmiş kişi rehberden silinince otomatik eklenen silinir, elle eklenen kalır"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub qa/gercek_hayat/reh_04_silinen_kisi_otomatik_ve_elle_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Otomatik eklenen silinir, elle eklenen kalır.
- Gözlenen: `importAndDiscover` ile eşleşen otomatik kişi cihaz rehberinden çıkarılıp yeniden eşlendiğinde veritabanından silindi; `resolvePhone` ile elle eklenen (`addedManually: true`) kişi ve rehberde kalan diğer otomatik kişi korundu.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/reh_04_silinen_kisi_otomatik_ve_elle_test.dart
  00:00 +0: REH-04: eşleşmiş kişi rehberden silinince otomatik eklenen silinir, elle eklenen kalır
  00:00 +1: All tests passed!
  ```
- Not: `test/contact_service_test.dart:424` ve `:448` bu iki davranışı ayrı testlerde kısmen ölçüyordu; yeni test iki durumu aynı eşleme döngüsünde birlikte doğruladı.

### REH-05
- Durum: GECTI
- Test: server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Reh05DirectoryKeyQueryFailureTest.kt :: "REH-05 anahtar sorgusu gecici hata verdiginde anahtarsiz hesap gorunmez ve hata kalkinca gecerli liste doner" ve qa/gercek_hayat/reh_05_dizin_anahtar_sorgusu_hata_test.dart :: "REH-05 (istemci): sunucu anahtar sorgusu hatasında 503 döndüğünde anahtarsız hesap görünmez ve geçerli kişiler silinmez"
- Tür: yeni
- Komut: `(cd server_hardened && ./gradlew :signaling-server:test --tests "com.securechat.signaling.gercekhayat.Reh05DirectoryKeyQueryFailureTest" --rerun --no-daemon)` ve `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub qa/gercek_hayat/reh_05_dizin_anahtar_sorgusu_hata_test.dart`
- Çalıştırma: 3/3 geçti (sunucu) ve 3/3 geçti (istemci)
- Beklenen: Anahtarsız hesap mesajlaşılabilir görünmez, geçerli kişiler silinmez.
- Gözlenen: Sunucuda `keylessUsers` geçici hata (`null`) döndüğünde `DirectorySnapshotCache.snapshotFor` (hem soğuk önbellekte hem TTL dolduğunda) `DirectoryEligibilityUnavailable` fırlatarak anahtarsız hesabı asla dışa vermedi (`HttpRoutes.kt:460-462` bunu HTTP 503 `directory_temporarily_unavailable` yanıtına çevirir); hata bitince Olm anahtarlı hesap görünür, anahtarsız hesap gizli kalır. İstemci tarafında `/api/v1/directory/snapshot` 503 döndüğünde `ContactService.importAndDiscover` `reconcilePhonebook` çağırmadan hata fırlattı, mevcut geçerli kişi silinmedi ve anahtarsız hesap listeye girmedi.
- Kanıt:
  ```
  > Task :signaling-server:test
  BUILD SUCCESSFUL in 9s
  8 actionable tasks: 2 executed, 6 up-to-date
  <testsuite name="com.securechat.signaling.gercekhayat.Reh05DirectoryKeyQueryFailureTest" tests="1" skipped="0" failures="0" errors="0" timestamp="2026-12-08T11:52:38" hostname="user497-MS-7C80" time="0.103">

  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/reh_05_dizin_anahtar_sorgusu_hata_test.dart
  00:00 +0: REH-05 (istemci): sunucu anahtar sorgusu hatasında 503 döndüğünde anahtarsız hesap görünmez ve geçerli kişiler silinmez
  00:12 +1: All tests passed!
  ```
- Not: Mevcut `DirectorySnapshotPaddingTest.kt` ve `PrivateDirectoryRegistryIntegrationTest.kt` de çalıştırılıp geçti (`skipped="0"`), ancak geçici hata + TTL sonrası davranış + istemcinin 503'te mevcut kişileri korumasını uçtan uca doğrulamak için yeni sunucu ve istemci testleri eklendi.

### REH-06
- Durum: GECTI
- Test: qa/gercek_hayat/reh_06_izinsiz_arka_plan_esleme_test.dart :: "REH-06: rehber izni yokken arka plan eşlemesi çökmeden boş sonuç verir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub qa/gercek_hayat/reh_06_izinsiz_arka_plan_esleme_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Çökme yok, boş sonuç.
- Gözlenen: `prepareCallContacts()` (`onlyIfAlreadyPermitted: true`, `contact_service.dart:351-360`) üç izin-yok durumunda da (`{'contacts': false}`, arka plan isolate'indeki `MissingPluginException` ve `PlatformException`) istisna fırlatmadan tamamlandı; izin istemi (`requestPermission`) ve dizin API çağrısı sıfır kaldı, yerel kişi tablosu boş kaldı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/reh_06_izinsiz_arka_plan_esleme_test.dart
  00:00 +0: REH-06: rehber izni yokken arka plan eşlemesi çökmeden boş sonuç verir
  00:00 +1: All tests passed!
  ```
- Not: `test/contact_service_test.dart:22` de `{'contacts': false}` dalını kısmen kapsıyordu; yeni test arka plan isolate'indeki `MissingPluginException`/`PlatformException` durumlarını ve boş veritabanı sonucunu ayrıca ölçtü.

### REH-07
- Durum: GECTI
- Test: qa/gercek_hayat/reh_07_esleme_surerken_oturum_degisimi_test.dart :: "REH-07: rehber okunurken oturum değişirse eşleme iptal edilir ve sunucuya gidilmez" ve "REH-07: dizin sorgusu sürerken oturum değişirse dönen sonuç atılır ve yeni hesabın verisi korunur"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub qa/gercek_hayat/reh_07_esleme_surerken_oturum_degisimi_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Sonuç atılır.
- Gözlenen: Hem cihaz rehberi okunurken (`contact_service.dart:368`) hem de dizin API sorgusu uçuş halindeyken (`contact_service.dart:575`, `:435`) `_session.userId` başka hesaba geçtiğinde `PrivateDirectoryException('Directory account changed.')` fırlatıldı; eski hesabın eşleşme sonuçları atıldı ve yeni hesabın mevcut kişi kayıtlarına dokunulmadı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/reh_07_esleme_surerken_oturum_degisimi_test.dart
  00:00 +0: REH-07: rehber okunurken oturum değişirse eşleme iptal edilir ve sunucuya gidilmez
  00:00 +1: REH-07: dizin sorgusu sürerken oturum değişirse dönen sonuç atılır ve yeni hesabın verisi korunur
  00:00 +2: All tests passed!
  ```
- Not: Yok.

### REH-12
- Durum: KALDI
- Test: qa/gercek_hayat/reh_12_kurtarma_anahtar_yayini_baglanti_donusu_test.dart :: "REH-12: kurtarmada anahtar yayını düştüğünde giriş korunur ve bağlantı gelince yayın tamamlanır"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 /home/user497/flutter/bin/flutter test --no-pub qa/gercek_hayat/reh_12_kurtarma_anahtar_yayini_baglanti_donusu_test.dart`
- Çalıştırma: 3/3 kaldı
- Beklenen: Giriş korunur, yayın bağlantı gelince tamamlanır.
- Gözlenen: Kurtarma tamamlanıp `/api/v1/prekeys/upload` 503 ile düştüğünde oturum başarıyla korundu (`session.isLoggedIn == true`, `hasPendingLogin() == false`) ve `OlmPreKeyPublisher` bekleyen paketi veritabanında `pendingUpload` olarak kalıcı sakladı; ancak uygulama ön plandayken ağ çevrimiçi olup (`NetworkTransport.wifi`) sinyal soketi yeniden bağlandığında (`SignalingConnectionState.connected`) bekleyen anahtar yayını hiç tetiklenmedi (`uploadedSigningKeys == []`, `pendingUpload` temizlenmedi).
- Neden: `lib/src/services/app_lifecycle_coordinator.dart:218-236` (`_applyNetworkChange`) ağ geri geldiğinde yalnızca `_signaling.onNetworkChanged` çağırıyor, `:58-91` (`_onSignalingStatus`) soket yeniden bağlandığında yalnızca çevrimiçi durum (`presence`) gönderiyor; `publishCryptoKeys` (`preKeyPublisher.publishIfNeeded`) ve `foregroundMaintenance` (`app_container.dart:1448-1454`) yalnızca uygulama arka plandan ön plana geçerken (`_enterForeground`, `:187` ve `:200`) veya periyodik arka plan görevinde (`background_tasks.dart:437`) çalışıyor.
- Kullanıcıya etkisi: Hesap kurtarma anında kısa bir ağ kesintisi yaşayıp uygulamayı kapatmadan kullanmaya devam eden kullanıcının yeni Olm anahtarları bağlantı gelse bile sunucuya yüklenmez; kullanıcı uygulamayı arka plana atıp yeniden açana (ya da ~15 dakikalık arka plan görevi çalışana) kadar diğer kişiler ona mesaj gönderemez ve rehber dizininde mesajlaşılabilir görünmez.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/reh_12_kurtarma_anahtar_yayini_baglanti_donusu_test.dart
  00:00 +0: REH-12: kurtarmada anahtar yayını düştüğünde giriş korunur ve bağlantı gelince yayın tamamlanır
  00:00 +0 -1: REH-12: kurtarmada anahtar yayını düştüğünde giriş korunur ve bağlantı gelince yayın tamamlanır [E]
    Expected: non-empty
      Actual: []
    Bağlantı geri geldiğinde (ağ online / sinyal yeniden bağlı) kurtarma sonrası bekleyen Olm anahtar yayını tamamlanmalıdır.

    package:matcher                                                                 expect
    package:flutter_test/src/widget_tester.dart 473:18                              expect
    qa/gercek_hayat/reh_12_kurtarma_anahtar_yayini_baglanti_donusu_test.dart 153:7  main.<fn>

  00:00 +0 -1: Some tests failed.

  Failing tests:
    /home/user497/securechat/flutter_securechat/qa/gercek_hayat/reh_12_kurtarma_anahtar_yayini_baglanti_donusu_test.dart: REH-12: kurtarmada anahtar yayını düştüğünde giriş korunur ve bağlantı gelince yayın tamamlanır
  ```
- Not: `test/account_recovery_coordinator_test.dart:353` yalnızca girişin korunmasını sahte anahtar yayıncısıyla doğruluyordu; bu test gerçek `OlmPreKeyPublisher` + vodozemac FFI + `AppLifecycleCoordinator` ile bağlantı dönüşü aşamasını ölçtü. (Uygulama arka plana geçip tekrar ön plana gelirse `pendingUpload` yüklenebilir, ancak bağlantı dönüşünde kendiliğinden tetiklenmiyor.)

### MSJ-01
- Durum: GECTI
- Test: qa/gercek_hayat/msj_01_push_ve_soket_ayni_zarf_test.dart :: "ayni zarf hem push bosaltmasindan hem acik soketten gelince sohbette tek satir kalir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 flutter test --no-pub -r expanded qa/gercek_hayat/msj_01_push_ve_soket_ayni_zarf_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Sohbette tek satır.
- Gözlenen: Aynı SQLCipher veritabanını paylaşan iki bağımsız çalışma zamanı (push boşaltması ve açık soket) gerçek Vodozemac Olm ile şifrelenmiş aynı zarfı hem PreKey aşamasında eşzamanlı, hem ardışık, hem de Normal Olm oturumunda eşzamanlı işlediğinde her mesaj için sohbette tam bir satır ve tek okunmamış artış oluştu; fazladan hata/çözülemedi satırı üretilmedi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/msj_01_push_ve_soket_ayni_zarf_test.dart
  00:00 +0: ayni zarf hem push bosaltmasindan hem acik soketten gelince sohbette tek satir kalir
  00:00 +1: All tests passed!
  ```
- Not: Sunucu güvenilir teslimde aynı `deliveryId` için sabit `deliveryToken` üretiyor (`ConnectionManager.kt:712`); `IncomingDelivery.resume` ve `processed-delivery:<token>` tekilleştirmesi iki ayrı DB bağlantısı arasında yarışta da çalıştı.

### MSJ-02
- Durum: GECTI
- Test: test/vodozemac_crypto_service_test.dart :: "redelivery after interrupted receive persists one message and then acknowledges"
- Tür: mevcut
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 flutter test --no-pub -r expanded test/vodozemac_crypto_service_test.dart --plain-name "redelivery after interrupted receive persists one message and then acknowledges"`
- Çalıştırma: 3/3 geçti
- Beklenen: Mesaj tam bir kez görünür, onay kayıttan sonra çıkar.
- Gözlenen: Gerçek Vodozemac Olm zarfı çözüldükten sonra mesaj kaydından önce süreç hata ile kesildiğinde veritabanına mesaj yazılmadı ve `DeliveryTransportAckSignal` çıkmadı; yeni çalışma zamanı açılıp aynı zarf iki kez yeniden teslim edildiğinde mesaj mühürlü ara kayıttan (`IncomingDelivery.prefix`) tekilleştirilerek tam bir kez kaydedildi, `unreadCount` 1 kaldı, taşıma onayı kayıttan sonra gönderildi ve ara kayıt temizlendi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/test/vodozemac_crypto_service_test.dart
  00:00 +0: redelivery after interrupted receive persists one message and then acknowledges
  00:00 +1: All tests passed!
  ```
- Not: Mevcut test beklenen sonucun tamamını (gerçek Vodozemac ratchet ilerlemesi, kayıt öncesi kesinti, yeniden başlatma, tek kayıt ve kayıt sonrası ACK) doğrudan ölçtüğü için yeniden yazılmadı.

### MSJ-03
- Durum: KALDI
- Test: qa/gercek_hayat/msj_03_cihaz_saati_sapmasi_test.dart :: "cihaz saati bir gun geriye alindiginda mesaj siralamasi bozulmaz", "cihaz saati bir gun ilerideyken gecerli kaybolan mesaj erken silinmez", "cihaz saati bir gun ileri alindiginda planli mesaj vaktinden once tetiklenmez"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 flutter test --no-pub -r expanded qa/gercek_hayat/msj_03_cihaz_saati_sapmasi_test.dart`
- Çalıştırma: 3/3 kaldı
- Beklenen: Sıralama bozulmaz; kaybolan ve planlı mesajlar yanlış zamanda tetiklenmez.
- Gözlenen: Üç alt senaryonun üçü de kaldı: (1) Cihaz saati 1 gün gerideyken sunucudan gelen daha yeni mesaj (`m2-after-shift`), önceki mesajın (`m1-before-shift`) önüne sıralandı (`['m2-after-shift', 'm1-before-shift']`); (2) Cihaz saati 1 gün ilerideyken gerçek zamanda 1 saat ömrü olan kaybolan mesaj (`m-exp-1`) geldiği anda süresi dolmuş sayılarak veritabanına hiç kaydedilmedi (`null`); (3) 10:00'da 12:00 için kurulan plan, cihaz saati +1 gün ileri alınınca `processDue()` çağrısında 2 saat erken gönderildi (`dispatched: 1`).
- Neden: `IncomingMessageHandler._boundedTimestamp` (`lib/src/incoming/incoming_message_handler.dart:650-655`) sunucu damgasını yerel `DateTime.now() + 5dk` tavanına kırptığı için saat geri alındığında yeni mesajlar eski damgayla kaydediliyor; `SecureChatDatabase` (`lib/src/storage/secure_chat_database.dart:1070-1071`) kaybolan mesajın mutlak `expiresAt` değerini yerel `DateTime.now()` ile kıyaslıyor; `ScheduledMessageService` (`lib/src/background/scheduled_message_service.dart:159, 207`) tetikleme zamanını sunucu saati veya monotonik saat denetimi olmadan doğrudan yerel cihaz saatine (`_now()`) göre değerlendiriyor.
- Kullanıcıya etkisi: Cihaz saati geri veya ileri sapmış telefonlarda gelen/giden mesajlar yanlış sırada görünür, kaybolan mesajlar kullanıcı hiç okuyamadan kaybolabilir (ya da süresi dolduğu hâlde silinmez) ve planlı mesajlar yanlış saatte/günde gönderilir.
- Kanıt:
  ```
  00:00 +0 -3: cihaz saati bir gun ileri alindiginda planli mesaj vaktinden once tetiklenmez [E]
    Expected: <0>
      Actual: <1>
    Cihaz saati +1 gun ileri alindiginda planli mesaj vaktinden once gonderilmemeli

    package:matcher                                             expect
    package:flutter_test/src/widget_tester.dart 473:18          expect
    qa/gercek_hayat/msj_03_cihaz_saati_sapmasi_test.dart 200:7  main.<fn>

  00:00 +0 -3: Some tests failed.

  Failing tests:
    /home/user497/securechat/flutter_securechat/qa/gercek_hayat/msj_03_cihaz_saati_sapmasi_test.dart: cihaz saati bir gun geriye alindiginda mesaj siralamasi bozulmaz
    /home/user497/securechat/flutter_securechat/qa/gercek_hayat/msj_03_cihaz_saati_sapmasi_test.dart: cihaz saati bir gun ileri alindiginda planli mesaj vaktinden once tetiklenmez
    /home/user497/securechat/flutter_securechat/qa/gercek_hayat/msj_03_cihaz_saati_sapmasi_test.dart: cihaz saati bir gun ilerideyken gecerli kaybolan mesaj erken silinmez
  ```
- Not: `IncomingMessageHandler` ve `SecureChatDatabase` saat enjeksiyonu almadığı için ilk iki alt testte cihaz saatinin sunucu saatinden ±1 gün sapması, sunucu zaman damgasının ±1 gün kaydırılmasıyla (ARA-10 notundaki yöntemle) modellendi; `ScheduledMessageService` ise mevcut `now` enjeksiyonuyla test edildi.

### MSJ-04
- Durum: GECTI
- Test: qa/delivery_consistency_test.dart :: "two workers dispatch one occurrence once"
- Tür: mevcut
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 flutter test --no-pub -r expanded qa/delivery_consistency_test.dart --plain-name "two workers dispatch one occurrence once"`
- Çalıştırma: 3/3 geçti
- Beklenen: Alıcıda tek mesaj.
- Gözlenen: Aynı SQLCipher veritabanı dosyasına bağlı iki ayrı bağlantı ve iki ayrı `ScheduledMessageService` işçisi (`foreground` ve `background`) aynı plan için `processPlan` çağrısını eşzamanlı yürüttüğünde, atomik `claimRun` kilidi sayesinde yalnızca tek `EncryptedSignalMessage` gönderildi.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/delivery_consistency_test.dart
  00:00 +0: two workers dispatch one occurrence once
  00:00 +1: All tests passed!
  ```
- Not: Mevcut test tam olarak iki veritabanı bağlantısıyla eşzamanlı plan yürütmesini ölçtüğü için yeniden yazılmadı.

### MSJ-05
- Durum: GECTI
- Test: qa/gercek_hayat/msj_05_eszamanli_grup_oturumu_test.dart :: "iki gorev ayni gelen grup oturumuna farkli iki mesaji eszamanli isleyince ikisi de kaydedilir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 flutter test --no-pub -r expanded qa/gercek_hayat/msj_05_eszamanli_grup_oturumu_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: İkisi de kaydedilir.
- Gözlenen: Aynı veritabanını paylaşan iki ayrı `IncomingMessageHandler` + `VodozemacCryptoService` görevi, aynı gelen Megolm grup oturumunun 1 ve 2 numaralı (indeks 0 geciktirilmiş, sıra dışı) farklı mesajlarını eşzamanlı işlediğinde her iki mesaj da `messages` tablosuna eksiksiz kaydedildi ve `vodozemacInboundGroupSessions` satırındaki `seenMessageIndexes` her iki indeksi (`[1, 2]`) birlikte korudu.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/msj_05_eszamanli_grup_oturumu_test.dart
  00:00 +0: iki gorev ayni gelen grup oturumuna farkli iki mesaji eszamanli isleyince ikisi de kaydedilir
  00:00 +1: All tests passed!
  ```
- Not: Mevcut `test/vodozemac_crypto_service_test.dart` yalnızca kripto katmanındaki `decryptGroup` çağrısını ölçtüğünden, mesajların `IncomingMessageHandler` üzerinden sohbet veritabanına kaydedildiğini de doğrulayan uçtan uca test eklendi.

### MSJ-06
- Durum: KALDI
- Test: qa/gercek_hayat/msj_06_uye_cikarma_ve_gonderim_yarisi_test.dart :: "uye cikarma ile gonderim ayni anda calistiginda cikarilan uye sonraki mesaji okuyamaz"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 flutter test --no-pub -r expanded qa/gercek_hayat/msj_06_uye_cikarma_ve_gonderim_yarisi_test.dart`
- Çalıştırma: 3/3 kaldı
- Beklenen: Çıkarılan üye sonraki mesajı okuyamaz.
- Gözlenen: Yönetici bir grup mesajı gönderirken (`SendMessageUseCase`) araya eşzamanlı `GroupManagementService.removeMember(groupId, 'eve')` girdiğinde, `removeMember` eski Megolm oturumunu sıfırladı; ancak devam eden `SendMessageUseCase` eski üye listesiyle yeni Megolm oturum anahtarını (`SKDM:v2:`) oluşturup çıkarılan `eve` kullanıcısına da dağıttı. Çıkarma tamamlandıktan sonra gönderilen ve `eve` alıcı olarak eklenmeyen sonraki mesajı (`cikarilma sonrasi gizli mesaj`) `eve` başarıyla çözdü.
- Neden: `SendMessageUseCase.call` (`lib/src/domain/send_message_use_case.dart:91, 98, 207, 219`) gönderim başında `conversation.groupMembers` anlık görüntüsünü alıp ardından ağ/veritabanı beklemeleri yapıyor; bu esnada `GroupManagementService.removeMember` (`lib/src/groups/group_management_service.dart:138-153`) üyeyi silip `resetLocalSenderKey` çağırsa da devam eden gönderim güncel üye listesini yeniden okumadan ve üyelik-anahtar yenileme arasında seri kilitleme yapmadan `distributeGroupSenderKey` ile yeni oturum anahtarını eski üyelere dağıtıyor.
- Kullanıcıya etkisi: Bir yönetici gruptan üye çıkardığı anda (kendisi veya aynı cihazdaki zamanlı/eşzamanlı bir gönderim akışı) mesaj gönderiyorsa, çıkarılan üye yeni grup anahtarını elde eder ve sonraki anahtar yenilenmesine kadar gruptaki sonraki mesajların şifresini çözebilir.
- Kanıt:
  ```
      Actual: <Closure: () => Future<String>>
       Which: returned a Future that emitted 'MSGID:1796730868673036-b7d9cb704a5a:cikarilma sonrasi gizli mesaj'
    Uye cikarma ile gonderim yaristiginda cikarilan uye yeni grup anahtarini alip sonraki mesaji cozememeli

    package:matcher                                                         expectLater
    package:flutter_test/src/widget_tester.dart 507:8                       expectLater
    qa/gercek_hayat/msj_06_uye_cikarma_ve_gonderim_yarisi_test.dart 236:13  main.<fn>
    ===== asynchronous gap ===========================
    dart:async                                                              _CustomZone.registerUnaryCallback
    qa/gercek_hayat/msj_06_uye_cikarma_ve_gonderim_yarisi_test.dart 49:19   main.<fn>

  00:00 +0 -1: Some tests failed.

  Failing tests:
    /home/user497/securechat/flutter_securechat/qa/gercek_hayat/msj_06_uye_cikarma_ve_gonderim_yarisi_test.dart: uye cikarma ile gonderim ayni anda calistiginda cikarilan uye sonraki mesaji okuyamaz
  ```
- Not: Kalan üye Bob'un sonraki mesajı çözebildiği test içinde doğrulandı; yani testteki anahtar dağıtım ve çözüm hattı gerçek Vodozemac Olm+Megolm akışıyla uçtan uca çalışıyor.

### MSJ-07
- Durum: KALDI
- Test: server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Msj07KuyrukDoluGonderenBildirimiTest.kt :: "cevrimdisi alicinin kuyrugu siniri asinca gonderen ulasmadi bildirimi alir"
- Tür: yeni
- Komut: `(cd server_hardened && ./gradlew :signaling-server:test --no-daemon --rerun --tests "com.securechat.signaling.gercekhayat.Msj07KuyrukDoluGonderenBildirimiTest")`
- Çalıştırma: 3/3 kaldı
- Beklenen: Gönderen "ulaşmadı" durumunu görür.
- Gözlenen: Çevrimdışı alıcının Redis teslim kuyruğu 1000 mesaj sınırına doldurulduktan sonra gönderen açık WebSocket üzerinden 1001. `encrypted_message` çerçevesini yolladığında, sunucu mesajı reddetti (`Metrics.messagesQueueRejected` +1, kuyruk 1000'de kaldı) ancak gönderenin WebSocket oturumuna hiçbir hata/NACK/reddedildi çerçevesi göndermedi (`feedbackFrame == null`). İstemci tarafında da (`lib/src/domain/send_message_use_case.dart:327-332`, `lib/src/core/signal_message.dart:30-70`) sunucudan reddetme/NACK alacak bir çerçeve türü bulunmuyor ve sokete yazma başarılı olduğu anda mesaj `StorageMessageStatus.sent` olarak işaretleniyor.
- Neden: `ConnectionManager.queueReliableMessage` (`ConnectionManager.kt:765-769, 987-1001`) kuyruk doluyken `null` dönüyor; bunu çağıran `ConnectionManager.routeMessage` (`ConnectionManager.kt:299`) ve `WebSocketRoutes.kt:729` yalnızca `?: return` yaparak çerçeveyi sessizce düşürüyor, gönderene hiçbir hata yanıtı iletmiyor. İstemcide de `SignalMessage.decode` (`lib/src/core/signal_message.dart:30-70`) bir teslim-reddi sinyali tanımıyor ve `SendMessageUseCase` sokete yazma sonrası durumu `sent` yapıyor.
- Kullanıcıya etkisi: Çevrimdışı alıcının kuyruğu (1000 mesaj veya 50 MB) dolduğunda gönderen mesajının sunucu tarafından reddedildiğini asla öğrenmez; sohbet ekranında mesaj "ulaşmadı" değil "gönderildi" görünür.
- Kanıt:
  ```
  > Task :signaling-server:testClasses UP-TO-DATE
  Failed to map supported failure 'org.opentest4j.AssertionFailedError: Cevrimdisi alicinin kuyrugu dolup mesaj reddedildiginde sunucu gonderene ulasmadi/reddedildi bildirimi donmeli ==> expected: not <null>' with mapper 'org.gradle.api.internal.tasks.testing.failure.mappers.OpenTestAssertionFailedMapper@4c44928e': Cannot invoke "Object.getClass()" because "obj" is null
  > Task :signaling-server:test
  Msj07KuyrukDoluGonderenBildirimiTest > cevrimdisi alicinin kuyrugu siniri asinca gonderen ulasmadi bildirimi alir() FAILED
      org.opentest4j.AssertionFailedError at Msj07KuyrukDoluGonderenBildirimiTest.kt:94
  1 test completed, 1 failed
  > Task :signaling-server:test FAILED
  BUILD FAILED in 12s
  ```
- Not: `ConnectionManager.kt:973` yorumunda "gonderen 503 alir ve yeniden dener" ifadesi geçse de WebSocket yolunda 503 ya da muadili bir hata çerçevesi üretilmiyor.

### MSJ-08
- Durum: GECTI
- Test: qa/gercek_hayat/msj_08_dosya_aktarimi_kanal_kesilmesi_test.dart :: "parcali aktarimin ortasinda kanal kalici kesilince net basarisiz doner ve takili kalmaz", "parcali aktarimin ortasinda kanal kesilip yeniden baglaninca kaldigi yerden tamamlanir", "HTTP ek yuklemesinde kanal kesilince yeniden denenebilir doner ve baglanti gelince tamamlanir", "HTTP ek indirmesi ortasinda kanal kesilince yarim dosya temizlenir ve yeniden baglaninca tamamlanir"
- Tür: yeni
- Komut: `SECURECHAT_SQLCIPHER_PATH=/usr/lib/x86_64-linux-gnu/libsqlcipher.so.1 flutter test --no-pub -r expanded qa/gercek_hayat/msj_08_dosya_aktarimi_kanal_kesilmesi_test.dart`
- Çalıştırma: 3/3 geçti
- Beklenen: Kaldığı yerden devam eder ya da net başarısız olur.
- Gözlenen: Dört alt senaryonun tamamı geçti: (1) Parçalı WebSocket gönderiminde 2/5 parçadan sonra kanal kalıcı kesildiğinde `FileTransferFailure('Dosya gonderilemedi (parca 3/5)')` dönerek net başarısız oldu ve `hasActiveTransfers` temizlendi; (2) Aynı kesinti yeniden bağlantıyla düzeldiğinde 3. parçadan devam edip 5/5 parçayı tamamladı ve alıcı bayt-bayt özgün dosyayı birleştirdi; (3) HTTP ek yüklemesi `SocketException` ile kesildiğinde `retryable: true` dönüp bağlantı gelince otomatik tamamlandı; (4) HTTP ek indirmesi yarıda `SocketException` ile kesildiğinde yarım dosya teslim edilmedi, yeniden bağlantıda otomatik indirilip doğrulandı.
- Kanıt:
  ```
  00:00 +0: loading /home/user497/securechat/flutter_securechat/qa/gercek_hayat/msj_08_dosya_aktarimi_kanal_kesilmesi_test.dart
  00:00 +0: parcali aktarimin ortasinda kanal kalici kesilince net basarisiz doner ve takili kalmaz
  00:00 +1: parcali aktarimin ortasinda kanal kesilip yeniden baglaninca kaldigi yerden tamamlanir
  00:00 +2: HTTP ek yuklemesinde kanal kesilince yeniden denenebilir doner ve baglanti gelince tamamlanir
  00:00 +3: HTTP ek indirmesi ortasinda kanal kesilince yarim dosya temizlenir ve yeniden baglaninca tamamlanir
  00:00 +4: All tests passed!
  ```
- Not: Hem parçalı WebSocket yolu (`sendStream`/`receiveChunk`) hem de birincil HTTP ek taşıyıcı yolu (`AttachmentTransport` yükleme ve indirme) kapsandı.

### SNC-01
- Durum: KALDI
- Test: server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc01RedisRestartQueueTest.kt :: "SNC-01 kuyrukta mesaj varken Redis yeniden baslayinca kuyruk bosalir ve gonderen yeniden gonderdiginde mesaj ulasir veya ulasmadi gorur"
- Tür: yeni
- Komut: `(cd server_hardened && ./gradlew :signaling-server:test --rerun --tests "com.securechat.signaling.gercekhayat.Snc01RedisRestartQueueTest" --no-daemon --console=plain --info)`
- Çalıştırma: 3/3 kaldı
- Beklenen: Kuyruk boşalır; gönderen yeniden gönderir ya da "ulaşmadı" görür.
- Gözlenen: RAM-only Redis `SHUTDOWN NOSAVE` ile yeniden başlatılınca bekleyen teslim kuyruğu boşaldı (`DBSIZE=0`); sunucu açık gönderen soketine herhangi bir "ulaşmadı" çerçevesi göndermedi. Gönderen aynı `deliveryId` ile mesajı yeniden gönderdiğinde `RateLimiter` havuzdaki ölü sokette `JedisConnectionException` alıp fail-closed döndü; `WebSocketRoutes` mesajı düşürüp gönderen soketini `CloseReason(reason=VIOLATED_POLICY, message=Rate limit asildi)` ile kapattı ve alıcı bağlandığında mesaj ulaşmadı.
- Neden: `RedisManager.kt:33` `JedisPool` için `testOnBorrow = false` ve `minIdle = 5` kullandığından Redis yeniden başlatması sonrası havuzda kalan kopuk TCP soketleri ilk isteklerde ödünç veriliyor; `WebSocketRoutes.kt:222-225` `RateLimiter` Redis hatasını `VIOLATED_POLICY` olarak işleyip bağlantıyı kesiyor, `ConnectionManager.kt:781-785` de Redis kuyruk hatasında gönderene hiçbir hata çerçevesi dönmeden sessizce `null` dönüyor.
- Kullanıcıya etkisi: Redis yeniden başladığında çevrimdışı alıcıya kuyrukta bekleyen mesajlar sessizce kaybolur; açık bağlantısı olan gönderen "ulaşmadı" görmez ve hemen ardından yaptığı yeniden gönderim de "Rate limit aşıldı" denilerek soketin kapatılmasıyla düşürülür.
- Kanıt:
  ```
  Snc01RedisRestartQueueTest > SNC-01 kuyrukta mesaj varken Redis yeniden baslayinca kuyruk bosalir ve gonderen yeniden gonderdiginde mesaj ulasir veya ulasmadi gorur() STANDARD_OUT
      2026-12-08 15:07:24.159 [DefaultDispatcher-worker-2 @raw-ws-handler#17] ERROR RateLimiter - [!] RateLimiter Redis hatasi — fail-closed: JedisConnectionException

  Snc01RedisRestartQueueTest > SNC-01 kuyrukta mesaj varken Redis yeniden baslayinca kuyruk bosalir ve gonderen yeniden gonderdiginde mesaj ulasir veya ulasmadi gorur() FAILED
      org.opentest4j.AssertionFailedError: Redis yeniden basladiktan sonra gonderene 'ulasmadi' bildirimi gelmedi (restart=null, retry=null, senderCloseReason=CloseReason(reason=VIOLATED_POLICY, message=Rate limit asildi)) ve gonderenin yeniden gonderimi de aliciya ulasmadi (delivered=null) ==> expected: <true> but was: <false>
          at app//org.junit.jupiter.api.AssertionFailureBuilder.build(AssertionFailureBuilder.java:151)
          at app//org.junit.jupiter.api.AssertionFailureBuilder.buildAndThrow(AssertionFailureBuilder.java:132)
          at app//org.junit.jupiter.api.AssertTrue.failNotTrue(AssertTrue.java:63)
          at app//org.junit.jupiter.api.AssertTrue.assertTrue(AssertTrue.java:36)
          at app//org.junit.jupiter.api.Assertions.assertTrue(Assertions.java:214)
          at app//com.securechat.signaling.gercekhayat.Snc01RedisRestartQueueTest$SNC-01 kuyrukta mesaj varken Redis yeniden baslayinca kuyruk bosalir ve gonderen yeniden gonderdiginde mesaj ulasir veya ulasmadi gorur$1.invokeSuspend(Snc01RedisRestartQueueTest.kt:221)
  > Task :signaling-server:test FAILED
  1 test completed, 1 failed
  BUILD FAILED in 15s
  ```
- Not: İstemci tarafındaki `OfflineMessageQueue` (`lib/src/network/network_resilience.dart:83,239`) teslim makbuzu gelene kadar kaydı yerel outbox'ta saklar ve soket kopup yeniden bağlandığında ya da arka plan görevinde tekrar dener; ancak sunucu tarafında Redis yeniden başlatması sonrası hem bildirim yok hem de havuzdaki ölü soketler tükenene kadar ilk yeniden gönderimler `VIOLATED_POLICY` ile reddediliyor.

### SNC-02
- Durum: KALDI
- Test: server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc02ServerRestartPendingOfferTest.kt :: "SNC-02 bekleyen teklif varken sunucu yeniden basladiginda hayalet arama kalmaz"
- Tür: yeni
- Komut: `(cd server_hardened && ./gradlew :signaling-server:test --rerun --tests "com.securechat.signaling.gercekhayat.Snc02ServerRestartPendingOfferTest" --no-daemon --console=plain --info)`
- Çalıştırma: 3/3 kaldı
- Beklenen: Hayalet arama kalmaz.
- Gözlenen: Sunucu 1 üzerinde arayan çevrimdışı alıcıya `sdp_offer` gönderdikten sonra üretim kapanış sırası (`broadcastServerShutdown` + `closeAllConnections`) ile kapatılıp aynı Redis/PostgreSQL üzerinde Sunucu 2 başlatıldığında, arayan artık bağlı olmadığı hâlde (1) `hasActiveCallSession(caller, recipient)` Redis'te `true` kaldı ve (2) alıcı Sunucu 2'ye bağlandığında bekleyen `sdp_offer` çerçevesi alıcıya teslim edildi.
- Neden: `ConnectionManager.kt:1321-1331` içindeki `closeAllConnections()` bağlantıları kapatıp `connections.clear()` çağırıyor ama aktif arama oturumlarını (`clearAllCallSessionsFor`) ve Redis'teki bekleyen arama tekliflerini (`purgePendingCallSignals`) temizlemiyor; `connections.clear()` sonrası `WebSocketRoutes.kt:250` içindeki `removeConnection()` da haritada soketi bulamadığı için `clearAllCallSessionsFor` adımını atlıyor. Ayrıca `ConnectionManager.kt:1156-1170` `deliverOfflineMessages` içinde `sdp_offer` teslimini yalnızca 60 saniyelik yaş kontrolüne bağlıyor; arayanın bağlı olup olmadığını veya sunucu oturumunun yeniden başladığını denetlemiyor.
- Kullanıcıya etkisi: Arama kurulurken sunucu yeniden başladığında arayan kopmuş olsa bile alıcı 60 saniye içinde bağlanırsa telefonu hayalet aramayla çalar; ayrıca Redis'te yetim kalan aktif arama oturumu (TTL 5 dakika) gereksiz yere asılı kalır.
- Kanıt:
  ```
  Snc02ServerRestartPendingOfferTest > SNC-02 bekleyen teklif varken sunucu yeniden basladiginda hayalet arama kalmaz() FAILED
      org.gradle.internal.exceptions.DefaultMultiCauseException: Multiple Failures (2 failures)
        org.opentest4j.AssertionFailedError: Sunucu yeniden basladiktan sonra Redis'te yetim aktif arama oturumu kalmamali ==> expected: <false> but was: <true>
        org.opentest4j.AssertionFailedError: Sunucu yeniden baslayip arayan dusunce aliciya bekleyen sdp_offer hayalet arama olarak teslim edilmemeli (teslim edilen tur=sdp_offer) ==> expected: <null> but was: <{"type":"sdp_offer","recipientId":"3b044ef2-cd68-48c7-9af6-5061c2d593f0","offerRef":"offer-cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","callType":"VOICE","sdp":"v=0","senderId":"e89d3746-af8f-43c3-8eb4-6bd7d64b6656","timestamp":1796731689469}>
          at app//org.junit.jupiter.api.AssertAll.assertAll(AssertAll.java:80)
          at app//org.junit.jupiter.api.AssertAll.assertAll(AssertAll.java:44)
          at app//org.junit.jupiter.api.AssertAll.assertAll(AssertAll.java:38)
          at app//org.junit.jupiter.api.Assertions.assertAll(Assertions.java:2944)
          at app//com.securechat.signaling.gercekhayat.Snc02ServerRestartPendingOfferTest$SNC-02 bekleyen teklif varken sunucu yeniden basladiginda hayalet arama kalmaz$2.invokeSuspend(Snc02ServerRestartPendingOfferTest.kt:168)
  > Task :signaling-server:test FAILED
  1 test completed, 1 failed
  BUILD FAILED in 10s
  ```
- Not: Aynı sorun ani çökme (SIGKILL) yeniden başlatmalarında da birebir geçerlidir; ayrıca `offerRef` taşıyan `sdp_offer` `ConnectionManager.kt:1168` nedeniyle teslim anında kuyruktan silinmediği için `RINGING`/`HANGUP` gelene kadar tekrar eden yeniden bağlantılarda yeniden teslim edilebilir.

### SNC-03
- Durum: GECTI
- Test: server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc03FcmUnregisteredDeletesTokenTest.kt :: "SNC-03 FCM UNREGISTERED dondugunde token kaydi onbellekten ve veritabanindan silinir"
- Tür: yeni
- Komut: `(cd server_hardened && ./gradlew :signaling-server:test --rerun --tests "com.securechat.signaling.gercekhayat.Snc03FcmUnregisteredDeletesTokenTest" --no-daemon --console=plain --info)`
- Çalıştırma: 3/3 geçti
- Beklenen: Kayıt silinir.
- Gözlenen: Yerel `MockHttpTransport` üzerinden gerçek Firebase Admin SDK'sı HTTP 404 `UNREGISTERED` hatası fırlattığında `FcmPushSender.sendWakeUpPush` `false` döndü ve `FcmTokenStore.removeRejectedToken` tetiklenerek kayıt hem bellek önbelleğinden hem PostgreSQL `fcm_tokens` tablosundan silindi (yeni `FcmTokenStore` yüklemesinde de bulunmadı). Karşılaştırma olarak HTTP 503 `UNAVAILABLE` hatasında geçerli kayıt silinmedi.
- Kanıt:
  ```
  Snc03FcmUnregisteredDeletesTokenTest STANDARD_ERROR
      SLF4J(I): Connected with provider of type [ch.qos.logback.classic.spi.LogbackServiceProvider]

  Gradle Test Executor 1 finished executing tests.

  > Task :signaling-server:test
  Finished generating test XML results (0.009 secs) into: /home/user497/securechat/flutter_securechat/server_hardened/signaling-server/build/test-results/test
  Generating HTML test report...
  Finished generating test html results (0.008 secs) into: /home/user497/securechat/flutter_securechat/server_hardened/signaling-server/build/reports/tests/test

  BUILD SUCCESSFUL in 16s
  8 actionable tasks: 2 executed, 6 up-to-date
  ```
- Not: Mevcut `FcmPushSenderTest` içinde FCM `MessagingErrorCode.UNREGISTERED` silme yolunu ölçen bir test olmadığı (`forDeliveryTest` no-op `tokenRemover` kullandığı) için gerçek `FirebaseMessaging` SDK + yerel `MockHttpTransport` + gerçek `FcmTokenStore` (PostgreSQL Testcontainer) ile yeni test yazıldı.

### SNC-04
- Durum: KALDI
- Test: server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc04TwoCallWakesWithin3sTest.kt :: "SNC-04 ayni aliciya 3 saniye icinde gelen ikinci arama uyandirmasi icin de push gider"
- Tür: yeni
- Komut: `(cd server_hardened && ./gradlew :signaling-server:test --rerun --tests "com.securechat.signaling.gercekhayat.Snc04TwoCallWakesWithin3sTest" --no-daemon --console=plain --info)`
- Çalıştırma: 3/3 kaldı
- Beklenen: İkinci arama için de push gider.
- Gözlenen: Aynı alıcıya iki farklı `offerRef` ile 3 saniye içinde arka arkaya gönderilen iki `sdp_offer` uyandırmasından ilki gönderildi (`true`, 1 push), ikincisi `RATE_LIMITED` olarak reddedildi (`false`) ve taşıyıcıya ikinci push hiç gitmedi.
- Neden: `FcmPushSender.kt:190-202` ve `FcmPushSender.kt:545` (`RATE_LIMIT_MS = 3000L`) arama uyandırmalarını `offerRef` veya arama kimliği ayrımı yapmadan yalnızca `recipientId` blind index'ine göre 3 saniye boyunca hız sınırına sokuyor.
- Kullanıcıya etkisi: Bir arama hemen kapanıp 3 saniye içinde aynı alıcıya yeni bir arama geldiğinde (veya farklı bir kişi hemen ardından aradığında) arka plandaki alıcının telefonu ikinci arama için uyandırma push'u almaz ve çalmaz.
- Kanıt:
  ```
  Snc04TwoCallWakesWithin3sTest > SNC-04 ayni aliciya 3 saniye icinde gelen ikinci arama uyandirmasi icin de push gider() FAILED
      org.opentest4j.AssertionFailedError: Ayni aliciya 3 saniye icinde gelen ikinci arama uyandirmasi icin de push gonderilmeli ==> expected: <true> but was: <false>
          at app//org.junit.jupiter.api.AssertionFailureBuilder.build(AssertionFailureBuilder.java:151)
          at app//org.junit.jupiter.api.AssertionFailureBuilder.buildAndThrow(AssertionFailureBuilder.java:132)
          at app//org.junit.jupiter.api.AssertTrue.failNotTrue(AssertTrue.java:63)
          at app//org.junit.jupiter.api.AssertTrue.assertTrue(AssertTrue.java:36)
          at app//org.junit.jupiter.api.Assertions.assertTrue(Assertions.java:214)
          at app//com.securechat.signaling.gercekhayat.Snc04TwoCallWakesWithin3sTest$SNC-04 ayni aliciya 3 saniye icinde gelen ikinci arama uyandirmasi icin de push gider$1.invokeSuspend(Snc04TwoCallWakesWithin3sTest.kt:54)
  1 test completed, 1 failed
  FAILURE: Build failed with an exception.
  BUILD FAILED in 6s
  ```
- Not: Mevcut `FcmPushSenderTest.kt:344` ve `CallWakeTransportTest.kt:255` bu 3 saniyelik engellemeyi bilinçli davranış olarak test ediyor (`assertFalse`); bu nedenle SNC-04'ün beklenen sonucunu doğrudan ölçen yeni test yazıldı ve ürün davranışının senaryo beklentisiyle çeliştiği doğrulandı.

### SNC-05
- Durum: GECTI
- Test: server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc05DirectoryKeyQueryFailureTest.kt :: "SNC-05 anahtar sorgusu hata verdiginde dizin sicak onbellekte son gecerli hali kullanir, yenilemede 503 hatasi bildirir"
- Tür: yeni
- Komut: `(cd server_hardened && ./gradlew :signaling-server:test --rerun --tests "com.securechat.signaling.gercekhayat.Snc05DirectoryKeyQueryFailureTest" --no-daemon --console=plain --info)`
- Çalıştırma: 3/3 geçti
- Beklenen: Dizin son geçerli hâli kullanır ya da hatayı bildirir.
- Gözlenen: `TTL_MILLIS` (60 sn) dolmadan sıcak önbellek varken `keylessUsers` `null` döndüğünde `DirectorySnapshotCache.snapshotFor` son geçerli anlık görüntüyü (aynı ETag ve filtrelenmiş liste ile) döndü. TTL dolduğunda veya önbellek boşken `DirectoryEligibilityUnavailable` fırlattı; uçtan uca `GET /api/v1/directory/snapshot` isteğinde gerçek `OlmPreKeyStore.keylessUsers()` SQL hatası verdiğinde sunucu HTTP `503 Service Unavailable` ve `directory_temporarily_unavailable` gövdesiyle hatayı bildirdi, hata kalkınca HTTP `200 OK` ile geçerli dizine döndü.
- Kanıt:
  ```
  Snc05DirectoryKeyQueryFailureTest > SNC-05 anahtar sorgusu hata verdiginde dizin sicak onbellekte son gecerli hali kullanir, yenilemede 503 hatasi bildirir() STANDARD_OUT
      2026-12-08 15:10:04.105 [securechat-blocking-1 @request#2] ERROR OlmPreKeyStore - [OlmPreKey] Kimlik listesi hatasi: PSQLException

  Gradle Test Executor 1 finished executing tests.

  > Task :signaling-server:test
  Finished generating test XML results (0.01 secs) into: /home/user497/securechat/flutter_securechat/server_hardened/signaling-server/build/test-results/test
  Generating HTML test report...
  Finished generating test html results (0.011 secs) into: /home/user497/securechat/flutter_securechat/server_hardened/signaling-server/build/reports/tests/test

  BUILD SUCCESSFUL in 9s
  8 actionable tasks: 2 executed, 6 up-to-date
  ```
- Not: `DirectorySnapshotCache.kt:128-131` TTL dolduktan sonra eski (stale) önbelleği kullanmak yerine fail-closed olarak `DirectoryEligibilityUnavailable` fırlatıp `HttpRoutes.kt:458-460` üzerinden 503 bildirir; böylece anahtarsız hesapların dizine sızması engellenirken senaryonun "son geçerli hâli kullanır ya da hatayı bildirir" ölçütü her iki durumda da sağlanır.

## Sürüm farkı
eski kaynak yok

## Kapsam dışı gözlemler
- `lib/src/incoming/incoming_message_handler.dart:751-754` — Eski libsignal veya `GROUPSK` gibi kalıcı olarak çözülemeyen zarflar `FormatException` ürettiği için `_EncryptedProcessingResult.rejected()` döner, sunucuya taşıma onayı (`delivery_transport_ack`) gitmez ve aynı zarf her yeniden bağlantıda yeniden teslim edilir.
- `lib/src/chat/security_notice_service.dart:81-82` — Veritabanında henüz sohbet kaydı bulunmayan bir kişiden çözülemeyen ilk mesaj geldiğinde `messageUnreadable` sohbet bulunamadığı için sessizce döner ve kullanıcıya hiçbir uyarı yazılmaz.
- `lib/src/push/push_service.dart:364-366` — `tokenRefreshes` akışıyla gelen yenilenmiş jetonun sunucu kaydı geçici hata alırsa `_registerSafely` yeniden deneme zamanlayıcısı (`_attemptRegistration`) başlatmaz; toparlanma sonraki yaşam döngüsü yenilemesine kalır.
- `test/push_module_test.dart:71-73` — Mevcut jeton yenileme testi ikinci sunucu isteğinin gövdesindeki `fcmToken` değerinin yeni jeton olduğunu ayrıca doğrulamıyor.
- `lib/src/domain/send_message_use_case.dart:190` — Çevrimdışı durumda her mesaj gönderiminde `_signaling.ensureConnected(timeout: Duration(seconds: 8))` beklendiği için ağ erişilemezken mesajların çevrimdışı kuyruğa alınması mesaj başına 8 saniye gecikebiliyor.
- `lib/src/storage/secure_chat_database.dart:2234` — `PendingSignalDao.getAll()` bekleyen sinyalleri yalnızca milisaniye hassasiyetli `createdAt` alanına göre sıralayıp ek bir sıra numarası (tie-breaker) kullanmıyor; aynı milisaniye içinde kuyruklanan kayıtlar diskten yeniden yüklendiğinde rastgele `deliveryId` birincil anahtar sırasına göre yer değiştirebilir.
- `server_hardened/signaling-server/src/main/kotlin/com/securechat/signaling/ConnectionManager.kt:1121` — KDoc yorumu bayat `sdp_offer` eşiğini 30 saniye yazıyor, ancak 1137. satırdaki gerçek eşik `60_000L` (60 saniye).
- `lib/src/media/call_manager.dart:1307-1311` — 60 saniye teklif yaş filtresi yalnızca `ref != null` koşuluna bağlı; `offerRef` içermeyen eski/düz bir `sdp_offer` 61 saniyeden eski olsa bile yaş filtresine takılmadan çaldırma yoluna girebilir.
- `lib/src/contacts/private_contact_discovery.dart:659-664` — `_loadConfig` HTTP 503 için `DirectoryServiceUnavailableException` fırlatırken `_fetchSnapshot` aynı 503 (`directory_temporarily_unavailable`) yanıtında genel `PrivateDirectoryException` fırlatıyor.
- `lib/src/incoming/incoming_message_handler.dart:446` — `processed-delivery:<token>` ve `IncomingDelivery` (`lib/src/crypto/incoming_delivery.dart:79`) kayıtlarının saklama süresi yerel cihaz saatine (`DateTime.now()`) göre denetleniyor; cihaz saati 30 günden fazla ileri alındığında tekilleştirme ve kesintiden devam kayıtları erken geçersiz sayılabilir.
- `server_hardened/signaling-server/src/main/kotlin/com/securechat/signaling/ConnectionManager.kt:973` — Kuyruk dolu durumunda gönderenin 503 alacağını belirten kaynak yorumu WebSocket teslim yolunun gerçek davranışıyla çelişiyor.
- `server_hardened/signaling-server/src/main/kotlin/com/securechat/signaling/FcmPushSender.kt:634` — `forDeliveryTest` yardımcı kurucusu `tokenRemover` parametresini no-op (`{ _, _ -> }`) sabitlediği için FCM `UNREGISTERED` token silme akışı mevcut birim test paketinde hiç kapsanmamıştı.
- `server_hardened/signaling-server/src/main/kotlin/com/securechat/signaling/db/RedisManager.kt:35` — `setMinEvictableIdleTime(Duration)` çağrısı Jedis 5.1.2 derlemesinde deprecated uyarısı üretiyor.

## Eklenen dosyalar
- `qa/gercek_hayat/sur_02_bayat_yetenek_kaydi_test.dart` — SUR-02
- `qa/gercek_hayat/sur_03_ipucu_anahtarsiz_push_test.dart` — SUR-03
- `qa/gercek_hayat/sur_04_taninmayan_sinyal_turu_test.dart` — SUR-04
- `qa/gercek_hayat/sur_05_eski_libsignal_groupsk_zarfi_test.dart` — SUR-05
- `qa/gercek_hayat/sur_06_sema_1_22_gecis_test.dart` — SUR-06
- `qa/gercek_hayat/sur_07_sifreleme_gecisi_yarida_kesilme_test.dart` — SUR-07
- `qa/gercek_hayat/sur_08_grup_dolgu_yetenegi_eksik_uye_test.dart` — SUR-08
- `qa/gercek_hayat/ark_13_izin_jeton_sunucu_ayrimi_test.dart` — ARK-13
- `qa/gercek_hayat/ag_01_rehber_zaman_asimi_yeniden_deneme_test.dart` — AG-01
- `qa/gercek_hayat/ag_02_429_bekleme_suresi_yeniden_baslatma_test.dart` — AG-02
- `qa/gercek_hayat/ag_03_dolu_liste_esleme_hatasi_test.dart` — AG-03
- `qa/gercek_hayat/ag_04_soket_kapanirken_mesaj_test.dart` — AG-04
- `qa/gercek_hayat/ag_05_anahtar_yayini_ilk_yanit_kaybi_test.dart` — AG-05
- `qa/gercek_hayat/ag_06_cevrimdisi_50_mesaj_sira_test.dart` — AG-06
- `qa/gercek_hayat/ag_07_server_shutdown_yeniden_baglanma_test.dart` — AG-07
- `qa/gercek_hayat/ara_01_es_zamanli_teklif_glare_test.dart` — ARA-01
- `qa/gercek_hayat/ara_02_hangup_sonrasi_teklif_test.dart` — ARA-02
- `qa/gercek_hayat/ara_03_eski_teklif_61sn_test.dart` — ARA-03
- `qa/gercek_hayat/ara_04_ret_sonrasi_yeni_arama_test.dart` — ARA-04
- `server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Ara05Alici40SaniyeBaglantiTest.kt` — ARA-05
- `qa/gercek_hayat/ara_06_cevrimdisi_zaman_asimi_cevapsiz_test.dart` — ARA-06
- `qa/gercek_hayat/ara_07_cift_teklif_tek_ekran_test.dart` — ARA-07
- `qa/gercek_hayat/ara_10_alici_saati_ileride_test.dart` — ARA-10
- `qa/gercek_hayat/ara_11_ice_teklif_hangup_sirasi_test.dart` — ARA-11
- `qa/gercek_hayat/ara_12_acilamayan_sinyal_sonraki_teklif_test.dart` — ARA-12
- `qa/gercek_hayat/reh_01_telefon_bicimleri_ayni_ozet_test.dart` — REH-01
- `qa/gercek_hayat/reh_02_ayni_numara_iki_farkli_ad_test.dart` — REH-02
- `qa/gercek_hayat/reh_03_bes_bin_kisilik_rehber_test.dart` — REH-03
- `qa/gercek_hayat/reh_04_silinen_kisi_otomatik_ve_elle_test.dart` — REH-04
- `qa/gercek_hayat/reh_05_dizin_anahtar_sorgusu_hata_test.dart` — REH-05 (istemci)
- `server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Reh05DirectoryKeyQueryFailureTest.kt` — REH-05 (sunucu)
- `qa/gercek_hayat/reh_06_izinsiz_arka_plan_esleme_test.dart` — REH-06
- `qa/gercek_hayat/reh_07_esleme_surerken_oturum_degisimi_test.dart` — REH-07
- `qa/gercek_hayat/reh_12_kurtarma_anahtar_yayini_baglanti_donusu_test.dart` — REH-12
- `qa/gercek_hayat/msj_01_push_ve_soket_ayni_zarf_test.dart` — MSJ-01
- `qa/gercek_hayat/msj_03_cihaz_saati_sapmasi_test.dart` — MSJ-03
- `qa/gercek_hayat/msj_05_eszamanli_grup_oturumu_test.dart` — MSJ-05
- `qa/gercek_hayat/msj_06_uye_cikarma_ve_gonderim_yarisi_test.dart` — MSJ-06
- `server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Msj07KuyrukDoluGonderenBildirimiTest.kt` — MSJ-07
- `qa/gercek_hayat/msj_08_dosya_aktarimi_kanal_kesilmesi_test.dart` — MSJ-08
- `server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc01RedisRestartQueueTest.kt` — SNC-01
- `server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc02ServerRestartPendingOfferTest.kt` — SNC-02
- `server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc03FcmUnregisteredDeletesTokenTest.kt` — SNC-03
- `server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc04TwoCallWakesWithin3sTest.kt` — SNC-04
- `server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/gercekhayat/Snc05DirectoryKeyQueryFailureTest.kt` — SNC-05
- `qa/gercek_hayat/RAPOR.md` — 50 senaryonun birleştirilmiş gerçek hayat test raporu
