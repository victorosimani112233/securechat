# Yaş, içerik hakları ve dağıtım

## Yaş anketi

| Alan | Kaynak incelemesine göre yanıt |
|---|---|
| Messaging and Chat | Evet. Kişiler ve gruplar arasında yazı, medya ve görüşme var. |
| User-Generated Content | Evet yönünde değerlendirin. Grup davetleri, grup duyuruları ve toplu paylaşımın geniş dağıtım kapsamına girip girmediğini son build’de doğrulayın. |
| Social Media | Herkese açık içerik akışı veya keşif sistemi bulunmadı. Mevcut özellikler için Hayır önerilir. |
| Unrestricted Web Access | Hayır önerilir. Linklerin nasıl açıldığını doğrulayın. Uygulama içinde serbest tarayıcı varsa güncelleyin. |
| Advertising, Parental Controls, Age Assurance | Kodda reklam, ebeveyn paneli ve doğrulanmış yaş denetimi görülmedi. Sohbet kilidi kullanıcı kontrolündedir. |
| Made for Kids | Seçmeyin. Hizmet şartlarında 13 yaş altı kullanımına izin verilmiyor. |
| Şiddet, cinsellik, kaba dil, korku, madde kullanımı, sağlık, kumar, yarışma, ganimet kutusu | Uygulamanın sağladığı içerikte görülmedi. Frekans alanlarında None, varlık alanlarında No ancak yüklü içerik ve erişilen hizmetler de aynıysa seçin. |

Apple bölgesel dereceleri hesaplar. Kullanım şartlarındaki 13 yaş sınırı daha yüksekse uygun üst yaş derecesini seçin. Sonucu otomatik olarak 13+ varsaymayın. [Apple tanımları](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/) ve [dereceyi belirleme](https://developer.apple.com/help/app-store-connect/manage-app-information/set-an-app-age-rating/).

## Güvenlik ve kullanıcı içerikleri

[App Review 1.2 ve 1.5](https://developer.apple.com/app-store/review/guidelines/) için incelemeye kanıt hazırlayın.

- Kişi bilgisi → Bildir / Engelle, grup bilgisi → Grubu bildir. Bildirim nedeni ve isteğe bağlı açıklama gider. Özel konuşmanın otomatik olarak eklenmediğini kontrol edin.
- Uygunsuz içeriğin yayınlanmasını önleyen gerçek mekanizmayı doğrulayın. Yalnız engelleme ve şikâyet akışı içerik filtresini kanıtlamaz. Uygulamada bulunmayan bir denetimi inceleme notlarında vaat etmeyin.
- Bir test şikâyetinin operatöre ulaştığını, yaptırım sürecini ve uygulamadaki 24 saatlik inceleme ifadesinin karşılanabildiğini kontrol edin. Çocuk güvenliği ve destek iletişimleri çalışmalı.
- [Hesap silme koşulları](https://developer.apple.com/support/offering-account-deletion-in-your-app/) için Ayarlar → Hesabı kalıcı olarak sil → ekrandaki onay sözcüğü akışında sunucu silmesini doğrulayın. Yalnız yerel verileri temizlemeyi ayrı test edin.

## Dağıtım kararları

- **İçerik hakları** • Kullanıcıların paylaştığı metin, ses, görüntü ve dosyaları, yazı tiplerini, simge ve ses lisanslarını, açık kaynak bildirimlerini ve marka yetkisini kontrol edin. Üçüncü taraf içeriği varsa gerekli haklar elde edilmeden hak sahibi beyanını onaylamayın. Görsellerdeki konuşma örnekleri kurgusaldır.
- **DSA** • AB dışında kalsanız dahi statü beyanı gereklidir. Hesap sahibi ticari faaliyet durumunu değerlendirir. AB’de trader dağıtımı için doğrulanmış ve yayımlanacak adres, telefon ve e-posta gerekir. Ücretsiz fiyat ve bireysel hesap tek başına statüyü belirlemez. [Apple'ın DSA adımları](https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/).
- **Bölgeler** • Başlangıç önerisi Türkiye. Diğer ülkeleri ilgili ihracat, yerel lisans, veri ve iletişim yükümlülükleri doğrulanınca açın. Fransa’yı eklemeden önce şifreleme bölümüne bakın. Uygulamanın dört dilde olması ayrı bir karardır.
- **Sözleşmeler** • Business bölümündeki bekleyen sözleşmeler ve yasal kişi bilgileri kontrol edilmeli. Ücret veya uygulama içi satın alma eklenirse ödeme, banka, vergi ve sözleşme işlemlerini ayrıca tamamlayın.
- **Erişilebilirlik** • VoiceOver, büyük metin, renk dışı durum göstergeleri, azaltılmış hareket ve koyu görünümde temel işlevleri deneyin. Doğrulamadığınız özelliği mağazada destekleniyor olarak işaretlemeyin.
