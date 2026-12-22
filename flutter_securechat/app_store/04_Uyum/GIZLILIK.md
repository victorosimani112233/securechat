# App Privacy · ELÇİM

App Store Connect → Apps → ELÇİM → App Privacy. Aşağıdaki tablo yayımlanacak sürüm için çalışma formudur. Hesap sahibi, son IPA’nın Xcode Privacy Report çıktısını, sunucu ayarlarını ve üçüncü tarafların uygulamalarını bu tabloyla eşleştirdikten sonra yanıtları yayımlamalı.

**Başlangıç yanıtı** · Veri toplanıyor. Projede reklam veya uygulamalar arası izleme amacı görülmedi. İncelenen SDK’lar ve servisler bu amaçla kullanılmıyorsa Tracking için No seçin. Uygulama işlevi için gerekli kimlik, iletişim ve güvenlik verilerinde App Functionality seçeneği uygun. İsim yerine rastgele hesap kimliği kullanılması veriyi kendiliğinden anonim yapmaz.

| Apple alanı | Önerilen seçim | Dayanak ve son kontrol |
|---|---|---|
| Contact Info → Email Address | Evet • bağlı | Hesap açma, kod, kurtarma ve posta iletimi. |
| Contact Info → Phone Number | Evet • bağlı | Kayıt ve eşleştirmede numaradan türetilen değer. Birebir paylaşıma da bakın. |
| Contacts | Evet • bağlı, manifestte var | Kişi bulma akışı. Rehber izni yerel erişim sağlar. Canlı eşleştirmeden sunucuda hangi tanımlayıcıların kaldığını kontrol edin. |
| Identifiers → User ID | Evet • bağlı | Hesap ve yönlendirme tanımlayıcısı. |
| Identifiers → Device ID | Evet • bağlı | FCM kurulum, APNs ve PushKit iletim kayıtları. |
| User Content → Emails or Text Messages | Evet • bağlı olarak değerlendirin | Apple özel mesajlaşma örneğinde bu alanı belirtir. Yönlendirme için hesap tanımlayıcıları kullanılıyor. Bekleyen mesaj gövdesi şifreli. Runner manifestindeki ilk beş alanla arasındaki farkı çözün. |
| User Content → Other User Content | Bildirim sebebi ve isteğe bağlı not için değerlendirin | Kötüye kullanım raporu hedef hesap, neden ve 500 karaktere kadar not içerebilir. Bağlantı durumunu rapor veritabanı, kimlik doğrulama ve loglarla doğrulayın. İsteğe bağlı olması tek başına istisna sağlamaz. |
| User Content → Customer Support | Uygulama içinden destek bilgisi tutuluyorsa ekleyin | Destek e-postası ve rapor akışını ayrı değerlendirin. Saklama ve hesapla ilişkiyi kontrol edin. |
| Photos or Videos, Audio Data, Other User Content | Son teslim ve saklama akışına göre karar | Fotoğraf, profil, sesli not, dosya, yedek, canlı medya ve ekran paylaşımını ayrı kontrol edin. Sunucudaki şifreli dosya ile operatör veya üçüncü tarafın okuyabildiği veri farklı kapsamlardır. Önizleme, açık dosya adı veya içerik erişimi varsa ilgili alanları ekleyin. |
| Name | Kontrol | Görünen ad yerel ya da şifreli paylaşılabilir. Sunucu veya destek sağlayıcısı hesaba bağlı okunabilir isim tutuyorsa ekleyin. |
| Diagnostics, Usage Data, Other Data | Canlı ayar doğrulaması | Proxy erişim kayıtları, hata raporları, TURN, FCM teslim ölçümleri, IP ve geçici tanı kayıtları. Saklanan ayrıntı, amaç ve hesabı belirleyebilme durumuna göre sınıflandırın. |
| Location, Health, Purchases, Advertising Data | Mevcut özelliklere göre işaretlenmesi beklenmiyor | Konum amacı beyanı plist içinde var. Cihazda konum istemi açılmadığını ve IP’den konum türetilmediğini doğrulayın. Face ID kimlik doğrulamasında uygulamanın aldığı sonucu kontrol edin. |

