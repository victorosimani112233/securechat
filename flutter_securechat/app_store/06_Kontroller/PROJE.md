# Yayın incelemesi · 22 Aralık 2026

**Karar** · Son kaynakla imzalı bir iPhone denemesi hazırlayın. İnceleme hesapları ve cihaz testi beklediği için mağaza gönderimi henüz hazır değil. Bu değerlendirme App Store Connect başvurusu oluşturmaz.

İncelenen temel `76f9460` ve çalışma kopyasındaki değişiklikler. Depodaki 2.393 takipli dosya yolunun envanteri tarandı. Bunların 1.106’sı etkin Flutter projesinde. İnceleme App Store’a giden ürün, veri akışları, mağazada anlatılan işlevler ve dağıtım yoluna odaklandı. Kök dizindeki eski `ios/SecureChatApp.xcodeproj` ile `flutter_securechat/ios/Runner.xcworkspace` ayrı projeler. Yayın için ikincisi kullanılmalı. Eski Android modülleri, yerel bağımlılık deposu ve eski sunucu projesi güncel iOS hedefi sayılmadı. Envanter taraması bütün satırların bağımsız güvenlik denetimi anlamına gelmez.

| İncelenen bölüm | Mağaza için sonucu |
|---|---|
| Flutter, 224 takipli lib dosyası | Birebir ve grup sohbeti, kişisel notlar, arama geçmişi, dosyalar, sabitleme, etkinlik ve anketler görsel örneklere alındı. |
| iOS, 90 takipli dosya | Ana uygulama ve üç uzantı. Runner, ShareExtension ve ScreenBroadcast aynı paylaşım grubuna ihtiyaç duyuyor. MessageNotification anahtarlık paylaşımı kullanıyor. |
| Android, 88 takipli dosya | Çapraz platform görüşmelerine ve paylaşım uyumuna referans. Android’e özgü denetimler iPhone özelliği olarak pazarlanmadı. |
| server_hardened, 247 takipli dosya | Teslim saklama süreleri, dosya eki, bildirim, demo girişi, kullanıcı raporu ve web belgeleri incelendi. Canlı destek adresleri ve eski inceleme ayarının geçerlilik süresi kontrol edildi. |
| Yerel bağımlılıklar ve varlıklar | Rust, SQLCipher, WebRTC, Firebase Messaging, yerelleştirmeler, uygulama simgesi, yazı tipleri ve assets/licenses bildirimleri. Son ikili dosyanın bileşen raporu Mac’te alınmalı. |
| Testler, kalite ve belgeler | Standart testler, saha senaryoları ve yayın araçları ayrı değerlendirildi. Eski raporun sonuçları bugünkü sonuçlara eklenmedi. |

## Çalıştırılan kontroller

| Kontrol | Sonuç |
|---|---|
| flutter analyze --no-pub | Sorun bulunmadı |
| flutter test --no-pub --concurrency=4 | 1.829 geçti, 0 kaldı |
| Mağaza görselleri için ayrı Flutter koşusu | 48 Latin yazısı + 16 Arapça = 64 geçti |
| audit_ios_readiness, audit_codemagic_privacy, audit_server_deployment_privacy | Üçü de geçti |
| flutter test --no-pub qa/gercek_hayat | 37 Dart dosyası, 46 test. İlk koşuda 36 geçti, düzeltmelerden sonra 46 geçti. |
| MSJ-06 bağımsız tekrar | 1 geçti. Orijinal test değişmedi. |
| Proje dosyası ve örnek IPA | Xcode proje yapısı ayrıştırıldı. Ana uygulama ve ekran yayını için ayrı gizlilik kaynakları bulundu. Örnek IPA'da simgeler, sürümler, uzantılar, aile ve gizlilik dosyaları sınandı. |
| Web | Site yedeği doğrulandı. Dört destek URL’si 200 döndü. Sayfalar dosyalarla eşleşti. |
| macOS ve cihaz | Swift RunnerTests, imzalı arşiv, Apple işleme ve fiziksel iPhone kabul testi bekliyor. |

