# İnceleme hesabı ve erişim

**Bu adımlar tamamlanmadan İngilizce notu göndermeyin.** Önceki canlı inceleme ayarı 2 Aralık 2026 sonunda sona erdi. Eski erişim yeniden açılmadı. Yeni test hesapları henüz hazır değil. Önce [hesap hazırlık listesini](HESAPLAR.md) tamamlayın. Birincil ve ikincil hesabın adreslerini, test numaralarını ve kodlarını yalnız App Store Connect’in gizli inceleme alanlarına girin. Bu klasöre veya Git’e yazmayın.

1. App Review Information bölümünde **Sign-in required** seçin. İletişim alanlarına ulaşılabilen sorumlunun gerçek adını, soyadını, ülke kodlu telefonunu ve izlenen e-postasını yazın. Bu alanlar kamuya açık destek sayfasından ayrıdır.
2. İki bağımsız, ekip kontrolünde ve kişisel veri içermeyen test hesabını hazırlayın. Yalnızca ekibe tahsisli telefon numaralarını kullanın. Her iki hesaba da birer kurtarma adresi bağlanmış olmalı. İnceleme için kayıt kilidi PIN’i gerektirmeyen özel hesaplar seçin. Yeni giriş önceki oturumu iptal eder. Aynı hesabı iki telefonda kullanmayın.
3. Sunucudaki `ReviewDemo.kt` ve `RecoveryAuthService.kt` sınırlı test erişimini destekler. `REVIEW_DEMO_EMAILS` en çok iki adres, `REVIEW_DEMO_OTP` altı hane, `REVIEW_DEMO_UNTIL` UTC bitiş günü. Üretimde en çok 30 gün ve sunucu süreci başına iki adresin toplamında 30 kod üretimi sınırı var. Süre veya kota dolduğunda normal e-posta akışına dönebilir. Yetkili bir operatör bu hesapları inceleme boyunca izlemeli, gerekiyorsa güvenli kanaldan yenilemeli ve inceleme bitince erişimi kapatmalı. Gerçek kullanıcılar için doğrulamayı değiştirmeyin.
4. Yeni bir iPhone oturumunda iki hesabı ayrı ayrı deneyin. E-posta kutusuna erişmeden her iki giriş tamamlanmalı. İlk kurulum, dil, izin reddi, profil tamamlama ve kimlik onayı ekranlarını kontrol edin. Kişileri elle ekleyin, karşılıklı mesaj ve arama yapın. Giriş akışı değiştiyse İngilizce notu düzeltin. Giriş gereksinimini yalnız yeni kayıt talimatıyla geçiştirmeyin.
5. Username alanına A’nın kurtarma e-postası, Password alanına geçerli inceleme kodu gelir. Notes alanına `App_Review_Notes_EN.txt` metnini ekleyin. **Metnin altına** aşağıdaki satırların tamamını gerçek test değerleriyle yalnız panelde ekleyin. 4.000 karakter sınırını kontrol edin.

```text
Device A test contact number (international format) = …
Device B recovery email = …
Device B review code = …
Device B test contact number (international format) = …
Access valid through (UTC) = …
```

6. İnceleyicinin ana işlevler için QR koduna ihtiyacı yok. Belirli bir davet testi istenirse yalnız o amaç için izole gruptan yeni bir davet üretin. Herkese açık paket veya mağaza görsellerine erişim sağlayan QR koymayın.
7. Hesap silme testi üçüncü bir silinebilir test hesabında ekipçe ayrıca yapılmalı. İnceleme hesabı silinirse inceleyicinin yeniden erişebilmesi için yenisini sağlayın. Giriş kodlarıyla ilgili bir hata olursa yeni erişimi App Store Connect içinden iletin.

[Apple inceleme hazırlığı ve 2.1](https://developer.apple.com/app-store/review/guidelines/) tam erişim ister. Hesap verilemeyen özel durumlarda yerleşik demo modu için önceden onay alınması gerekir.