[Apple veri tanımları ve özel mesaj örneği](https://developer.apple.com/app-store/app-privacy-details/) gerçek zamanlı isteği yerine getirmeyi aşan saklamayı ve tarafların erişimini esas alır. Uygulama içindeki tüm üçüncü tarafları kapsar. Kullanıcıdan istek üzerine alınan veri için istisna ancak Apple’ın bütün koşulları sağlanıyorsa uygulanır. [Firebase'in iOS veri açıklamaları](https://firebase.google.com/docs/ios/app-store-data-collection) üzerinden son sürümde bağlı modülleri denetleyin.

## Saklama ve paylaşım sınırları

| Veri | Belgede kullanılan süre / davranış |
|---|---|
| Şifreli teslim kuyruğu | Alıcının teslim onayına kadar, en fazla 15 gün. Teslim, okundu anlamına gelmez. |
| Tamamlanmış şifreli ek | Varsayılan 360 saat. Yetkili silme işlemi süreyi kısaltabilir. |
| Eski parça yolu, bildirim penceresi | Yeni kayıtlar için 15 güne kadar. Önceki sürümden gelen kayıtların geçiş eşiklerini kontrol edin. |
| Bildirim jetonu, doğrulama kodu | Kamu politikasında en çok 30 gün ve 10 dakika. Canlı ayarları doğrulayın. |
| Şikâyet | Kamu politikasında kapatıldıktan sonra 30 gün, her durumda en geç 180 gün. |
| Yerel geçmiş ve dışa aktarma | Telefonun Son Aramalar kayıtları, alıcıların kopyaları ve kullanıcı tarafından saklanan yedekler ayrı yönetilir. |

**Özel kontrol** · `SessionStore.defaultSharePhoneNumber = true`. Telefon numarasının birebir alıcıyla paylaşılabileceğini kayıt sırasında veya ilk mesajdan önce açıkça gösterin. Kapatma ve daha önce paylaşılan kopyaların kapsamını test edin. Ham rehber yükleniyormuş izlenimi vermeyin.

## Arşiv ve kod

- `ios/Runner/PrivacyInfo.xcprivacy` ilk beş veri türünü bağlı, App Functionality ve izleme kapalı olarak tanımlıyor. Birleştirilmiş Xcode raporu ve App Store Connect yanıtları ayrı ayrı kontrol edilmeli.
- Runner ve ScreenBroadcast için ayrı gizlilik dosyaları var. `SampleHandler.swift` içindeki `systemUptime` ile geçen süreyi ölçme 35F9.1, `BroadcastSession.swift` içindeki ortak alana ait `contentModificationDateKey` kontrolü C617.1 gerekçesiyle tanımlandı. IPA denetimi iki pakette de bu alanları kontrol eder. Son arşivi [Apple’ın gerekçe listesi](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api) ve [manifest kılavuzu](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files) ile karşılaştırın.
- `ios/Runner/Info.plist` kamera, mikrofon, fotoğraf, rehber, Face ID ve konum açıklamaları içeriyor. Dil ve izin reddi davranışını iPhone’da doğrulayın. `UIBackgroundModes` içinde audio, voip, fetch ve remote-notification yer alıyor.
- Diğer kaynaklar • `lib/src/contacts/private_contact_discovery.dart`, `lib/src/safety/abuse_report.dart`, `lib/src/services/session_store.dart`, `ServerPrivacy.kt`, `AttachmentStore.kt`, `FcmPushSender.kt`, `ApnsVoipPushSender.kt`.

Yayımdan önce politikadaki veri sorumlusu unvanını, şirket/kişisel iletişim kanallarını, yurt dışı aktarımları ve saklama sürelerini yetkili kişiyle doğrulayın. Bu tablo hukuk görüşü veya imzalanmış beyan değildir.
