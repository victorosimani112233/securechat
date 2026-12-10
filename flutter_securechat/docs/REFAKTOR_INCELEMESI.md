# ELÇİM kod incelemesi ve refaktör kaydı

10 Aralık 2026. Geri dönüş noktası `backup/refaktor-oncesi-2026-12-10` (`f67023c`). Çalışma dalı `refactor/dosya-aktarim-kuyrugu`.

## İncelemenin kapsamı

Başlangıçta Git'te izlenen 2.347 dosyanın envanteri çıkarıldı. Flutter istemcisi, native köprüleri, Rust çekirdeği, iki sunucu kaynak ağacı, kökteki Kotlin/Swift uygulamaları, testler ve derleme araçları ayrı değerlendirildi. Bağımlılık paketleri ve üretilen çeviriler envantere dahil. İşlev uzunluğu ve tekrar taraması uygulamanın kendi kaynaklarına uygulandı.

| Alan | Yapılan inceleme |
|---|---|
| Flutter | Üretilen çeviriler hariç `lib/` altındaki 205 Dart dosyası sözdizimi ağacıyla tarandı. Adlandırılmış 2.869 işlev ve yöntem gövdesi ölçüldü. Sohbet balonu, önizleme ve yedekten dönüş yolları çağıranlarıyla birlikte okundu. |
| Android ve iOS | Flutter'ın kullandığı platform köprüleri, Rust simgelerinin bağlanması ve TestFlight imza testi incelendi. Kökteki native uygulamaların dosyaları da tekrar taramasına dahil edildi. Mevcut eşleme aracı, altı Kotlin modülündeki 271 kaynak için Flutter karşılığını veya kayıtlı geçiş kararını denetledi. [Kaynak eşlemeleri](SOURCE_AUDIT.md) |
| Sunucu | Uygulamanın kullandığı `server_hardened` ağacındaki HTTP ve WebSocket yolları sözleşme tablosuyla karşılaştırıldı. Dosya aktarımının dört yolu tabloya eklendi. Araç artık 47 yolun tamamında koddaki erişim kontrolü ile beyanı eşleştiriyor. [Sunucu sözleşmeleri](SERVER_CONTRACT_AUDIT.md) |

## Yapılan değişiklikler

| Değişiklik | Korunan davranış ve kanıt |
|---|---|
| Aktarım kuyruğunun disk kayıtları ile yüklenmiş dosyanın alıcılara bildirimi ayrıldı. | Eski sürümün bekleyen kaydı yeniden açılıyor. Grup dosyasında anahtarlar iletiliyor, her alıcı ayrı teslim kimliği alıyor ve dosyayı sunucudan silme yetkisi birebir sohbette kalıyor. [Aktarım testleri](../test/blob_attachment_test.dart) |
| Fotoğraf ve video önizlemeleri ortak kare çözücüsüne taşındı. Sohbet balonu aktarım yöneticisini bir kez okuyor. | Önizlemenin boyut sınırı, en-boy oranı, tek görüntülemelik medya ve ekrandan çıkılırken görüntünün serbest bırakılması test edildi. [Video testleri](../test/local_video_thumbnail_test.dart) · [Depolama ekranı testleri](../test/storage_management_screen_test.dart) |
| Şifreli deponun anlık görüntüsü ayrı dosyaya taşındı. Satır artık bir kez çözümlenerek kimliğine göre indeksleniyor. | Eski yedekte metin veya sayısal kimlik iki kez geçiyorsa son kayıt korunuyor. Aynı test refaktör öncesinde ve sonrasında geçti. [Yedekten dönüş testi](../test/backup_restore_persistence_test.dart) |
| iOS bağlayıcısına mevcut `sc_media_record_v1` simgesi eklendi. Denetim aracı `syncCallAudioEngine` çağrısının Swift karşılığını da kontrol ediyor. | Rust ve Dart aynı anahtar, nonce ve veriyle aynı şifreli medya kaydını üretiyor. IPA içindeki simgenin gerçek doğrulaması Mac'teki paket denetiminde yapılır. [Uyumluluk testi](../test/media_vault_test.dart) · [IPA denetimi](../tool/verify_ios_ipa_symbols.sh) |
| Arama ekranındaki adın seçimi rehber servisine, grup aramasının hazırlanması grup yönlendirmesine, medya anahtarının gönderimi arama sinyallemesine taşındı. | Grup dışından biri alıcılar arasındaysa hiçbir zarf gönderilmiyor. Başarısız gönderimde yönlendirme kaydı yazılmıyor. Medya anahtarı tek alıcıya şifreli gidiyor ve mesaj bildirimi üretmiyor. [Grup yönlendirmesi](../test/private_group_call_routes_test.dart) · [Medya anahtarı](../test/encrypted_call_signaling_test.dart) · [Arayan adı](../test/contact_identity_resolver_test.dart) |
| Arama köprüsünün sistem kaydı başarısız olursa açtığı native kanal kapanıyor. Bekleyen iOS uyandırmalarını işleme çağrısı, arama dinleyicisinin ve oturum yenilemenin kuruluşundan sonra doğrudan yapılıyor. | Sistem kaydı hatasında açık kalan kanal testte yeniden üretildi. Tekrar kayıt sırasında gelen cevaplama eylemi doğru aramaya ulaştı. Dart testinde bağlantı kurulduğu anda verilen ilk teklif arayana `RINGING` yanıtı üretti. Aynı testin geçici kopyasında dinleyiciyi uyandırmanın arkasına alınca yanıt gelmedi ve test zaman aşımına uğradı. [Kanal testi](../test/android_call_wake_test.dart) · [Soğuk açılış testi](../test/voip_push_test.dart) |

