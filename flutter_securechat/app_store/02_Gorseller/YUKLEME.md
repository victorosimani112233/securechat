# iPhone görselleri

Her dilde aynı sırayı kullanın. Önce bir dili seçin, aynı boyut klasöründen 01–08 dosyalarını toplu yükleyin. İkinci boyutu Media Manager içindeki ilgili ayrı bölüme ekleyin. İki boyutu tek şeride karıştırmayın. Her boyutta 8 adet dikey, opak RGB PNG var.

| Ekran | Dosya boyutu | İşlem |
|---|---|---|
| iPhone with Dynamic Island · medium | 1206 × 2622 | Ana set. İlk önce bunu yükleyin. |
| iPhone with Dynamic Island · large | 1320 × 2868 | Ek set. App Store Connect’in uygun alanına yükleyin. |
| App Store icon | 1024 × 1024 | ELCIM-1024.png, Runner AppIcon dosyasının birebir kopyası. IPA içinden gelir, ekran görüntüsü alanına eklemeyin. |

1. Sohbet listesi, okunmamışlar ve favoriler
2. Sabitlenmiş mesaj
3. Arama geçmişi ve geri arama
4. Grup anketi
5. Dosya gönderimi
6. Süreli mesaj seçenekleri
7. Grup etkinliği ve katılım
8. Kendime mesaj

**Kaynak** · Açık ve koyu temalı Flutter ekranları uygulamanın kendi bileşenlerinden, iOS hedef ayarı ve tamamen örnek kayıtlarla çizildi. Üst başlık, marka ve sıra göstergesi mağaza tasarımıdır. Gerçek iPhone ekran kaydı veya gerçek kişi verisi kullanılmadı. Arapça örneklerde sağdan sola düzen ve ek test yazı tipleri kullanıldı. Yerel eklentiler testte taklit edildi. Son IPA ile metinler, özellik erişimi ve ikon tutarlılığı kontrol edilmeli.

**Kapsam** · Yalnız iPhone. Son IPA içinde UIDeviceFamily [1] doğrulanmalı. [Apple ölçüleri](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) değişirse gönderim gününde kontrol edin. Bu sürüm iPad hedeflemiyor. App Preview videosu, tanıtım banner’ı ve özel ürün sayfaları ilk listeleme için isteğe bağlıdır. [App Review 2.3.3 ve 2.3.9](https://developer.apple.com/app-store/review/guidelines/) ürünün kullanımını ve hayali hesap verilerini esas alır.

**Yeniden üretim** · Proje kökünde bağımlılıklar ve yerel Flutter test ortamı hazırken önce `flutter test --no-pub test/store_assets/render.dart`, sonra `LANGS=ar flutter test --no-pub test/store_assets/render.dart` çalıştırın. Linux test fontları DejaVu Sans ve Noto Sans Arabic gerekir. Tarihler üretim gününe bağlıdır. Uygulama içinde ekran korumasını kapatmak gerekmez.
