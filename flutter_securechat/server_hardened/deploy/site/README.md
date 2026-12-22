# Elçim web sitesi

Bu dizin `elcim.com.tr` ve `www.elcim.com.tr` için statik web sayfalarını içerir.
Altı sayfanın tamamı Türkçe, İngilizce, Almanca ve Arapça sunulur.
Dil menüsü aynı sayfada kalır. Arapça sayfalar sağdan sola okunur.
Tüm sayfalar `style.css` kullanır. `help.css` yalnız destek
sayfalarının düzenini tamamlar. Harici betik, analiz aracı veya yazı tipi yoktur.

## 1. Kapsam

| Konum | İşlev |
|---|---|
| `/var/www/elcim` | Onaylanmış HTML, CSS ve PNG dosyaları |
| `/etc/nginx/sites-available/elcim-site` | `nginx-site.conf` dosyasının canlı karşılığı |
| `/var/www/certbot` | Yalnız HTTP-01 doğrulaması için ayrılmış kök |
| `/etc/nginx/sites-available/securechat` | Mobil istemcinin ayrı API sanal sunucusu. Site güncellemesinde değiştirmeyin. |

Mobil istemci API sertifikasını anahtar özetiyle denetler. Site sertifikasını API’ye
takmayın. Mevcut Nginx yapılandırmasında `elcim-site` dosyası `http` bağlamına
bir kez dahil edilir. İstek sayacı ve Allow başlığı eşlemesi bu bağlamda tanımlanır.

## 2. Güncelleme ve geri dönüş

1. Canlı dosya listesini ve içerik özetlerini alın. Mevcut siteyi, izinleri ve
   Nginx dosyasını web kökü dışında yalnız yetkili kullanıcıların erişebileceği
   bir dizine yedekleyin. Arşivin açılabildiğini kontrol edin.
2. Mevcut onaylı belgeleri temel alarak ayrı bir dizinde yeni sürümü hazırlayın.
   Yalnız yayınlanacak HTML, CSS ve PNG dosyalarını koyun. Bu README, Nginx
   ayarları, taslaklar, inceleme hesapları ve arşivler kamuya açılmaz.
   Hukuki metinleri yayımlamadan önce veri sorumlusu, iletişim bilgileri,
   süreler ve aktarım dayanaklarını doğrulatın. Mağaza paketindeki politika
   taslakları canlı siteden farklı olabilir.
3. Dizinler `root:root 0755`, dosyalar `root:root 0644` olmalı. Yeni sürümü
   hazırlarken `www-data` kullanıcısına yazma yetkisi vermeyin. Sembolik
   bağlantılar izlenmez. Yayımlanacak yeni bir dosya türü veya adres varsa
   önce Nginx izin listesini ve ilgili testi güncelleyin.
4. Nginx ayarı değiştiyse önce yalıtılmış bir örnekte test edin. Yeni sürüm ve
   ayarlar hazır olduğunda canlı yapılandırmayı `nginx -t` ile denetleyin.
   İçerik dizinini aynı dosya sisteminde atomik olarak değiştirin. Ayarlar
   değiştiğinde `systemctl reload nginx` kullanın. Uygulama servisini yeniden
   başlatmak gerekmez.
5. Flutter proje dizininde `python3 tool/verify_public_site.py` çalıştırın.
   Dil geçişleri, kısa adresler, HTML ve CSS türleri, güvenlik başlıkları, yönlendirme
   ve sertifika doğrulaması geçmelidir. API sağlık kontrolünü de ayrıca yapın.
   Sorun varsa yedekteki site ve yapılandırmayı geri alın, `nginx -t` sonrası
   Nginx ayarlarını yeniden yükleyin.

## 3. Güvenlik ve süreklilik

- Site yalnız GET ve HEAD istekleri alır. CSS ve görseller yereldir. Dil
  bayraklarının CSS içinde gömülü olabilmesi için yalnız resimlerde veri
  adreslerine izin verilir. Kamera, mikrofon, ekran paylaşımı ve konum gibi
  özellikler web belgelerinde kapalıdır. Bu ayar mobil uygulamayı kapsamaz.
