# iOS arama hatasi — teshis ve cozum

Guncelleme: 2026-11-06. Durum: **uygulama kapaliyken gelen arama sorunu
suruyor; son istemci duzeltmesi cihaz dogrulamasi bekliyor.** TOFU kimlik
pini sorununun duzelmesi butun arama senaryolarinin duzeldigini gostermiyor.

## 2026-11-06 — CallKit bildirim yarisi ve kapatmanin yeniden caldirmasi

Paylasilan cihaz kaydi:

```text
10:07:50.480 push received
10:07:50.482 frame SdpOfferSignal
10:07:50.485 reporting ring to the system
10:07:50.507 new incoming reported; fromPush=true
10:07:50.532 new incoming reported; fromPush=false
```

Push ONCE geliyor. `new incoming reported` bildirimin baslangici degil,
CallKit tamamlanma geri cagrisidir. Dart aramayi bildirirken ilk islem
hala suruyor; `pendingPushUuid` yalniz tamamlaninca yazildigi icin ikinci
CallKit kaydi aciliyor. `d59f070` yalniz TAMAMLANMIS Dart raporundan sonra
gelen push'u ele aliyordu ve bu yarisi kapatmiyordu.

Calisma kopyasindaki duzeltmeler:

- UUID ve devam eden bildirim, `reportNewIncomingCall` CAGRILMADAN once
  kaydediliyor. Push/Dart hangi sirayla gelirse gelsin devam eden isleme
  katiliyor; tamamlanma veya hata butun bekleyenlere birer kez bildiriliyor.
- Dart'in oturum kimligi hemen ayni UUID'ye baglaniyor; kabul/ret dogru
  oturuma gidiyor. CallKit tamamlaninca eski push kimligi geri yazilmiyor.
- Dart'in buldugu ad ve video bilgisi jenerik push bilgisiyle ezilmiyor.
- Sonlandirma/reset devam eden bildirimi iptal ediyor. Gec basari
  bildirimi aramayi yeniden kaydetmek yerine CallKit'te sonlandiriyor.
- Tamamlanmis aramaya gec gelen push icin, `reportCall(updated:)`'in
  PushKit yukumlulugunu karsiladigi varsayilmiyor. Ayni UUID ve bilinen
  arayan bilgisiyle `reportNewIncomingCall` kullaniliyor; yalniz
  `CXErrorDomainIncomingCall/callUUIDAlreadyExists` beklenen tekrar
  sonucu olarak ele aliniyor, mevcut arama silinmiyor. Bu yolun gercek
  iOS davranisi cihazda dogrulanmali.
- Sunucuda VoIP tasima secimi `sdp_offer` / `group_call_invite` ile
  sinirlandi. `call_control` artik PushKit uzerinden yeni arama yaratmiyor.
  Android kontrol uyandirmasi ve normal FCM yolu korunuyor. iOS'taki
  normal arka plan push'u teslim garantisi degil; kontrol sinyallerinin
  kuyruk ve mevcut baglanti yolu korunuyor.

Dogrulama:

- `CallWakeTransportTest`'e eklenen kontrol testi eski sunucu kodunda
  basarisiz oldu. Duzeltmeyle tasima, FCM ve arka plan teslim testleri:
  **41 test, sifir hata/atlama**.
- Yasam dongusu, VoIP ve medya Dart testleri: **66 test gecti**.
- `RunnerTests.swift`'e alti native regresyon testi eklendi. Linux'ta
  gercek `SecureChatCallKitIntegration` sinifi ve bu testler Swift 6.0.3
  ile, bulunmayan Apple API'leri test karsiliklariyla derlenerek kosturuldu:
  **6 yeni test ve mevcut 5 CallKit testi gecti**. Bu, gercek
  CallKit/Xcode veya cihaz testi degil.
