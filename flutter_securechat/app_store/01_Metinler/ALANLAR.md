# App Store Connect · alan eşlemesi

Mevcut TestFlight uygulama kaydını kullanın. Aynı paket kimliği için ikinci kayıt açmayın. İlk dağıtım planı iPhone, Türkçe ana dil, ücretsiz ve elle yayın. Ülkeler ile satış koşulları hak sahibi kararını gerektirir. İngilizce, Almanca ve Arapça hazırlamak bu ülkelerde satışa açmaz.

| Ekran / alan | Değer veya kaynak |
|---|---|
| Apps → ELÇİM → App Information | Mevcut Apple ID, SKU ve Bundle ID kaydını koruyun. İmzalı uygulamanın kimliği `com.elcim.app` olmalı. |
| Name | ELÇİM • Mevcut kayıt başka bir isimle görünüyorsa kullanılabilirliği kontrol edin. |
| Primary Language | Mevcut dili kontrol edin. Türkçe önerilir. |
| Primary Category | Social Networking. İkincil kategori boş bırakılabilir. |
| Subtitle | Her dilde `subtitle.txt` |
| Content Rights | Hizmet kişiler arası içerik taşır. İçerik hakları değerlendirmesi için 04_Uyum/BEYANLAR.md. |
| Age Rating | Anketi doldurun. Kullanım şartlarındaki alt sınır 13. |
| iOS App → Version | Kaynakta 1.0.80. Mevcut mağaza kaydı ve seçilen IPA ile eşleştirin. |
| Promotional Text | `promotional_text.txt` |
| Description | `description.txt` düz metin. Satır sonlarını koruyun. |
| Keywords | `keywords.txt` tek satır. Dosya sonundaki satır sonunu kopyalamayın. |
| Support URL | Her dildeki `support_url.txt` adresi 22 Aralık’ta HTTPS ile kontrol edildi. Dördü de 200 döndü. |
| Marketing URL | İsteğe bağlı. Şimdilik boş. Mevcut site yayından önce “yakında” diyor. Yayın sonrası gerçek mağaza bağlantısıyla güncelleyin. |
| App Privacy → Privacy Policy URL | `privacy_url.txt`. Her dil için o dildeki gizlilik sayfasını kullanın. |
| User Privacy Choices URL | İsteğe bağlı. Ayrı bir tercih yönetim sayfası teyit edilmedi. |
| Copyright | İlk hak edinme yılı, bir boşluk ve gerçek hak sahibinin tam yasal adı. © işaretini Apple ekler. |
| Routing App Coverage File | Navigasyon hizmeti yok. Boş bırakın. |
| What’s New | İlk sürümde gerekmez. `release_notes.txt` yalnız ilgili yenilikler güncelleme olarak çıkıyorsa kullanılmalı. |
| App Review Information | Giriş gerekli. 03_Inceleme içindeki özel erişim kontrolünden sonra doldurun. |
| App Store Version Release | Manually release this version. İnceleme onayından sonra yayın ayrıca başlatılır. |
| Pricing and Availability | Ücretsiz, herkese açık App Store dağıtımı önerisi. Ülkeleri açıkça seçin. Mac ve Vision Pro uyumluluğunu ayrıca inceleyin. |
| License Agreement | Özel bir EULA onaylanmadıysa Apple’ın standart lisansını koruyun. Web sitesindeki koşullar hizmet kullanımına ilişkindir. |
| TestFlight | `beta_description.txt` isteğe bağlı. Ürün açıklamasından ayrıdır. |

## Dil eşlemesi

| App Store Connect | Metin klasörü | Görsel klasörü | Destek sayfası | Gizlilik sayfası |
|---|---|---|---|---|
| Turkish | tr-TR | tr | /support | /privacy |
| English (U.S.) | en-US | en | /en/support | /en/privacy |
| German | de-DE | de | /de/support | /de/privacy |
| Arabic | ar-SA | ar | /ar/support | /ar/privacy |

Klasör adları paket içindir. `metadata.json` toplu okuma ve yerel kontrol içindir. Bu dosya App Store Connect'e tek başına yüklenemez. Uygulama adı ve alt başlık en fazla 30, tanıtım 170, açıklama 4.000 karakter. Anahtar kelimeler en fazla 100 UTF-8 baytı. [Apple alanları](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/) ve [mağaza dilleri](https://developer.apple.com/help/app-store-connect/reference/app-information/app-store-localizations/).
