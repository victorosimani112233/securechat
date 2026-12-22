# Web paketi

**22 Aralık 2026 kontrolü** · Önce site yedeklendi. Dört destek sayfası sitenin ortak tasarımıyla yayımlandı. Türkçe ve İngilizce ana sayfa ve belgelerin menülerine destek bağlantısı eklendi. Web sunucusunun yazma yetkisi kaldırıldı, yalnız statik siteye ait Nginx kuralları güncellendi. Aşağıdaki dört HTTPS adresi 200 döndü ve yanıt gövdeleri bu paketteki dosyalarla eşleşti. Mevcut Türkçe ve İngilizce gizlilik, koşullar, hesap silme ve çocuk güvenliği sayfaları da 200 döndü. Bu dosyaların yeni hukuki taslakları ve arka uç servisleri dağıtıma dahil edilmedi.

| Dil | Hedef bağlantı | Web köküne yerleştirilecek dosya |
|---|---|---|
| TR | https://elcim.com.tr/support | site/support.html |
| EN | https://elcim.com.tr/en/support | site/en/support.html |
| DE | https://elcim.com.tr/de/support | site/de/support.html |
| AR | https://elcim.com.tr/ar/support | site/ar/support.html |

Dört sayfa ortak `site/style.css`, `site/help.css`, `site/logo-32.png` ve `site/logo.png` dosyalarını kullanır. E-posta bağlantısı mevcut politikadaki iletisim@elcim.com.tr adresini kullanıyor. Almanca ve Arapça destekten İngilizce hukuki sayfalara gidilir. Destek kutusunun gerçekten takip edildiğini ve gerekiyorsa adres/telefon gibi zorunlu iletişim alanlarını yayımdan önce doğrulayın.

## Sonraki güncellemelerde

1. `site/index.html` dosyasını tarayıcıda açın. Mevcut canlı sitenin yedeğini alın. Alan adının gerçek web kökünü kontrol edin. API, sertifikalar veya Nginx yapılandırmasını bu paketle değiştirmeyin.
2. Yalnız yardım sayfaları gerekiyorsa tablodaki dört dosyayı, style.css ve help.css dosyalarını aynı dizin yapısında kopyalayın. Site logolarının varlığını kontrol edin. Uzantısız istekler ilgili .html belgesine çözülmeli. Sunucu bu çözümlemeyi yapmıyorsa gerçek çalışan HTTPS adreslerini mağaza alanlarına yazın.
3. Tam site taslağı ayrıca Türkçe ve İngilizce gizlilik, koşullar, hesap silme ve çocuk güvenliği metinlerini içerir. Gizlilik özeti şifreli teslim, numara paylaşımı, bildirimler, yedekler ve ekran yayını için güncellendi. Hesap silme adımları gerçek ekran etiketleriyle eşleştirildi. Yayın tarihini, veri sorumlusunu, irtibatı ve hizmet taahhütlerini doğrulayın. Onaydan sonra sadece incelenmiş dosyaları yayımlayın.
4. Gizli tarayıcı penceresinde dört desteği ve hukuki sayfaları açın. Her birinde HTTP 200, doğru dil, çalışan bağlantılar, geçerli HTTPS ve oturumsuz erişim arayın. Ana sayfadaki “yakında” metnini mağaza bağlantısı kullanılabilir olduğunda güncelleyin.

Paketin tamamını web köküne yüklemeyin. Yalnız `site/` içindeki onaylanmış kamu belgelerini kullanın. İnceleme notları ve iç test raporu kamuya yönelik değildir.

**Aydınlatma kontrolü** · Mevcut sitede yurt dışı aktarımları için genel bir açık rıza ifadesi var. Bu taslak doğrulanmamış bir hukuki dayanak beyan etmiyor. Belgelenmiş işleme şartlarını, aktarım mekanizmasını, alıcı gruplarını ve başvuru yollarını yetkili hukuk sorumlusuyla tamamlayın. [KVKK’nın yurt dışına aktarım rehberi](https://www.kvkk.gov.tr/Icerik/2053/Yurtdisina-Aktarim) üzerinden uygun güvenceleri değerlendirin. Mevcut siteden alınan kişi adı ve koşulların yayımlanacak tüzel veya gerçek kişiyle aynı olduğuna bakın.
