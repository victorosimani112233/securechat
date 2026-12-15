# ELÇİM Android saha testi · 15 Aralık 2026

İki Samsung SM-S731B üzerinde Android 16 ve imzalı arm64 sürümü kullanıldı. Ana paket `com.securechat.app` her iki telefonda 1.0.80 (97) → (99) → (100) sırasıyla güncellendi. İmza, ilk yükleme tarihi, Android uygulama kimliği ve ELÇİM profilleri korundu. Ayrı test paketleri değiştirilmedi. Son kurulumun APK özeti iki cihazda da derlenen dosyayla eşleşti.

- Kurulu APK `build/app/outputs/flutter-apk/ELCIM-1.0.80-100-arm64.apk`
- SHA-256 `afab0525bc95939aa6c89b79a3ccec6e2d5a6c04f84385a575cde1f21ff7e212`
- Build numarası Android derlemesinde verildi. Proje ve iOS sürümü değiştirilmedi.
- 1.800 Flutter testi ve 8 Android JVM testi geçti. Flutter analizinde bulgu yok.

## İki telefonla doğrulananlar

| Alan | Gözlem |
| --- | --- |
| Simge kısayolları | 99'da iki başlatıcıda da uzun basma menüsü görüldü. 100'de Yeni Sohbet, Kendime mesaj ve arama geçmişi eylemleri iki telefonda da doğru ekranı açtı. Her hesap kendi 99 sürümündeki notunu gösterdi. |
| Mesajlaşma | Kilitli alıcıda sistem bildirimi ve gönderende Alındı görüldü. Sohbet açılınca bildirim temizlendi ve Okundu göründü. Ters yönde de yanıt ve Okundu doğrulandı. |
| Arama ve tarihe atlama | Birebir filtresi grup eşleşmesini kaldırdı. Tarihe git 9 Aralık'taki iletilere döndü. |
| Hatırlatıcı | 16.32 için kuruldu. Android bildirimi 16.32.43,839'da oluşturdu. İçerik yerine “Kaydettiğin mesajı kontrol et” göründü. Android zamanlaması yaklaşık. |
| Kilit | Kısa parola reddedildi. Gerçek hesaba parola konmadı. |
| Tek gösterimlik video | Dört saniyelik deneme videosu korumalı oynatıcıda açıldı. Kapanınca ikinci dokunuşla tekrar açılmadı. |
| Fotoğraf ve albüm | İki test resmi seçildi. İlkine kırpma, çizgi ve metin uygulandı. HD seçilip gönderildi. Alıcıda tek albüm ve ayrı ayrı açılabilen iki resim görüldü. Görsel doğruluk elle değerlendirilmedi. |
| Süreli anket | Bitiş tarihi iki ekranda aynıydı. Oy sayısı iki tarafta 0 → 1 → 0 oldu. Sonlandırma yalnız oluşturanda göründü. Manuel sonlandırma iki cihaza yansıdı. |
| Grup etkinliği | İki üyeli test grubunda Katılıyorum → Belki → yanıtı geri çek adımları karşıda görüldü. Etkinlik kapatıldı. |
| Duyuru modu | Üyenin yazma ve ek gönderme alanı kapandı. Yöneticinin mesajı ulaştı. Eski ayar geri getirildi ve üyenin alanları yeniden açıldı. |
| Grup daveti | Yönetici bağlantı ve QR ekranını açtı. Davet dışarı gönderilmedi. |
| Aramalar | Kilitli telefona çağrı, cevaplama, reddetme, cevapsız sesli arama bildirimi ve Geri ara çalıştı. 99'da görüntülüye geçiş reddedilip tekrar kabul edildi. 100'de geçiş ve ters yönde doğrudan görüntülü çağrı denendi. |
| Bulanıklık ve küçük pencere | 100'de iki tarafta bulanıklık açıkken kamera değiştirildi. Diğer telefon küçük pencereye geçti. Görüşme 74 saniye sürdü. Kapanışta kamera istemcileri ve küçük pencere temizlendi. |
| Ekran paylaşımı | Android izin penceresi iptal edildi. Aktif ekran yakalama oluşmadı. İki kamera çalışmayı sürdürdü. |
| Arama tercihleri | Düşük veri ve gürültü engelleme değiştirildi ve eski değerleri doğrulandı. |

## Bulgular ve sınırlar

99'da arka plan bulanıklığı açılınca görüntü işleyici boş kare nedeniyle uygulamayı sonlandırdı. 100'de sabit boyutlu bağımsız kare kullanıldı ve işlem süresince kaynakların erken bırakılması önlendi. Kamera geçişi ve sonraki aramalarda çökme tekrarlanmadı. Görüşme araçları geri düğmesinden ayrıldı.

16.19.22 ve 16.35.04'te iki görüntülü arama 0 saniye kaydedildi. Menü koordinatına yapılan test dokunuşunu Samsung'un üst bildirimi aldı. Her iki olayda Android, ELÇİM'in HANGUP_CALL_SERVICE eylemini başlattı. Bildirim çekildikten sonra menü açılabildi. Üst bildirim ilk saniyelerde menüyü örtebiliyor.

GPS etiketinin temizliği ve farklı kalite seçenekleri otomatik testte kontrol edildi. İki farklı sohbet parolasının fiziksel karşılaştırması, anketin zamanında kendiliğinden kapanması, üçüncü hesapla QR üzerinden katılım ve onay, izin verilmiş ekran paylaşımı, ses ve görüntü kalitesi, bulanıklığın karşıdaki görünümü ve veri tüketimi ölçümü bekliyor. Bu turda iOS cihazı bağlı değildi.

Testten sonra iki cihaz da sohbet listesine döndü. Kamera ve ekran yakalama kapalı, Android ses modu normal. Deneme için telefona kopyalanan dört geçici kaynak dosya, özetleri karşılaştırılarak kaldırıldı. Sohbetteki deneme kayıtları korundu.
