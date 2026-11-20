# iOS PushKit / VoIP — Mac tarafi uygulama kilavuzu

Tarih: 2026-11-02 · Hedef: kapali iPhone'da gelen aramanin calmasi

Bu dokuman karar kaydi ve dogrulama listesidir, uygulama talimati degil.
Kodun tamami — sunucu ve iOS native dahil — bu depoda yazilir; Mac yalniz
derleme, XCTest ve cihaz testi icin kullanilir.

Boyle kurulmasinin sebebi: bu depoda yazili olmayan baglamlar var (Olm ratchet
sahipligi, audit parity kurallari, gizlilik sozlesmesi, CallKit entegrasyonunun
mevcut ic yapisi). Bunlari spec'ten yeniden tureten bir model yanlis yerden
baslar. 2026-10-30'da baska bir modelin urettigi guvenlik raporu bunun ornegi:
public key karsilastirmalarini CVSS 7.5 "timing attack" ilan etti, sunucunun
hic tutmadigi mesaj anahtarlarini sizdirdigini yazdi ve hic yapmadigi
duzeltmelerin makbuzunu kesti.

---

## 0. Is bolumu

**Bitti (commit `e46bf50`)** — `ApnsVoipPushSender`: ES256 JWT uretimi, APNs
HTTP/2 istegi, header sozlesmesi, Apple hata kodlarinin siniflandirilmasi, JWT
rotasyonu, log redaksiyonu. 14 test. Yapilandirma yoksa `null` doner ve sunucu
aynen eskisi gibi calisir, yani bu kod zaten canlida durabilir.

**Bu depoda yazilacak (sirayla):**

1. `ApnsVoipTokenStore` + `V32__apns_voip_tokens.sql` — VoIP token'i ayri
   tabloda, `fcm_tokens` yoluna dokunmadan; ayni blind-index + AEAD + retention
   modeli
2. `POST /api/v1/apns/voip/register` ve `.../unregister` route'lari
3. `ConnectionManager` cagri yolunun iOS kayitlari icin VoIP gondericiyi
   kullanmasi, `TOKEN_INVALID` sonucunda satirin silinmesi
4. `AppDelegate.swift` icinde PushKit (5. bolum) + Dart koprusu (6. bolum)
5. Push hint anahtari iOS karsiligi (7. bolum)

**Mac'te yapilacak:** bundle id degisikligi (2. bolum, Xcode projesi),
Apple portal islemleri (3. bolum), capability isaretleri (4. bolum),
`tool/verify_ios_on_macos.sh` ve 9. bolumdeki cihaz testleri.

**Burada dogrulanabilen:** `tool/audit_ios_readiness.dart` parity ve plist
kapisi, `flutter analyze`, `flutter test`, sunucu paketi. **Burada
dogrulanamayan:** Swift derlemesi. Ilk derlemede API imza ve optional
hatalari beklenir; cikti `ios-build-logs` dalina konup burada duzeltilir.

---

## 1. Once bilinmesi gereken uc kural

Bu uc kural ihlal edilirse hata mesaji almazsin; ozellik sessizce calismaz.

