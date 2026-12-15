# ELÇİM Android saha testi · 15 Aralık 2026

İki Samsung SM-S731B üzerinde Android 16 ve imzalı arm64 sürümü kullanıldı. Ana paket `com.securechat.app` her iki telefonda 1.0.80 (97) → (99) → (100) → (101) → (102) → (103) sırasıyla güncellendi. İmza, ilk yükleme tarihi, Android uygulama kimliği ve ELÇİM profilleri korundu. Ayrı test paketleri değiştirilmedi. Son kurulumun APK özeti iki cihazda da derlenen dosyayla eşleşti.

- Kurulu APK `build/app/outputs/flutter-apk/ELCIM-1.0.80-103-arm64.apk`
- SHA-256 `2b19d2baa7bde6765084a25ef22238db1e3686cfb5eb178e8fe20be5099b7fb2`
- Android sürümü 1.0.80 (103). Projedeki bağımsız iOS sürümü 1.0.80 (89).
- 100 numaralı sürümde 1.800 Flutter testi ve 8 Android JVM testi geçti. Flutter analizinde bulgu yok.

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

## İkinci tur · sohbet kilidi ve katılım

Aynı Samsung'da Kendime mesaj ve iki üyeli test grubu farklı geçici parolalarla kilitlendi. İki önizleme gizlendi. Her sohbet diğerinin parolasını reddetti ve kendisininkiyle açıldı. İki kilit kaldırıldı. Sohbet listesindeki iki önizleme ve kilit anahtarlarının kapalı olduğu doğrulandı.

Üçüncü fiziksel cihaz yoktu. Yerel denemede uygulamanın ürettiği davet adresi QR görseline dönüştürüldü ve ZBar ile görselden tekrar okundu. Çözülen adres ilk adresle birebir eşleşti. İki üyeli grup ve üçüncü katılımcı ayrı yerel veritabanlarında oluşturuldu. Yöneticiye gelen istek yanlış başvuru sahibiyle onaylanamadı. Doğru onaydan önce üçüncü hesapta grup yoktu. Onaydan sonra CREATE denetim iletisi yeni üyenin alıcı koduna verildi. İki veritabanı da üç üyeyi gösterdi. Kalıcı regresyon testi `test/group_management_module_test.dart` içinde davet adresinden sonraki adımları kapsar. Telefon kamerası ve canlı sunucu üzerinden üçüncü cihazın katılımı ölçülmedi.

## Görüntülü arama menüsü · 101

Üstte açılan metin listesi kaldırıldı. Görüntülü görüşmede alttaki yatay üç nokta, görüşmeyi kapatma düğmesinin yerini değiştirmeden simgeli paneli açar. Türkçe, İngilizce, Almanca ve Arapça yerleşimler için otomatik test eklendi. Önizlemeler `CALL_UI_SCREENSHOTS=build/qa flutter test test/call_screen_layout_test.dart` ile yeniden üretilebilir.

## Veri tüketimi

Her ölçümde iki telefon da aynı ayarı kullandı. Android ağ istatistiklerinde ELÇİM uygulama kimliğinin ön ve arka plan toplamları alındı. Etiketli alt sayaçlar çift sayımı önlemek için dışarıda bırakıldı. Bağlantı ve ilk kamera hazırlığı sonrasındaki yaklaşık 30 saniyede alınan ve gönderilen baytlar toplandı. İki telefonun trafiği birbirine eklenmedi. Bu ölçüm, uygulamanın aynı sıradaki diğer ağ işlerini de içerebilir. Sahne ve hücresel hat sabit bir laboratuvar kaynağı değildi.

| 100 numaralı sürüm | 1. telefon (MB) | 2. telefon (MB) |
| --- | ---: | ---: |
| Normal 1 | 4,50 | 4,51 |
| Tasarruf 1 | 3,14 | 3,13 |
| Tasarruf 2 | 5,43 | 5,44 |
| Normal 2 | 3,44 | 3,44 |

100 numaralı sürümde dört aramanın tamamında kamera hedefi ve ölçülen kamera yapılandırması 1280 × 720, 30 kare/saniyeydi. Android flutter_webrtc 1.6.0 eklentisindeki `getConstrainInt` fonksiyonu iç içe verilen `ideal` alanını üst sözlükte arıyor. Bu yüzden ilk ölçümdeki düşüş güvenilir bir ayar etkisi göstermiyor. Android'e doğrudan sayılar gönderildi. iOS kısıtları korundu.

