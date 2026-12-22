# Web paketi

**22 Aralık 2026 kontrolü** · Canlı site yedeklendi. Ana sayfa, destek, gizlilik, kullanım şartları, hesap silme ve çocuk güvenliği artık dört dilde yayında. 24 sayfa 12 ekran genişliğinde kontrol edildi. Dil değiştirildiğinde aynı sayfa açılır. Arapça sayfalar sağdan sola okunur.

| Dil | Ana sayfa | Destek | Gizlilik |
|---|---|---|---|
| TR | https://elcim.com.tr/ | https://elcim.com.tr/support | https://elcim.com.tr/privacy |
| EN | https://elcim.com.tr/en/ | https://elcim.com.tr/en/support | https://elcim.com.tr/en/privacy |
| DE | https://elcim.com.tr/de/ | https://elcim.com.tr/de/support | https://elcim.com.tr/de/privacy |
| AR | https://elcim.com.tr/ar/ | https://elcim.com.tr/ar/support | https://elcim.com.tr/ar/privacy |

**Canlı metinler ve taslaklar** · Almanca ve Arapça hukuki sayfaların canlı sürümü, yayımdaki İngilizce metinlerden çevrildi. Bu paketteki politika taslakları ayrı tutuldu. Özellikle sistem arama geçmişi, saklama süreleri ve yurt dışına aktarım açıklamalarını dört dilde birlikte kontrol edin. E-posta bağlantısı iletisim@elcim.com.tr adresini kullanıyor. Bu kutunun takip edildiğini ve gerekli iletişim bilgilerinin eksiksiz olduğunu doğrulayın.

## Sonraki güncellemelerde

1. `site/index.html` dosyasını tarayıcıda açın. Mevcut canlı sitenin yedeğini alın. Alan adının gerçek web kökünü kontrol edin. API, sertifikalar veya Nginx yapılandırmasını bu paketle değiştirmeyin.
2. Yalnız yardım sayfaları gerekiyorsa Türkçe kökte ve en, de, ar klasörlerindeki support.html dosyalarıyla ortak style.css ve help.css dosyalarını aynı dizin yapısında kopyalayın. Site logolarının varlığını kontrol edin. Uzantısız istekler ilgili .html belgesine çözülmeli. Sunucu bu çözümlemeyi yapmıyorsa gerçek çalışan HTTPS adreslerini mağaza alanlarına yazın.
3. Tam site taslağı ayrıca dört dilde gizlilik, koşullar, hesap silme ve çocuk güvenliği metinlerini içerir. Gizlilik özeti şifreli teslim, numara paylaşımı, bildirimler, yedekler ve ekran yayını için güncellendi. Hesap silme adımları gerçek ekran etiketleriyle eşleştirildi. Yayın tarihini, veri sorumlusunu, irtibatı ve hizmet taahhütlerini doğrulayın. Onaydan sonra sadece incelenmiş dosyaları yayımlayın.
4. Gizli tarayıcı penceresinde dört desteği ve hukuki sayfaları açın. Her birinde HTTP 200, doğru dil, çalışan bağlantılar, geçerli HTTPS ve oturumsuz erişim arayın. Ana sayfadaki “yakında” metnini mağaza bağlantısı kullanılabilir olduğunda güncelleyin.

Paketin tamamını web köküne yüklemeyin. Yalnız `site/` içindeki onaylanmış kamu belgelerini kullanın. İnceleme notları ve iç test raporu kamuya yönelik değildir.

**Aydınlatma kontrolü** · Mevcut sitede yurt dışı aktarımları için genel bir açık rıza ifadesi var. Bu taslak doğrulanmamış bir hukuki dayanak beyan etmiyor. Belgelenmiş işleme şartlarını, aktarım mekanizmasını, alıcı gruplarını ve başvuru yollarını yetkili hukuk sorumlusuyla tamamlayın. [KVKK’nın yurt dışına aktarım rehberi](https://www.kvkk.gov.tr/Icerik/2053/Yurtdisina-Aktarim) üzerinden uygun güvenceleri değerlendirin. Mevcut siteden alınan kişi adı ve koşulların yayımlanacak tüzel veya gerçek kişiyle aynı olduğuna bakın.