- UUID rezervasyonunu yeniden tamamlanma geri cagrisina tasiyan gecici
  mutasyon, iki sira testini de bozdu: **beklenen 1 rapor, gercek 2**;
  kabul/ret hedefi de `dart` yerine `push` oldu. Mutasyon depoya uygulanmadi.
- Swift dosyalari sozdizimi kontrolunden gecti. macOS/Xcode derlemesi,
  RunnerTests'in Apple framework'leriyle kosusu ve telefon dogrulamasi
  bu ortamda yapilmadi. Kod henuz dagitilmadi.

Sinir: mevcut 1:1 protokolde push ve SDP ortak `callId` tasimiyor.
Bu yama mevcut gelen aramanin raporlarini birlestiriyor; farkli aramalarin
gecikmis push'larini kesin ayirmak icin ortak kimlik gerekir. ACK'li
teklif teslimi ve bitmis aramanin kimlige gore tekrar engeli ayri acik
islerdir. Bu yama onlari uygulanmis saymaz.

Kaynaklar: [Apple PushKit rehberi](https://developer.apple.com/documentation/PushKit/responding-to-voip-notifications-from-pushkit?changes=_8_4&language=objc),
[ayni UUID ile raporlama hakkinda Apple DTS aciklamasi](https://developer.apple.com/forums/thread/734922).

## Son inceleme — ilk bos arama durumu uyandirma soketini kapatiyor

Kaynak: `ios-build-logs` dali, `107f8b7`,
`calls/20261105-150246-4208924.txt`. Uc ayri soguk acilista:

| Surec | Ilk soket iptali (`open superseded`) | Hemen sonraki durum |
|-------|------------------------------------|--------------------|
| 3789 | 15:00:17.826 | `manual=true hasUser=false` |
| 3801 | 15:00:52.490 | `manual=true hasUser=false` |
| 3818 | 15:02:18.018 | `manual=true hasUser=false` |

Bu durum istemcinin `disconnect()` yoluyla uyumlu: kullanici bilgisi
siliniyor ve soket kusagi artiyor. Kayit bu cagrinin stack trace'ini
icermiyor; kodda ayni sonucu ureten su regresyon testle dogrulandi:

1. `CallManager.sessions` ilk abonelikte mevcut oturumu (`null`) yayimliyor.
2. `AppContainer` bunu `callActivity=false` olarak yasam dongusune iletiyor.
3. `4208924` ile eklenen `isCall && !active` kosulu, bu ilk degeri de
   "arama bitti" sayiyor. Bekleyen VoIP uyandirmasini yok sayarak
   `_releaseBackgroundConnection(ignorePendingWake: true)` cagiriyor.
4. Ilk soket el sikismasindaysa kusak degisikligi yuzunden `superseded`
   oluyor. Sunucunun bu sokete bosaltip sildigi bir teklif varsa kaybolabilir.

Duzeltme: onceki arama durumu saklaniyor; uyandirma penceresini atlayan
kapatma yalnizca **aktif -> pasif** gecisinde yapiliyor. Ilk `false`
bildirimi bekleyen uyandirmanin baglantisini koruyor.

Regresyon testi:
`test/app_lifecycle_module_test.dart`,
`initial idle call snapshot preserves a cold-start VoIP wake`.
Duzeltmesiz `Expected: 'me', Actual: <null>` ile basarisiz;
duzeltmeyle yasam dongusu dosyasindaki 25 test geciyor. Gercek arama
bittiginde, uyandirma penceresi acik olsa bile soketin hemen kapandigini
denetleyen mevcut test de geciyor.

**Olcumun siniri:** "15:00:18'den sonra ayni surec 80 saniye dondu"
sonucu bu kayittan cikmaz. Arada PID degisiyor, soketler yeniden
baglaniyor ve 15:01:13.011'de `PresenceUpdateSignal` isleniyor.
15:01:38'de gelen teklifin ilk aramaya mi sonraki denemeye mi ait oldugu,
arama kimligiyle sunucu kaydi eslestirilmeden soylenemez.

Sunucudaki ping suresini kisaltmak ilk soketin istemci tarafinda iptalini
onlemez; ACK alinmadan silinen teklifi de geri getirmez. ACK'li teslim
ayri bir acik is olarak duruyor. Bu duzeltme icin telefonda yeni derleme
ile uygulama kapali + ekran kilitli kabul/ret ve ardisik arama denemeleri
gerekiyor; cihazda basari henuz dogrulanmadi.

## Belirtiler

Kullanicinin bildirdigi sira:

1. iOS'ta gelen arama ekraninda yalniz "acmak icin kaydir" var, arayan adi
   yerine genel "Elcim Aramasi" yaziyor.
2. iOS reddediyor, Android calmaya devam ediyor; bir sure sonra iOS yeniden
   caliyor.
3. iOS aciyor, Android "caliyor" durumunda kaliyor, arama kurulmuyor.
4. Android kapatiliyor, iOS calmaya devam ediyor.
5. "Sunucu baglantisi kesildi" uyarisi; uygulama oldurulup acilinca bir sure
   sonra baglaniyor.

## Gercek kok neden — TOFU kimlik pini  (`f48b5cf`)

Iki telefon arasinda **hicbir sey** calismiyordu: ne arama, ne mesaj, iki
yonde de. Arama tarafinda gorunen belirti sadece en gurultulu olandi.

Zincir:

1. iOS hesabi silinip yeniden kuruldu; iOS uygulamayla birlikte keychain'i
   de siliyor, yani Olm kimlik anahtari degisti.
2. Android eski kimligi `identities` tablosunda pinlemis durumdaydi.
3. iOS'tan gelen her PreKey oturumu `_acceptInboundSession` icinde
   `identityMismatch` ile reddedildi (`PeerIdentityChangedException`).
4. Android'in giden yonu de kapaliydi: `_createOutboundSession` sunucudan
   gelen bundle'in kimligi pine uymadigi icin ayni istisnayi atiyordu.
5. Dolayisiyla `5734569` ile arama yoluna eklenen oturum onarimi da hicbir
   zaman basarili olamadi: `openFreshSession` kimlik pinine carpiyordu.

Kanit, Android'in kendi logu:

```
15:47:50.539  BG-OUTBOX pending=3     <- 12:40'tan beri ayni uc mesaj
```

Kayitlar `retainUntilReceipt`; makbuz gelmedigi icin silinmiyorlardi. Yani
Android gonderiyordu, iOS cozemiyordu.

Davranis **bilerek** fail-closed'di: prekey bundle'ini degistirebilen kotu
niyetli bir sunucu da tam bu gorunume sahip. Ama cikis yolu yalnizca sohbet
bilgi ekranindaki "Kimligi dogrula" idi ve sistem mesaji kullaniciya ne
yapacagini soylemiyordu. Kullanici iki tarafta da onaylayinca her sey ayni
anda acildi.

Duzeltme (Signal'in uyguladigi ayrim):

- Kullanici o kisinin parmak izini **hic karsilastirmadiysa**
  (`trustedUnverified`, pin ilk temasta kendiliginden kondu) degisiklik
  kabul edilir, eski oturumlar silinir, sohbete gorunur uyari yazilir.
  Gerekce: ilk temas da TOFU'ydu, ayni sunucu ilk seferde de yalan
  soyleyebilirdi; o pini korumanin kazanci sinirli, bedeli sohbetin kalici
  olarak olmesi.
- Kullanici parmak izini **bizzat dogruladiysa** (`trustedVerified`) karar
  onun: oturum fail-closed kalir.
- Ayarlar > Gizlilik > "Kimlik degisiminde onay iste" (varsayilan kapali)
  kati davranisi butun kisilere genisletir (`fbcfda3`).
- Engellenen durumda sistem mesaji artik sonucu ve cikis yolunu soyluyor
  (`90622fd`).
- Onarim basarisiz oldugunda iz birakiyor (`f77f08d`). Onceden tam bu
  durum — oturum onarilamiyor — kayitta hic gorunmuyordu; teshisin
  saatlerce arama yolunda aranmasinin nedeni budur.

## `code=1002`: tasima kopmasi olasiligi; askiya alinma kanitlanmadi (2026-11-05)

`dart:io` soket akisindan gelen her hatayi -- TCP sifirlamasi, TLS hatasi,
okuma hatasi -- `FormatException` degilse 1002'ye ceviriyor
(`websocket_impl.dart`, `onError` dali: `_close(WebSocketStatus.protocolError)`).
Dolayisiyla 1002 tek basina "karsi taraf protokolu ihlal etti" ya da
"iOS sureci askiya aldi" demek degil; tasima hatasindan da uretilebilir.

Onceki incelemede bu olasiligi destekleyen gozlemler:

- nginx ile Ktor arasindaki tam trafik yakalamasinda **tek bir 1002
  cercevesi yok**. Yakalanan butun kapanislar: `1008 Gecersiz token`,
  `1013 Call-capable session active`, `1000 Yeni baglanti`,
  `1000 Client disconnect`.
- Sebep alani BOS. Bu tek basina kaynak kaniti degil; bir close
  cercevesinin aciklama metni bos olabilir.
- Zamanlama: baglandiktan 17-32 saniye sonra. iOS'un VoIP uyandirmasindan
  sonra verdigi arka plan calisma butcesiyle ayni mertebe.

Bu gozlemler iOS'un sureci askiya aldigini kesinlestirmiyor. Alttaki
akis hatasi ve surec yasam dongusu eslestirilmeden kapanisin kaynagi
acik kaliyor. Son inceleme ayrica istemcinin kendi kapatma yolunda,
aski davranisindan bagimsiz bir kusur buldu (yukarida).

Teslim tasariminda acik kalan risk: sunucu alicinin islemedigi bir sokete
yazmayi basarili sayabilir. ACK tutulmadigi icin teklif kaybolabilir.
Bu mekanizma cihazdaki belirtiyi aciklayabilir; belirli bir aramada bunu
kesinlestirmek icin sunucu ve istemci kayitlari ayni arama kimligiyle
eslestirilmeli.

Ayrica elenen hipotezler: istemci sikistirmasi (yakalamada butun
cerceveler `rsv=0`), ve `permessage-deflate` uyusmazligi.

## Eski bolum — `code=1002` ilk gozlem (2026-11-05)

Istemci ve sunucu tarafindaki butun kayip yollari kapatildiktan sonra kalan
belirti su: arka arkaya yapilan aramalarin ikincisinde iOS hic calmiyor,
arayan kapatma dugmesine bastigi AN caliyor.

Kayit sebebi soyluyor:

```
11:43:32.260  [ws] closed by peer; code=1002 reason= manual=false
11:43:32.295  [callkit] new incoming reported; fromPush=true   <- iOS tam burada caldi
11:43:42.843  [ws] frame SdpOfferSignal                        <- teklif 10 sn sonra
```

Kapanmalar DUZENLI: 11:43:32.260 ve 11:44:02.585, yani 30,3 saniye arayla.
Istemci 20 saniyelik `pingInterval` kullaniyor (`signaling_service.dart`).

Zincir: soket oluyor, sunucu bunu henuz bilmiyor, teklifi o sokete yaziyor
ve yazma BASARILI donuyor. Teklif kuyruga alinmadigi icin kopyasi da yok;
telefon hic calmiyor. Arayan kapattiginda soket artik kopmus oluyor, sunucu
cevrimdisi goruyor ve `call_control` push'u gidiyor -- iOS o anda caliyor.

Iki ayri is:

1. **1002'nin sebebi.** Uygulama kodunda 1002 YOK, sunucu logunda o ana ait
   uyari yok, nginx yukseltmeden sonra yalniz TCP tuneli oldugu icin
   WebSocket kapanis cercevesi uretemez. Kalan iki aday: Ktor'un kendi
   cercevesi ya da `dart:io`'nun gelen veride protokol hatasi gormesi. Bir
   sonraki deney: istemcide `permessage-deflate` sikistirmasini kapatmak
   (RSV biti uyusmazligi tam bu hatayi uretir).
2. **ACK'siz teslim.** Sokete yazmak teslim kaniti degil. Dogru cozum arama
   acan sinyali hem gondermek hem kuyruga yazip uyandirma push'u atmak;
   istemci tekrari zaten yok sayiyor (`CallManager._handleOffer`). Bir
   denemede `BackgroundCallDeliveryIntegrationTest` tum suite kosusunda
   `awaitOnline`'da dustu ve nedeni ACIKLANAMADI, bu yuzden degisiklik
   GERI ALINDI. Tekrar denemeden once `addConnection` kabul mantigi ve bu
   sinifin paylasilan durumu anlasilmali.

## Kok nedenler

### 1. Ayni anda iki WebSocket acilmasi  (`efbdf38`)

`WebSocketSignalingService._open` durumu `connecting` olarak **ilk
`await`'ten sonra** yaziyordu:

```dart
final token = await _tokenProvider?.call() ?? _accessToken;   // async bosluk
...
_setStatus(null, SignalingConnectionState.connecting);
```

VoIP uyandirmasi ile ag degisikligi bildirimi bu boslukta cakistiginda iki
cagri da "zaten baglaniyor" kontrolunu geciyor ve iki soket aciliyor. Cihaz
kaydindaki kanit:

```
18:24:22.053710  [ws] open dialing     <- uyandirma
18:24:22.054380  [ws] open dialing     <- ag degisikligi, 0.7 ms sonra
18:24:22.461     [ws] open connected
18:24:22.484     [ws] open superseded
```

Sonucu sunucu tarafi aciklıyor. `ConnectionManager.deliverOfflineMessages`
kuyruktaki mesaji gonderdikten **hemen sonra** Redis'ten siliyor:

```kotlin
session.send(Frame.Text(message))
// Remove only after send.
RedisManager.use { jedis -> jedis.zrem(key, stored) }
```

Sira sudur:

1. Soket A baglanir; sunucu `sdp_offer` dahil kuyrugu A'ya basar ve siler.
2. 0.7 ms sonra soket B baglanir; `connections.put` A'yi `NORMAL
   "Yeni baglanti"` ile kapatir.
3. Yerelde A'nin cerceveleri generation kontrolunde atilir.
4. Teklif ne Redis'te ne istemcide. Ustune `sdp_offer` icin 30 saniyelik
   bayatlik filtresi var, yani yeniden gonderilse bile atilir.

Teklif gelmediginden arama hic kurulmuyor — belirti 3. Arayan adinin
jenerik kalmasi ise tek basina kayip kaniti DEGIL: `showNotificationContent`
kapali oldugunda ad bilerek gizleniyor
(`native_call_integration.dart`, `redactIdentity`).

**Duzeltme:** acilislar tek bir `_openInFlight` gelecegi arkasinda siraya
alindi; `connect()` ve `retryConnection()` ucustaki acilisi bekliyor.
Regresyon testi duzeltme olmadan `Expected: <1>  Actual: <2>` veriyor.

### 2. Durum `connecting`'de takili kaliyordu  (`23dbf17`)

`_closeSocket` kusagi artiriyor ama durumu `connecting` birakiyordu. Sonraki
her `_open` "zaten baglaniyor" deyip cikiyor, `/ws` bir daha telde
gorunmuyordu. Telemetri de hata saymiyordu, cunku hic deneme yoktu —
belirti 5.

### 3. Uyandirma, jeton yenileme geri cagrisini siliyordu  (`581a3ed`)

VoIP uyandirmasi `connect()` cagiriyor ve `refreshToken` gecirmiyordu; bu,
uygulamanin kurdugu geri cagriyi `null`'a eziyor. Sunucu
`VIOLATED_POLICY` (1008, "Credentials superseded") ile kapattiginda istemci
jetonu yenileyemiyor, ayni olu jetonla donup duruyordu. Cihazdaki sayaclar:
`baglanti 8 / tekrar deneme 4 / kimlik reddi 3`.

**Duzeltme:** soket zaten bu kullaniciya aitse `retryConnection()`
kullaniliyor; o, saklanan parametreleri yenileme geri cagrisi dahil koruyor.

### 4. CallKit kabul eylemi cok erken tamamlaniyordu  (`c893bc9`)

Apple'in PushKit rehberi net:

> If the recipient of a call answers before the app establishes a connection
> to your server, don't fulfill the `CXAnswerCallAction` object sent to the
> `provider(_:perform:)` method of your delegate immediately. Instead, wait
> until you establish a connection and then fulfill the object.

Biz `action.fulfill()`'i ayni run loop'ta cagiriyorduk. iOS aramayi
"cevaplandi" sayiyor, oysa Dart'in oturumu ve soketi yok: `ACCEPT` arayana
hic gitmiyor, arayan calmaya devam ediyor — belirti 3.

Ayni rehber baglanti kurulamazsa `reportCall(with:endedAt:reason: .failed)`
cagrilmasini soyluyor. Bunu hic yapmiyorduk, bu yuzden kurulamayan arama
sonsuza kadar caliyordu — belirti 4.

**Duzeltme:** CallKit ekranindan gelen kabul, Dart sonucu bildirene kadar
bekletiliyor (`pendingAnswerActions`). Basarili ise eylem tamamlanir;
basarisizsa ya da CallKit'in kendi eylem zaman asimi dolarsa arama
"basarisiz" olarak kapatilir. Beklerken iOS ekraninda "baglaniyor" gorunur,
bu Apple'in tasarladigi davranis.

## Sunucu tarafi temiz

2026-11-04 07:04 UTC olcumleri:

- `securechat_apns_voip_pushes_total{outcome="DELIVERED"} 13`,
  `FAILED 6` (6'si eski). **Bu sayac APNs'in HTTP 200 yanitinda artiyor**
  (`ApnsVoipPushSender.classify`), cihazdan gelen bir teslim onayi degil.
- `apns_voip_tokens` tablosunda gecerli satir var
- Bir aramanin tam zinciri kayitta gorunuyor:
  `[call] active session set` -> 10 x `[Q] Alici cevrimdisi, kuyruga eklendi`
  -> `[+] Kullanici baglandi (toplam: 2)` -> `[D] 10 offline mesaj iletildi`
- `[!] Connection admission refused` **beklenen** davranis: arka plan izolati
  `callCapable=false` ile geliyor, arama yapabilen oturum varken reddediliyor

Yani APNs itmesi ulasiyor, iOS uyaniyor, teklif iniyor. Kopma hep bundan
sonrasindaydi.

## Cihaz olcumu (2026-11-04, duzeltmelerden sonra)

Android arayan, iOS aranan. Android `Telecom` kaydi ile iOS `log collect`
ayni saat uzerinden eslestirildi.

| Arama | DIALING | DISCONNECTED | Sure | iOS uyanisi |
|-------|---------|--------------|------|-------------|
| TC@32 | 10:45:55 | 10:46:16 | 21 s | — |
| TC@33 | 10:55:21 | 10:55:52 | 31 s | 10:55:50 (**+29 s**) |
| TC@34 | 10:57:51 | 10:58:09 | 18 s | 10:57:53 (+2,4 s) |
| TC@35 | 11:02:05 | 11:02:48 | 43 s | 11:02:07 (+2,4 s) |

Dogrulanan: iOS tarafinda `[voip] wake retrying` ve **tek** `[ws] open
dialing` goruluyor, `connected=true` donuyor, `PUSH-FAIL` kayboldu. Yani
1, 2 ve 3 numarali kok nedenler sahada kapandi.

Kapanmayan: **hicbir arama ACTIVE olmuyor.** Dort aramanin dordu
`CONNECTING -> DIALING -> DISCONNECTED` izliyor. iOS kaydinda
`[call] offer received` satiri **hic yok**: soket baglaniyor, sunucu
kuyruktaki `sdp_offer`'i "iletildi" diye logluyor, ama Dart onu islemiyor.
Kopma noktasi artik soketten sonrasi, teklifin islenmesi.

Ikinci olcum: TC@33'te aramanin baslangici ile iOS'un gozlenen uyanisi
arasinda 29 saniye var. Bu sure APNs'in payini ayri gostermiyor; icinde
sunucunun itmeyi gonderme ani da var. Yine de onemli, cunku sunucunun
`sdp_offer` bayatlik filtresi 30 saniye: o esigin otesinde teklif zaten
atiliyor. Arayanin calma suresi 60 saniye (`CallManager.ringTimeout`).

Ucuncu olcum: 11:15:54'te `open connected`, 11:16:31'de uyandirma soketi
dusmus buluyor. Arada kapanis sebebi kaydedilmiyordu; `6111af8` ile
kapanis kodu ve akis hatasi da izleniyor.

### Teshis araci notlari

- `idevicesyslog` ve `flutter logs` bu iOS surumunde bos akiyor. Calisan
  yol: `sudo log collect --device --last 5m` + `log show`.
- `log show --predicate 'process == "Runner"'` yalniz Flutter satirlarini
  getiriyor, native satirlari disarida birakiyor.
- `NSLog("%@", x)` yolu kullanilmaz: dinamik arguman birlesik kayitta OZEL
  sayilip `<private>` ile gizleniyor. Native iz `os_log` ile, alt sistem
  `com.elcim.app` ve `%{public}@` bicimiyle yaziliyor (`ff4e22a`).
  Okumak icin: `log show ... --predicate 'subsystem == "com.elcim.app"'`.
- Swift'te 15 bayttan kisa dizgi literalleri komut akisina gomulur;
  `strings <ikili> | grep '[callkit]'` bu yuzden **0 dondurur ve hicbir sey
  kanitlamaz**.

## Yanlis izler (tekrar kovalamamak icin)

- nginx kaydinda iPhone `/ws`'i her ~30 saniyede yukseltiyor gorunuyordu ve
  soket kirilmasi gibi duruyordu. **Reddedilen** baglantilar da `101`
  logluyor; arka plan izolatinin reddi normal.
- "Acmak icin kaydir" ve reddet dugmesinin olmamasi hata degil: kilitli
  ekranda iOS'un normal gelen arama ekrani boyle.

## Ikinci inceleme (2026-11-04) — bes bulgu, hepsi dogrulandi

Bagimsiz bir inceleme bes kusur daha cikardi; besi de kodda dogrulandi ve
`564a736` ile kapatildi.

1. **Bos native kapatma.** `dismissIncomingCallHint` iOS'ta hicbir sey
   yapmiyordu; gerekcesi "Dart'tan once calan arama yok"du, PushKit bunu
   gecersiz kildi. Arayan kapatinca Dart kendi kapatmasini kosuyor, kanal
   cagrisi bosa dusuyor ve telefon calmaya devam ediyordu — belirti 4.
   Artik `.remoteEnded` ile kapatiliyor.
2. **Dinleyici sirasi.** `EncryptedCallSignaling` alt sokete ilk
   dinleyicinin `onListen`'inde baglaniyor; o dinleyici CallManager ve
   uyandirmanin `initialize()`'i ondan once baslatiliyordu. Sunucu
   baglantida kuyrugu bosaltip Redis'ten sildigi ve yayin akisi gecmis
   tutmadigi icin teklif hicbir yere gitmiyordu. Uyandirma artik
   CallManager abone olduktan sonra basliyor.
3. **Kuyrugun kalici olumu.** `_tail = _tail.then(...)` zincirinde
   firlayan tek bir adim, sonraki butun sinyalleri sessizce atlatiyordu;
   duz sinyalin yetenek sorgusu da try/catch disindaydi. Her adim artik
   hic firlatmiyor ve sinirli sureli. Sira korunuyor: ICE adayi tekliften,
   HANGUP de bitirdigi tekliften once gecmemeli.
4. **Ilk baglantida yenileme yok.** Jeton yenileme duzeltmesi yalniz
   yeniden baglanmayi kapsiyordu; uyandirmanin ilk `connect()`'i geri
   cagri gecmiyor ve yasam dongusu soketi bagli bulunca kendi
   `connect()`'ini atliyordu. Soguk acilis oturumu bu yuzden hic
   yenilenemiyordu.
5. **Bekleyen calmanin sonu yok.** Baglanamayan ya da baglanip teklif
   almayan bir uyandirma, CallKit'i arayan vazgecene kadar calar
   birakiyordu. Artik 30 saniyede "basarisiz" olarak kapaniyor.

Kanitlanamayan: 3. maddenin testi. `CryptoStateDao` kapatildiktan sonra
bile bellek anlik goruntusunden okudugu icin genel arayuzden depo hatasi
uretemedim; duzeltme olmadan da gecen bir test tutulmadi.

## Yapisal oneri (henuz uygulanmadi)

Mevcut tasarim teklifi pushtan **sonra** sunucudan cekiyor. Apple'in
rehberi de boyle oneriyor ("establish a connection to your VoIP server in
parallel"), ama tek kopyali kuyruk + 30 saniyelik bayatlik filtresi bu yolu
kirilgan yapiyor: tek bir soket kazasi teklifi kalici olarak yok ediyor.

Not: ikinci inceleme burada ACK yolunu oneriyor ve gerekcesi guclu —
teklifi push yukune koymak bekleyen kapatma, geri cagri ve dinleyici
sirasi sorunlarini cozmez. ACK tasarimda tekrar inen sifreli teklifin Olm
tarafindan yeniden cozulmeden ayiklanmasi ve bitmis aramanin yeniden
caldirilmamasi da gerekir.

Iki secenek:

1. **Sifreli teklifi VoIP push yukune koymak.** VoIP push yuku 5 KB'a kadar;
   sifreli bir SDP teklifi genelde sigar, ama olculmeli. Boylece arama
   ekraninda arayan adi da ilk saniyeden dogru gorunur. Tekrar oynatmaya
   karsi yuke son kullanma ve nonce konmali.
2. **Kuyruktan silmeyi istemci onayina baglamak.** `deliverReliableMessages`
   yolunda bu zaten var (ACK'e kadar silinmiyor); `sdp_offer` da ayni yola
   tasinabilir.

İkisinden biri yapilmadan, bir soket kazasi yine arama kaybi demek.

## Kaynaklar

- [Responding to VoIP Notifications from PushKit — Apple](https://developer.apple.com/tutorials/data/documentation/pushkit/responding-to-voip-notifications-from-pushkit.md)
- [WebRTC iOS in 2026: Video Calls, CallKit, SFU — Fora Soft](https://www.forasoft.com/blog/article/webrtc-in-ios-145)
- [Flutter VoIP App with CallKit & PushKit — Celloip](https://celloip.com/blog/flutter-voip-callkit-pushkit-guide/)
- [VoIP push notifications — OneSignal](https://documentation.onesignal.com/docs/en/voip-notifications)
- [PushKit with CallKit — CallKit not shown when app is in background or terminated — Apple Developer Forums](https://developer.apple.com/forums/thread/792115)