## İlk koşuda başarısız olan 10 test

| Kod | Adet | Düzeltme ve kapsam |
|---|---:|---|
| MSJ-06 | 1 | Üye çıkarma ve gönderim çakıştığında eski üye sonraki içeriği ayrıca elde etseydi onu okuyabiliyordu. Üyelik daralınca eski gönderim oturumu ve bekleyen anahtar yenilemesi aynı yazımda iptal ediliyor. Gönderim sırasında da güncel alıcılar kontrol ediliyor. Bu bir yerel test bulgusuydu. Canlı veri sızıntısı doğrulanmadı. |
| REH-12 | 1 | Kurtarma sonrasında bağlantı geri geldiğinde ön plandaki uygulama eksik anahtar yayınını tekrar dener. Aynı oturumda eşzamanlı denemeler birleştirilir. |
| ARA-10 | 2 | Doğrulanan bağlantının HTTP Date değeriyle, cihaz 90 saniye öndeyken güncel iki teklif biçimi kabul edildi. |
| MSJ-03 | 3 | Mesaj sırası, süreli mesaj ve planlı gönderim için cihaz saatinin ileri ve geri alınması sınandı. |
| ARA-03 | 1 | Geçerli referanslı 61 saniyelik teklif çalmadan cevapsız kaydı oluşturdu. Aynı kayıt tekrar eklenmiyor. |
| SUR-05 | 1 | Tanınan eski biçimler için uygun göndericiden oturum yenilemesi isteniyor. Bu işlem eski paketin içeriğini kurtarmayı garanti etmez. |
| SUR-02 | 1 | Yanıt gelmeyen şifreli teklif 45 saniyede sonlandırılıyor. Açık teklife dönüş yok. Çaldığı doğrulanan aramanın 60 saniye penceresi ayrı testte korundu. |

### Test koşullarında neler değişti?

- ARA-10 ve MSJ-03 testleri, cihazın saatinden bağımsız bir sunucu saati kullanıyor. Gerçek bağlantının tarih başlığı ayrı bir yerel WSS testiyle sınandı. Geçerli sunucu zamanı gelene kadar süre hesabı cihaz saatinden başlar. İlk bağlantıdan önce yanlış ayarlanmış cihaz saati için kesin düzeltme yoktur.
- SUR-02 testinde 59. saniyede başarısızlık durumunu gözlemlemek için sonuç ekranının test süresi uzatıldı. Test ayrıca düz metin teklifini reddediyor. Üründe sonuç ekranının süresi değişmedi.
- İlk tam tekrarda altı sesli mesaj testi, gönderen tarafın grup kaydı eksik olduğu için durdu. Grup her iki test veritabanına kaydedildi. Eski alıcı listesiyle anahtar ve sesli mesaj çıkmaması ile yeniden başlatma sonrası iptal için ayrıca iki test eklendi.

Kaynak rapor `qa/gercek_hayat/RAPOR.md` daha eski bir koşuya aittir. Bu çalışmada sekiz Kotlin saha dosyası ve canlı iki telefon senaryosu yeniden çalıştırılmadı. Ham kayıt ve erişim değeri bu pakete eklenmedi.

## Sürüm ve dağıtım

- İngilizce ve Almanca tekil, Arapça sayı kuralları düzeltildi. TR, EN, DE, AR süreleri için ayrı test eklendi.
- Dört dilde görsel setler örnek veriler ve gerçek Flutter bileşenleriyle üretildi. İmzalı uygulamanın görünümüyle son karşılaştırma yapılmalı.
- iOS hedefi iPhone olarak ayarlandı, 1.0.80 için 90 numarası seçildi. Son yüklenen build numarası App Store Connect’te doğrulanmalı. Android sürüm numarası değişmedi.
- Destek sayfaları, ortak gezinme ve web sitesine özel Nginx güvenlik ayarları canlıya alındı. Yeni politika metinleri onay bekliyor. İnceleme girişi açılmadı, Apple’a yükleme yapılmadı.