**1 · iOS 13'ten beri her VoIP push, handler icinde SENKRON olarak
`reportNewIncomingCall` cagirmak zorundadir.** Cagirmazsan iOS once uygulamayi
oldurur, tekrarlanirsa VoIP push gondermeyi tamamen keser ve bu durum
uygulama yeniden kurulana kadar duzelmez. `completion()` cagrisindan ONCE
raporlanmali. Asenkron bir is (ag, veritabani, Dart'in boot etmesi)
beklenemez.

**2 · `apns-topic` degeri `<bundleId>.voip` olmak zorundadir.** Yanlis topic'i
Apple 200 ile kabul eder ve push'u uygulamaya hic teslim etmez. Sunucu tarafi
`.voip` ekini zorunlu kiliyor (`ApnsVoipPushSender.fromEnvironment`), ama
bundle id'nin kendisi yanlissa bu kontrol yakalayamaz.

**3 · Arayan adini Swift'te cozmeye calismayin.** Olm oturum durumu Dart
tarafinda, SQLCipher veritabaninda tutuluyor. Swift'ten ayni ratchet'i
ilerletmek oturum durumunu bozar ve sonraki mesajlar cozulemez hale gelir. Bu
karar 2026-10-07'de "secenek c" olarak verildi. Dogru akis 5. bolumde: once
jenerik cagri, Dart baglandiktan sonra `CXCallUpdate` ile gercek arayan.

---

## 2. Bundle id — ilk is, cunku her seyi etkiliyor

**TAMAM (2026-11-03).** iOS bundle id `com.elcim.app` oldu; App ID Apple
portalinda bu kimlikle kayitli. `com.securechat.app` kullanilamadi: Apple'da
baska bir takim tarafindan alinmis ("not available").

```
ios/Runner.xcodeproj/project.pbxproj   PRODUCT_BUNDLE_IDENTIFIER = com.elcim.app
lib/src/push/push_service.dart:128     iosBundleId: 'com.elcim.app'
android/app/build.gradle.kts:29        applicationId = "com.securechat.app"   (degismedi)
```

Android `applicationId` simdilik ayni kaliyor -- Play sonraki asama. Paket adi
Play URL'inde gorundugu icin oraya cikmadan hizalanmasi gerekir.

VoIP topic'i bundle id'ye bagli: `APNS_VOIP_TOPIC=com.elcim.app.voip`. Topic
env'den geliyor, kodda sabit yok.

Dokunulacak yerler: `project.pbxproj` (Runner ve RunnerTests hedefleri),
`android/app/build.gradle.kts`, Firebase yapilandirmasi (iOS app id
`SECURECHAT_FIREBASE_IOS_APP_ID` build-time define ile geliyor; Android
`google-services.json`). `Info.plist` zaten `$(PRODUCT_BUNDLE_IDENTIFIER)`
kullaniyor, elle degistirilmesi gerekmiyor.

Bu kalem bu dokumanin kapsaminda degil ama **onkosulu**. Ayri bir commit
olarak, APNs isine girmeden once yapilmali.

---

## 3. Apple tarafi ve sunucu yapilandirmasi

Apple Developer portalinda:

1. **Certificates, Identifiers & Profiles → Keys → yeni key** → "Apple Push
   Notifications service (APNs)" isaretle → olustur → `.p8` dosyasini indir.
   **Bir kez indirilebilir**, kaybedilirse yeni key uretmek gerekir.
2. Ayni ekranda gorunen **Key ID** (10 karakter) not edilir.
3. **Team ID** uyelik sayfasindan alinir (10 karakter).
4. **Identifiers → App ID** → Push Notifications capability acik olmali.

Tek bir `.p8` hem sandbox hem production icin, hem VoIP hem normal push icin
gecerlidir. Ayri bir "VoIP Services Certificate" uretmek gerekmez; o eski,
sertifika tabanli yontemdir.

Sunucu ortam degiskenleri (`SecretSource` `_FILE` bicimini destekler):

```
APNS_VOIP_KEY_P8_FILE   /run/secrets/apns_voip_key.p8     # gizli
APNS_VOIP_KEY_ID        ABCDE12345
APNS_VOIP_TEAM_ID       TEAM123456
APNS_VOIP_TOPIC         com.elcim.app.voip
APNS_VOIP_HOST          api.push.apple.com                # TestFlight / App Store (varsayilan)
# Gelistirme profiliyle imzalanmis cihaz derlemesi icin:
# APNS_VOIP_HOST        api.sandbox.push.apple.com
```

Bunlarin **hepsi** ya da **hicbiri** verilir. Yarim yapilandirma startup'ta
`IllegalArgumentException` ile reddedilir — bilerek, cunku "VoIP acik
saniliyor ama push hic gitmiyor" durumu kapali olmaktan daha kotudur.

> Sandbox ve production ayri APNs ortamlaridir. Gelistirme profiliyle
> imzalanmis bir build sandbox token'i uretir; TestFlight ve App Store
> build'leri production token'i uretir. Esas olan son imzali uygulamanin
> `aps-environment` yetkisidir. Ortamlar karistirilirsa Apple
> `BadDeviceToken` donebilir. Sunucu host'u baslangicta okur; ayar
> degisikliginden sonra signaling sureci yeniden baslatilmalidir.
> Gecersiz sayilan token sunucudan silinmisse, uygulamayi tamamen kapatip
> yeniden acmak token kaydini yeniler; uygulamayi silmek gerekmez.
>
> Kaynak: [Apple — APS Environment Entitlement](https://developer.apple.com/documentation/BundleResources/Entitlements/aps-environment).

2026-11-19 TestFlight incelemesinde bu uyusmazlik canli sunucuda dogrulandi:
hem `dev.env` hem calisan Java surecinin ortami sandbox host'unu kullaniyordu.
Sayaclarda bir `TOKEN_INVALID` sonucu vardi; HTTP gerekcesi production log
seviyesinde kayitli olmadigindan bunun `BadDeviceToken` oldugu ayrica
kanitlanmadi. Token reddinde `FcmPushSender` ilgili VoIP kaydini siliyor;
istemcinin ayni surecte 24 saatlik kayit onbellegi oldugundan yeniden acilis
bu durumda onemli.

Host `api.push.apple.com` olarak degistirildi, ayar dosyasi yedeklendi ve
**ayni JAR** yeniden baslatildi. Calisan surecin production host'u kullandigi,
`/health` HTTP 200 ve JAR ozetinin degismedigi dogrulandi. Team ID de
`ios_testflight.sh` varsayilaniyla eslesiyor. Bu degisiklik iOS build'i veya
TestFlight incelemesi gerektirmiyor. Kilitli cihazda gercek arama ve kabul/ret
dogrulamasi henuz bekliyor; APNs HTTP 200 tek basina cihaz teslim kaniti degil.

---

## 4. Xcode capability'leri

`Runner` hedefi → Signing & Capabilities:

- **Push Notifications** capability ekli olmali.
- **Background Modes** → **Voice over IP** isaretli olmali. `Info.plist`
  icinde `UIBackgroundModes` altinda `voip` zaten var ve orada kalmali —
  CallKit'in kendisi de bu modu gerektiriyor, yalniz PushKit degil.

`Info.plist`'ten `voip` satirini **kaldirmayin**. Daha once bir kez
kaldirilmaya calisildi ve `tool/audit_ios_readiness.dart` bunu
`CallKit outgoing calls require UIBackgroundModes voip` ile reddetti.

---

## 5. Swift — PKPushRegistry

Mevcut CallKit kodu `AppDelegate.swift` icindeki
`SecureChatCallKitIntegration` sinifinda ve dogru kurulmus: `CXProvider`,
`reportIncoming`, `CXCallUpdate` ve `answerCompletions` hepsi var. PushKit
bunun yanina eklenir, yerine degil.

### 5.1 Kayit

`AppDelegate` icinde, `didFinishLaunchingWithOptions` sirasinda:

```swift
import PushKit

private var voipRegistry: PKPushRegistry?

// didFinishLaunchingWithOptions icinde:
let registry = PKPushRegistry(queue: .main)
registry.delegate = self
registry.desiredPushTypes = [.voIP]
voipRegistry = registry
```

Registry'yi **guclu bir referansta tutun**; yerel degisken olarak
birakilirsa serbest kalir ve token hic gelmez.

### 5.2 Token

```swift
extension AppDelegate: PKPushRegistryDelegate {
  func pushRegistry(
    _ registry: PKPushRegistry,
    didUpdate pushCredentials: PKPushCredentials,
    for type: PKPushType
  ) {
    let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
    // Dart'a bildir; Dart sunucuya kaydeder.
    channel.invokeMethod("onVoipPushToken", arguments: ["token": token])
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didInvalidatePushTokenFor type: PKPushType
  ) {
    channel.invokeMethod("onVoipPushToken", arguments: ["token": ""])
  }
}
```

Token hex string olarak gonderilir — APNs `/3/device/<token>` yolunda bu
bicimi bekler. Base64 **degil**.

Token her uygulama baslangicinda gelmeyebilir ama degistiginde mutlaka gelir;
Dart tarafi en son gordugu degeri saklayip her acilista sunucuyla
senkronlamali (FCM token'i icin `push_service.dart` ayni deseni kullaniyor).

### 5.3 Push alindiginda — kritik sira

```swift
func pushRegistry(
  _ registry: PKPushRegistry,
  didReceiveIncomingPushWith payload: PKPushPayload,
  for type: PKPushType,
  completion: @escaping () -> Void
) {
  // 1. ONCE cagriyi bildir. Ag, veritabani ya da Dart beklenmez.
  //    Jenerik etiket kullanilir: gercek arayan henuz bilinmiyor ve
  //    bilinmesi de gerekmiyor.
  let callId = (payload.dictionaryPayload["c"] as? String) ?? UUID().uuidString
  callIntegration.reportIncoming(
    callId: callId,
    peerName: "Elçim aramasi",
    hasVideo: false
  ) { _ in
    // 2. Sistem cagriyi kabul ettikten SONRA completion.
    completion()
  }

  // 3. Dart'i uyandir; baglanip ciphertext'i cozecek ve gercek arayani
  //    CXCallUpdate ile yerine koyacak.
  channel.invokeMethod("onVoipPush", arguments: [
    "callId": callId,
    "hint": payload.dictionaryPayload["k"] as? String ?? "",
  ])
}
```

Sunucunun gonderdigi govde yalniz `{"k":"<muhurlenmis tur ipucu>"}` ya da
`{}` iceriyor (bkz. `ApnsVoipPushSender.send`). Icinde alici, gonderen ya da
cagri kimligi **yok** — gizlilik sozlesmesi geregi. Yukaridaki `"c"` alanini
kullanmak istersen sunucu tarafinin da onu eklemesi gerekir; o karar Linux
tarafinda verilecek, su an yok. Yoksa `UUID()` ile uret ve Dart baglandiginda
gercek `callId` ile eslestir.

### 5.4 Iki asamali arayan adi

Dart baglanip `sdp_offer`'i cozdukten sonra, mevcut
`native_call_integration.dart` yolundan `CXCallUpdate` gonderilir:

```swift
func updateCaller(callId: String, peerName: String, hasVideo: Bool) {
  guard let uuid = uuidByCallId[callId] else { return }
  let update = CXCallUpdate()
  update.localizedCallerName = peerName
  update.hasVideo = hasVideo
  provider?.reportCall(with: uuid, updated: update)
}
```

`SecureChatCallKitIntegration` icinde `uuidByCallId` zaten var; yeni bir
method channel metodu (`updateNativeCallerIdentity` gibi) eklemek yeterli.

Gizlilik modu acikken gercek ad yerine jenerik etiket kalmali —
`IOS_PLATFORM_DIFFERENCES.md` bu davranisi "CallKit/Telecom privacy modunda
kisi adi ve account ID yerine generic etiket kullanir" diye tanimliyor.

---

## 6. Dart koprusu ve audit — atlanmasi kolay bir tuzak

`tool/audit_ios_readiness.dart` Dart ve native method listelerini
karsilastiriyor, ama **yalniz bes dosyayi tariyor**:

```dart
const _dartBridgeSources = [
  'lib/src/platform/native_bridge.dart',
  'lib/src/media/native_call_integration.dart',
  'lib/src/media/call_tone_service.dart',
  'lib/src/diagnostics/crash_reporter.dart',
  'lib/src/storage/legacy_room_importer.dart',
];
```

`lib/src/push/push_service.dart` bu listede **degil**. Sonucu: oradaki
`getOrCreatePushHintKey` cagrisi parity kontrolunden kaciyor ve audit, iOS
tarafinda o metot hic yokken bile `iOS method eslesmesi: 30/30` diyor.

Yani yeni PushKit metotlarini eklerken:

1. Metotlari yukaridaki dosyalardan birine koy, **ya da** yeni dosyayi
   `_dartBridgeSources` listesine ekle. Aksi halde audit onlari hic kontrol
   etmez ve bir tarafta eksik kalmalari fark edilmez.
2. `AppDelegate.swift`'e eklenen her metot Dart sozlesmesinde de bulunmali;
   bulunmazsa audit `Dart sozlesmesi olmayan Swift channel metodu` ile duser.
3. Yalniz Android'de olmasi gereken bir metot varsa `_androidOnlyMethods`
   kumesine eklenmeli. Su an orada yalniz `exportLegacyRoomDatabase` ve
   `archiveLegacyRoomDatabase` var.

Native'den Dart'a giden cagrilar (`onVoipPush`, `onVoipPushToken`) ters
yonde oldugu icin bu parity kontrolune girmez; onlarin sozlesmesi
`nativeCallAction` deseninde ayrica kontrol ediliyor
(`audit_ios_readiness.dart:114`). Yeni ters-yon cagrilari icin benzer bir
kontrol eklemek iyi olur.

---

## 7. Push hint anahtari (B3) — Keychain erisilebilirlik sinifi

Android'de `PushHintKeyStore` 32 baytlik bir anahtar uretip Keystore
anahtariyla AES-GCM ile sarmalayip SharedPreferences'ta tutuyor ve URL-safe
base64 (no wrap, no padding) olarak donuyor. Sunucu tam 32 bayt bekliyor
(`PushHintCipher`: `require(key.size == KEY_BYTES)`).

iOS karsiligi Keychain ile yazilacak. **Kritik karar:** erisilebilirlik
sinifi `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` olmali.
`WhenUnlocked` kullanilirsa, VoIP push cihaz kilitliyken geldiginde — yani
tam ihtiyac duyulan anda — anahtar okunamaz ve ipucu cozulemez.
`ThisDeviceOnly` eki iCloud Keychain senkronunu engeller; anahtarin cihaz
disina cikmamasi gizlilik sozlesmesinin geregi.

Anahtar **kalici** olmali: sunucu onu kayitla birlikte sakliyor ve ipucunu
onunla muhurluyor. Her acilista yeni anahtar uretilirse ipuclari cozulemez.

Dart tarafinda `push_service.dart:189` satirindaki

```dart
if (kIsWeb || !Platform.isAndroid) return null;
```

kosulu iOS'u da kapsayacak sekilde gevsetilmeli, ve ayni dosya
`_dartBridgeSources`'a eklenmeli (6. bolum).

---

## 8. Notification Service Extension (B4)

Mesaj bildirimlerinin cihazda zenginlestirilmesi icin ayri bir Xcode hedefi
gerekiyor. Bu, `project.pbxproj` uzerinde yeni target, kendi bundle id'si
(`com.elcim.app.NotificationService`), kendi provisioning profili ve kendi
entitlements dosyasi demek.

**Onemli sinir:** extension ayri bir prosestir. Olm oturum durumuna
dokunamaz (1. bolum, 3. kural). Yani extension mesaj icerigini **cozemez**;
yapabilecegi sey yalniz jenerik bir metni yerellestirmek ve gonderen adini
— zaten cihazda duran rehber eslesmesinden — yerine koymaktir.

Bu nedenle B4, A1 bittikten sonra ayri bir is olarak degerlendirilmeli.
PushKit calismadan once buna girmek, dogrulanamayan iki degisikligi ayni
anda acik tutmak olur.

---

## 9. Dogrulama

**Linux'ta kosan ve gecmesi zorunlu olanlar** (Mac'te de kosabilirsin):

```bash
dart tool/audit_ios_readiness.dart          # iOS readiness: PASS
flutter analyze --no-pub                     # No issues found
SECURECHAT_SQLCIPHER_PATH=<libsqlcipher yolu> flutter test --no-pub
```

> Linux'ta `libsqlcipher.so.1` kurulu olmasina ragmen kod yalniz `.so.0` ve
> surumsuz `.so` deniyor, bu yuzden `SECURECHAT_SQLCIPHER_PATH` verilmezse
> veritabanina dokunan ~600 test duser. macOS'ta Homebrew yollari zaten
> aday listesinde.

**Mac'te:**

```bash
tool/verify_ios_on_macos.sh                  # plist lint + analyze + test + unsigned release + XCTest
```

**Cihazda — ucretli hesap ve gercek telefon gerektirir.** Su alti durum
ayri ayri denenmeli; ilk ucu gecmeyen bir PushKit uygulamasi hic yok
sayilmali:

1. Uygulama **tamamen kapali** (kaydirarak atilmis) → arama caliyor
2. Ekran **kilitli** → arama caliyor, arayan adi guncellenebiliyor
3. **Dusuk Guc Modu** acik → arama caliyor
4. Ucak modundan cikis sonrasi gelen eski push → bitmis cagri icin hayalet
   cagri gostermiyor (`apns-expiration` 30 sn bunu sinirliyor)
5. Arka arkaya iki arama → ikinci cagri dogru islenip birincisi
   `maximumCallsPerCallGroup = 2` sinirinda kaliyor
6. Cagri reddedildiginde `CXEndCallAction` sunucuya ulasiyor ve karsi taraf
   mesgul sinyali aliyor

---

## 10. Tuzak listesi

| Tuzak | Sonucu | Kacinma |
|---|---|---|
| `completion()` once cagrilir, rapor sonra | iOS VoIP push'u tamamen keser | Rapor her zaman once |
| Asenkron is beklenir, sonra rapor | Ayni sonuc | Jenerik cagriyi hemen bildir |
| `apns-topic` `.voip` eksik | Apple 200 doner, teslim etmez | Sunucu zorunlu kiliyor; bundle id'yi dogrula |
| Sandbox token production host'a | `BadDeviceToken` | `APNS_VOIP_HOST` ve `aps-environment` eslesmeli |
| `PKPushRegistry` yerel degiskende | Token hic gelmez | Guclu referansta tut |
| Token base64 gonderilir | APNs 400 | Hex string |
| Keychain `WhenUnlocked` | Kilitli cihazda ipucu cozulemez | `AfterFirstUnlockThisDeviceOnly` |
| Hint anahtari her acilista yenilenir | Ipuclari cozulemez | Kalici sakla |
| Swift'te mesaj/arayan cozme | Ratchet bozulur, sonraki mesajlar okunamaz | Yalniz Dart cozer |
| Yeni channel metodu listelenmemis dosyada | Audit kontrol etmez, bir taraf eksik kalir | `_dartBridgeSources`'a ekle |
| `Info.plist`'ten `voip` kaldirilir | CallKit giden arama bozulur | Kalmali; audit da reddediyor |
| `.p8` ikinci kez indirilmeye calisilir | Mumkun degil | Ilk indirmede guvenli yere al |

---

## Ilgili dosyalar

| Dosya | Rol |
|---|---|
| `server_hardened/.../ApnsVoipPushSender.kt` | VoIP transport (bitti, `e46bf50`) |
| `server_hardened/.../FcmPushSender.kt` | Android FCM yolu + iOS background push; dokunulmuyor |
| `ios/Runner/AppDelegate.swift` | CallKit entegrasyonu, PushKit buraya eklenecek |
| `lib/src/media/native_call_integration.dart` | Dart -> native cagri koprusu |
| `lib/src/push/push_service.dart` | Token kaydi, hint anahtari |
| `tool/audit_ios_readiness.dart` | Parity ve plist kapisi; her degisiklikten sonra kosulmali |
| `docs/IOS_PLATFORM_DIFFERENCES.md` | Platform davranis sozlesmesi |