### 101 numaralı sürümde yeniden ölçüm

| Görüntülü arama | 1. telefon, bayt | 2. telefon, bayt | Her iki kamerada ölçülen |
| --- | ---: | ---: | --- |
| Normal | 3.704.944 | 3.700.739 | 1280 × 720, 30 kare/sn |
| Düşük veri | 2.669.494 | 2.660.568 | 352 × 288, 15 kare/sn |

Aynı yöntemde telefon başına yaklaşık %28 daha az trafik ölçüldü. Her ayarda birer ölçüm yapıldığı için bu oran bütün ağ ve sahneler için genellenemez. Android kamera sürücüsü 480 × 270 hedefi için 352 × 288 seçti. İki cihazda da düşük veri modu kapatılarak ilk ayarlarına dönüldü. Kullanıcı bulanıklığın iyi çalıştığını ve seste sorun olmadığını bildirdi.

Görüşme sırasında küçük pencere, bulanıklık ve ekran paylaşımı denendi. Yalnızca test için hazırlanan hareketli renk kartı paylaşıldı. Alıcıdaki video çözücü 1080 × 2340 boyutuna geçti. Gönderenin ekran paylaşımından kameraya dönerken görüntüsü kayboldu. Android eklentisi uygulama öne geldiğinde yalnızca etkin kamera izlerini yeniden başlatıyor.

Bir test cihazında yanlışlıkla açılmış sesli mesaj kaydı fark edildi. Sayaç 6 dakikayı geçmişti. Kayıt iptal edildi ve gönderilmedi. Sonraki arama kontrollerinde eylemden önce uygulama ve düğme etiketleri kontrol edildi.

## 102 numaralı sürümde kameraya dönüş

Android'de paylaşım başlarken video göndericisinin kaynağı ekran izine geçirildi. Yerel kamera önizlemesi ayrıldı. Kamera izinin ön plana dönüldüğünde yeniden başlatılabilmesi için etkinlik bayrağı korundu. Kamera kapatılarak paylaşımdan çıkılıyorsa göndericiye geri bağlanmadan önce kamera izi devre dışı bırakılıyor.

Aynı iki Samsung'da 17.20.03'te alıcının çözücüsü test kartının 1080 × 2340 görüntüsüne, 17.20.14'te kamera görüntüsüne (1280 × 720) geçti. İki kameranın da yeniden etkin olduğu doğrulandı. Görüşme kapatıldıktan sonra aktif kamera ve ekran paylaşımı kalmadı. Geçici test kartı paketinin dosya özeti karşılaştırıldı ve paket kaldırıldı.

102'de 1.812 Flutter testi geçti. Yenilik ekranı iki cihazda da görüldü ve kapatıldı. Sonraki açılışta sohbet ekranına erişildi.

## 103 numaralı sürüm

Yenilik ekranında ELÇİM logosu, sürüm bilgisi ve beş özellik başlığı yer alıyor. İki cihazda da normal açılışta ekran gösterildi. İlk telefonda “Devam et” seçildikten sonra uygulama durdurulup yeniden açıldı. Doğrudan sohbet listesi geldi. İkinci cihazda ekran inceleme için açık bırakıldı. Her iki kameranın da kapalı olduğu doğrulandı.

Son görsel değişiklikten sonra 159 ilgili Flutter testi ve statik analiz geçti. Dört dilde, büyük yazıda, etkin bir çağrı ekranına geçişte ve sistem geri hareketinde yenilik sayfası sınandı. APK imzası ve her iki cihazdaki paketlerin SHA-256 değerleri doğrulandı. Derleyicinin DWARF uyarısı üzerine APK içindeki libapp.so denetlendi. Bu dosyada .debug veya .symtab bölümü bulunmadı.

iOS için yerel statik denetim geçti. Ana uygulama ve iki uzantının sürüm anahtarları aynı yapılandırmayı kullanıyor. iOS ekran paylaşımı mevcut eklentide uygulama içi ReplayKit kaydını kullanıyor. Diğer uygulamaların ekranını göndermek için ayrı bir Broadcast Upload Extension gerekecek. Xcode derlemesi ve iPhone'da görüntü efektleri, küçük pencere, ekran paylaşımı ve kamera dönüşü bu Android testinin kapsamı dışında.