- Statik dosya isteklerinde IP başına saniyede ortalama 15 istek ve ani
  yükler için ek 60 istek payı var. Aşımda 429 döner. Ortak mobil ağlarda
  kullanıcılar aynı IP’yi paylaşabilir. Gerçek kullanıcılarda 429 görülürse
  eşiği yeniden değerlendirin. Trafik kaydı kapalıdır.
- HTTPS ana ve www alanlarını kapsar. Mevcut HSTS alt alanlara da uygulanır.
  Yeni alt alanları açmadan önce sertifikalarını hazırlayın. Certbot
  `webroot` yöntemi kullanır. İki alanın
  `/.well-known/acme-challenge/` yolu ayrı kökte kalmalıdır. Yenileme
  zamanlayıcısını, sertifika tarihini ve yenilemenin ardından Nginx
  yapılandırmasını yükleyen kancayı kontrol edin.
- E-posta, SPF, DKIM ve DMARC kayıtları web dağıtımından bağımsızdır.
  Rapor adreslerinin ekip denetiminde olduğunu DNS yöneticisi doğrulamalıdır.
- Başvuru kaynakları [OWASP HTTP Headers](https://cheatsheetseries.owasp.org/cheatsheets/HTTP_Headers_Cheat_Sheet.html),
  [Nginx istek sınırlama](https://nginx.org/en/docs/http/ngx_http_limit_req_module.html)
  ve [tarayıcı izinleri](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Permissions-Policy).

## 4. Mağaza adresleri

| Dil | Ana sayfa | Destek | Gizlilik |
|---|---|---|---|
| Türkçe | https://elcim.com.tr/ | https://elcim.com.tr/support | https://elcim.com.tr/privacy |
| İngilizce | https://elcim.com.tr/en/ | https://elcim.com.tr/en/support | https://elcim.com.tr/en/privacy |
| Almanca | https://elcim.com.tr/de/ | https://elcim.com.tr/de/support | https://elcim.com.tr/de/privacy |
| Arapça | https://elcim.com.tr/ar/ | https://elcim.com.tr/ar/support | https://elcim.com.tr/ar/privacy |

Her dilin kendi dizininde ayrıca `terms`, `delete-account` ve `child-safety` sayfaları vardır.
Bağlantılar hem uzantısız hem de `.html` ile çalışır. Hukuki belgeleri değiştirirken
dört çeviriyi birlikte gözden geçirin. Sistem arama geçmişiyle ilgili güncel
açıklamalar onaylanana kadar gizlilik ve hesap silme sayfalarında canlı metinler korunur.

## 5. Play Data Safety formu — politikayla tutarlı olması gerekenler

Form ile politika çelişirse ret gelir. Koddan doğrulanmış karşılıklar:

| Form sorusu | Cevap | Dayanak |
|---|---|---|
| Veri toplanıyor mu? | Evet | Hesap kimliği, telefon özeti, e-posta dizini, push jetonu |
| Veri şifrelenerek mi iletiliyor? | Evet | TLS + sertifika pinleme |
| Kullanıcı silme talep edebilir mi? | Evet | Uygulama içi + web sayfası |
| Kişiler (Contacts) | Toplanıyor — "App functionality" | Yalnızca geri çevrilemez özet gönderilir |
| Mesajlar | Mağaza beyanı yeni saklama süresine göre gözden geçirilmeli | Teslim onayı bekleyen şifreli zarf en fazla 15 gün RAM’de kalır. |
| Konum | Toplanmıyor | Konum izni yok |
| Üçüncü tarafla paylaşım | Evet | FCM (push jetonu), Brevo (e-posta) |
| Reklam / analitik | Hayır | Uygulamada SDK yok |

Teslim onayı bekleyen şifreli sohbet mesajları Redis belleğinde ilk kabulden itibaren en fazla 15 gün tutulur. Alıcı cihaz onay verdiğinde kopya silinir. Önceki 60 dakikalık süreye göre hazırlanmış mağaza beyanı, yeni süre yayıma girerken yeniden değerlendirilmelidir.