## Derinlemesine inceleme sırası

| Öncelik | Kodda gözlenen sorumluluklar | Sonraki değişikliğin kabul ölçütü |
|---|---|---|
| 1. Uygulama başlangıcı | Arama hazırlığı ayrılınca `AppContainer.bootstrap` gövdesi 1.000 satırdan 891 satıra indi. Depolama, kimlik, bildirimler ve yaşam döngüsü hâlâ burada kuruluyor. | Sonraki ayrımlarda arama dinleyicisi uyandırmadan önce hazır olmalı. Açılış yarıda kalırsa o ana kadar açılan kaynaklar kapanmalı. [Kurulum](../lib/src/services/app_container.dart) |
| 2. Mesaj alma ve aktarım | `_encrypted` 294 satır, `_receiveChunkSerial` 310 satır. Kalıcı kayıt, makbuz ve dosya tamamlama sıraları kullanıcıya görünen sonucu belirliyor. | Yeniden başlatma veya tekrarlı teslim sonrasında tek kayıt oluşmalı. Başarısız kalıcı yazımda mesaj yeniden işlenebilmeli. [Mesaj alımı](../lib/src/incoming/incoming_message_handler.dart) · [Dosya aktarımı](../lib/src/media/file_transfer_manager.dart) |
| 3. Sohbet ekranı | Ekranın `build` gövdesi 451 satır. Mesaj akışı, arama geçmişi, okundu bildirimi ve girdiler aynı ekranda birleşiyor. | Başka sohbete geçişte okundu olayının hedefi, klavye odağı ve devam eden aktarımın görünümü korunmalı. [Sohbet ekranı](../lib/src/features/chat/chat_screen.dart) |
| 4. Native arama ve sunucu oturumları | iOS `AppDelegate` içinde PushKit, CallKit ve yöntem yönlendirmesi var. Sunucudaki `ConnectionManager` soket sahipliğini, çevrimiçi durumunu ve çevrimdışı teslimi yönetiyor. | Kilitli cihazda ardışık iki arama, iki yönlü ses, soket değişimi ve geciken makbuz birlikte doğrulanmalı. [iOS köprüsü](../ios/Runner/AppDelegate.swift) · [Sunucu oturumları](../server_hardened/signaling-server/src/main/kotlin/com/securechat/signaling/ConnectionManager.kt) |

Native Kotlin'de grup oluşturma ve üye ekleme ekranlarında seçili kişi bileşeni tekrarlanıyor. Kökteki Swift uygulamasında telefon ve OTP doğrulama ekranlarının düğme durumu ve hata sunumu da benzer. Bu bulgular kendi native hedeflerinde değerlendirilmeyi bekliyor. Codemagic dağıtımının çalışma dizini `flutter_securechat`. [Derleme tanımı](../../codemagic.yaml)

## Doğrulama

Aktarım ve depolama turunda tam Flutter paketi iki kez çalıştırıldı. Dosya yükleme ve indirmesini örtüştüren seçenek kapalıyken de açıkken de 1.761 testin tamamı geçti. Rust çekirdeğinde 14, sunucunun APNs/FCM ve dosya deposuna ait dört sınıfında 72, Android uygulamasının JVM paketinde 6 test geçti.

O turda Android ARM64 debug APK derlendi. Android emülatöründe sohbet, tek görüntülemelik mesaj ve Aramalar/Kişiler/Ayarlar sekmeleri sınandı.

Arama başlangıcı refaktöründe dosya yükleme ve indirmesini örtüştüren seçenek açıkken de kapalıyken de 1.766 Flutter testinin tamamı geçti. İlk koşuda rehber önbelleği testi 30 saniyede zaman aşımına uğradı. Rehber testi tek başına ve ardından dört eşzamanlı test dosyasıyla çalıştırılan tam pakette geçti. Flutter statik analizi ve iOS platform kanallarını denetleyen proje aracı da geçti. Android 14 emülatörünün bildirim listesinde ELÇİM arama bildirimi çalarken bir, görüşme sırasında bir, kapatıldıktan sonra sıfır olarak ölçüldü. [Sistem arama bildirimi testi](../integration_test/device_call_notification_lifecycle_test.dart)

Fiziksel iPhone, Xcode arşivi ve iki cihaz arasında gerçek arama bu turda sınanmadı.
