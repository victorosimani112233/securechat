# Elçim web sitesi

Bu dizin `elcim.com.tr` ve `www.elcim.com.tr` için statik web sayfalarını içerir.
Ana sayfa ve belgeler Türkçe ve İngilizce, destek sayfaları ayrıca Almanca ve
Arapça sunulur. Tüm sayfalar `style.css` kullanır. `help.css` yalnız destek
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
   Destek bağlantıları, HTML ve CSS türleri, güvenlik başlıkları, yönlendirme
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

| Alan | Adres |
|---|---|
| Web sitesi | https://elcim.com.tr/ |
| Destek | https://elcim.com.tr/support |
| İngilizce destek | https://elcim.com.tr/en/support |
| Almanca destek | https://elcim.com.tr/de/support |
| Arapça destek | https://elcim.com.tr/ar/support |
| Gizlilik | https://elcim.com.tr/privacy |
| Hesap silme | https://elcim.com.tr/delete-account |
| Çocuk güvenliği | https://elcim.com.tr/child-safety |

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
