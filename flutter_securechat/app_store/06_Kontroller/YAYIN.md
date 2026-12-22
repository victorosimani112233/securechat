# Son kontrol listesi

## 1 · İncelemeden önce

- [x] Grup üyeliği ve gönderim çakışması MSJ-06 ile diğer dokuz başarısız test yerel koşuda geçti. [Sonuçların kapsamı](PROJE.md) ayrıca kaydedildi.
- [x] Dört dildeki destek ve gizlilik adresleri HTTPS üzerinden 200 döndü.
- [ ] Destek kutusuna erişim, bildirme ve moderasyon süreci denendi. Web gizlilik, koşullar, çocuk güvenliği ve hesap silme metinleri sahip tarafından onaylandı.
- [ ] Hak sahibi, telif yılı, inceleme sorumlusu, Apple sözleşmeleri, satış bölgeleri ve DSA onaylandı. Yaş derecesi ve şifreleme sınıflandırması doğrulandı.
- [ ] [İki özel inceleme hesabı](../03_Inceleme/HESAPLAR.md) oluşturuldu ve girişleri denendi.

## 2 · Mac ve imzalama

1. Mac’te `refactor/dosya-aktarim-kuyrugu` dalının bu değişiklikleri içeren güncel kopyasında **flutter_securechat** dizinine geçin. `ios/Flutter/AppVersion.xcconfig` sürümü 1.0.80, build numarası 90. Yüklemeden önce App Store Connect’te aynı sürüm için son yüklenen numaranın 90’dan küçük olduğunu doğrulayın. 90 kullanılmışsa daha yüksek ve kullanılmamış bir numarayla tekrar derleyin. Önceki bir TestFlight derlemesi bu değişiklikleri içermez.
2. [Apple SDK gereksinimini](https://developer.apple.com/support/upcoming-requirements/) gönderim günü kontrol edin. iOS dağıtım hedefi projede 15.0. Derleme SDK sürümü ayrıca kontrol edilmeli. Ana çalışma alanı `ios/Runner.xcworkspace`.
3. İmzalı profillerde hedefleri doğrulayın. Runner `com.elcim.app`, ShareExtension `com.elcim.app.share`, ScreenBroadcast `com.elcim.app.broadcast`, MessageNotification `com.elcim.app.sounds`. İlk üçünde `group.com.elcim.app.share` grubunu, bildirim uzantısında gereken Keychain grubunu, Runner’da üretim APNs hakkını kontrol edin. İlgisiz App Groups üyeliği eklemeyin.
4. Belgelenmiş üretim girdileri ve Firebase iOS uygulama kimliği ile şu iki komutu sırayla çalıştırın. İkincisi IPA oluşturur ve yüklemez.

```bash
./tool/verify_ios_on_macos.sh
./tool/ios_testflight.sh --no-upload
```

- [ ] Xcode’da RunnerTests geçti. Release arşivi ve dSYM saklandı. `tool/verify_ios_ipa_symbols.sh` geçti. Son IPA’da UIDeviceFamily yalnız 1. Apple büyük ekran uyumluluk modunda da açılış kontrolü yapabilir.
- [ ] Organizer’da Generate Privacy Report alındı. Ek hedefler, bildirim, ekran paylaşımı, App Groups, izin açıklamaları ve gerekli API gerekçeleri doğrulandı. Test günlükleri kapalı. Proje içindeki API anahtarları, sertifikalar ve debug simgeleri herkese açık yere konmadı.
- [ ] Uygun IPA ayrıca yüklenmek istenirse `./tool/ios_testflight.sh --upload-only` seçilen IPA kontrolünden sonra Apple’a gönderir. Parametresiz komut da otomatik yükler. Bu belgeler hiçbir yükleme yapmaz.

## 3 · TestFlight kabul tablosu

| Geçti | Deneme | Başarı ölçütü |
|---|---|---|
| ☐ | Temiz kurulum, güncelleme, ağ yok | Beyaz ekran yok. Güncellemede eski hesap ve mesajlar korunur. |
| ☐ | İzinler ve giriş | Rehber, bildirim ve kamera reddedildiğinde açıklama çıkar. Hesap kurtarma ve sonraki ilk mesaj işler. |
| ☐ | Numara ve rehber | İlk gönderimden önce paylaşım durumu anlaşılır. Kısıtlı kişi izni, ekleme ve silme doğru yansır. |
| ☐ | Mesajlar | Teslim/okundu farklı görünür. Yazıyor ve okundu bildirim üretmez. Başka sohbet ve uygulama rozeti doğru. |
| ☐ | İki iPhone ve Android ile arama | Kilitli, arka planda ve soğuk başlangıçta ilk çağrı ile 5–6 saniye sonraki çağrı çalar. İki yönlü ses ve görüntü, reddetme, hızlı kapatma ve cevapsız kaydı çalışır. |
| ☐ | Ekran paylaşma | Sistem onayıyla başlar. Karşı cihaz örnek görüntüyü görür. Durdurma ve görüşme sonunda aktarım kesilir. |
| ☐ | Grup ve ekler | Anket oyu, geri alma, etkinlik ve sabitleme çalışır. Üyelik testi üçüncü hesapla yapılır. |
| ☐ | Dosya aktarımı | Küçük ve büyük dosya her iki yönde açılır. Bağlantı kesilince tek kopya ile devam eder. Paylaş menüsü çalışır. |
| ☐ | Bildirme ve silme | Kişi engelleme, grup şikâyeti, operatör yanıtı ve silinebilir test hesabında kalıcı silme doğrulanır. |
| ☐ | Diller ve erişilebilirlik | Küçük ve büyük ekran, açık/koyu, dört dil, Arapça yönü, metin büyütme, VoiceOver. Her görseldeki işlevler son IPA’da var. |

## 4 · Gönderim

- [ ] Mevcut uygulama kaydında fiyat, ülkeler, kategori, yaş, haklar ve App Privacy tamam. App Privacy yanıtlarını panelde yayımlayın.
- [ ] Diller, görsel sırası ve URL’ler doğrulandı. İşlenmiş doğru build seçildi. Missing Compliance uyarısı yok. Özel erişim alanları gerçek hesaplarla tamam.
- [ ] Elle yayın seçildi. [Add for Review → Submit for Review](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app/) adımlarının ikisini de tamamlayın. TestFlight Testing durumu mağaza onayı değildir.
- [ ] Onaydan sonra Pending Developer Release durumunda son servis kontrolünü yapıp [elle yayınlayın](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/select-an-app-store-version-release-option/). Gerçek mağaza bağlantısını destek sitesinde güncelleyin. İnceleme erişimini süresi sonunda kapatın.
