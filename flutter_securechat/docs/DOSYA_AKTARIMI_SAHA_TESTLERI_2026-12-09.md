# ELÇİM dosya aktarımı · 8–9 Aralık 2026

9 Aralık'ta iki Samsung arasında 90 MiB arşiv, gönderenin hücresel verisi üç kez kesildiğinde **7 dk 3,9 sn**, kesintisiz gönderildiğinde **7 dk 33,4 sn** içinde alıcıda açılabilir oldu. Her iki arşiv de tek mesaj olarak geldi ve içinden çıkarılan dosyanın SHA-256 özeti kaynakla eşleşti.

## Canlı ortamda 90 MiB karşılaştırması

İki Samsung SM-S731B'de ELÇİM 1.0.80 (95) ve mevcut birebir sohbet kullanıldı. Her iki cihaz da kendi hücresel bağlantısındaydı. Aynı 94.371.840 baytlık ZIP'e sonuçları sohbette ayırt etmek için iki farklı ad verildi. İki kaynak kopyanın SHA-256 özeti aynıydı.

Kronometre gönderenin **Gönder** düğmesine dokunulduğunda başladı. Alıcının sohbetinde ilgili dosyada **Açmak için dokunun** ilk görüldüğünde durdu. Süre şifrelemeyi, yüklemeyi, mesajın iletimini, indirmeyi ve alıcıda açılabilir hâle gelmesini kapsıyor. Ekran aralıklı kontrol edildiği için bitiş anının hassasiyeti birkaç saniyedir. Arşivi açma ve sonradan yaptığımız özet kontrolü bu süreye dahil edilmedi.

| Deneme | Başlangıç (TSİ) | Alıcıda açılabilir (TSİ) | Uçtan uca | Alıcıda doğrulama |
|---|---|---|---:|---|
| 1 · Gönderenin verisini üç kez kesip açma | 10.37.11 | 10.44.15 | 423,9 sn | Tek balon, SHA-256 eşleşti |
| 2 · Kesintisiz yeniden gönderme | 10.45.02 | 10.52.36 | 453,4 sn | Tek balon, SHA-256 eşleşti |

| Kesinti | Veri kapalı | Veri açıldıktan sonra sunucunun konumu doğrulaması | Korunan şifreli bayt | Aktarımın yüzdesi |
|---|---:|---:|---:|---:|
| 1 | 8,18 sn | 0,80 sn | 14.338.844 | %15,2 |
| 2 | 8,22 sn | 0,72 sn | 39.949.873 | %42,3 |
| 3 | 8,22 sn | 0,92 sn | 66.396.486 | %70,3 |

Üç kesintide de veri geri gelince ilk konum sorgusu HTTP 200 aldı ve gönderim otomatik olarak kayıtlı bayttan sürdü. Yüzdelerin paydası 94.394.904 baytlık şifreli yüklemedir. İki alıcı kopyasından çıkarılan 94.371.710 baytlık dosyanın özeti `a34f0d5724f31566fbf43dc14bd0888f510362082e568d2aa1a0a86d016359b0` idi.

Kesintisiz deneme bu çiftte 29,4 saniye daha uzun sürdü. İki ardışık hücresel ölçümde ağ hızı sabit tutulmadı. Kesintinin etkisini doğrudan gösteren ölçü, veri açıldıktan sonra gözlenen **0,72–0,92 saniyelik toparlanma**. Kesintisiz denemede gönderen yaklaşık 5 dk 31 sn'de “Gönderildi” gördü. Dosyanın alıcıda açılması yaklaşık iki dakika daha sürdü.

## Düzeltilen davranışlar

- **Yüklemeyi sürdürme.** Gönderen şifreli dosyayı ve yeniden deneme kaydını saklar. Aynı hesap ve yükleme anahtarıyla sunucudaki konumu sorgular, dosyayı o bayttan itibaren gönderir. Sunucu dosyayı tamamlamış ve son yanıt kaybolmuşsa aynı ekin kimliğini döndürür. [İstemci HTTP aktarımı](../lib/src/media/attachment_transport.dart) · [Sunucu yükleme uçları](../server_hardened/signaling-server/src/main/kotlin/com/securechat/signaling/AttachmentRoutes.kt)
- **Veri geri gelince 54 saniyelik bekleme.** Önceki sürümde eski istek açık kaldığı sürece konum sorgusu HTTP 409 alıyordu. Telefonda 2, 5, 15 ve 30 saniyelik beklemeler birikiyordu. Artık aynı göndericinin aynı anahtar ve uzunlukla yaptığı sorgu, en az üç saniyedir yeni veri bekleyen eski isteğin okumasını kesebiliyor. Sunucu eski yazıcı kapanınca kaydedilmiş konumu bildiriyor. Yeni yükleme yalnızca o konumdan yazabiliyor. Normal gönderime üç saniyelik süre sınırı uygulanmıyor. [Sunucuda yükleme sahipliği](../server_hardened/signaling-server/src/main/kotlin/com/securechat/signaling/AttachmentStore.kt)
- **Gönderim durumu ve ilerleme.** Sohbet balonu yükleme veya indirme yüzdesini dairesel göstergeyle gösteriyor. Diskte yeniden denenmeyi bekleyen eki olan bir mesaj, 30 saniyeyi geçtiği için “Başarısız” olarak işaretlenmiyor. Geç tamamlanan gönderim de daha önce gelen “Alındı” veya “Okundu” durumunu geri almıyor. [Aktarım yöneticisi](../lib/src/media/file_transfer_manager.dart) · [Durum güncellemeleri](../lib/src/media/media_message_service.dart)
- **Bütünlük ve tekrar teslim.** Alıcı dosyayı doğrulayıp sohbet kaydını kalıcılaştırdıktan sonra bekleyen kaydı temizliyor. Aynı mesaj yeniden işlenirse mevcut kayıt kullanılıyor. Medya kayıtlarının yerel şifreleme ve çözme yolu mevcut SCMEDIA1 biçimini koruyor. [Medya deposu](../lib/src/media/media_vault.dart) · [Dosya aktarımı regresyon testleri](../test/blob_attachment_test.dart)

## Önceki ölçümler ve doğrulama

| Tarih ve ortam | Deneme | Gözlem |
|---|---|---|
| 8 Aralık · İki Samsung | Yaklaşık 8 KiB, 1 MiB ve 16 MiB ZIP | Üç dosya da alıcıda açıldı. Çıkarılan içeriklerin özetleri kaynakla eşleşti. |
| 8 Aralık · Hücresel | Aynı 16 MiB dosya, build 92 ve 93 | Birer ölçümde sırasıyla 62,0 sn ve 56,9 sn. |
| 8 Aralık · Canlı sunucu, build 94 | 70 MiB, üç kesinti | %16,9, %42,0 ve %75,4'ten devam etti. Veri dönüşünden sonraki beklemeler 53,4–53,7 sn, uçtan uca süre 7 dk 46,5 sn. SHA-256 eşleşti. |
| 9 Aralık · Canlı sunucu, düzeltme öncesi | 16 MiB, bir kesinti | Art arda dört HTTP 409 görüldü. İlk başarılı konum sorgusu veri açıldıktan 53,4 sn sonra geldi. |
| 9 Aralık · Yerel Ktor sunucusu, USB üzerinden iki Samsung | 70 MiB, eski HTTP bağlantısı açık | Üç duruşta 12, 32 ve 54 MiB korundu. Bekleyen okuma durdurulduktan sonra konum sorguları 77–88 ms sürdü. Alıcıdaki SHA-256 eşleşti. |

9 Aralık'taki canlı güncellemede önceki sunucu paketi yedeklendi ve özeti doğrulandı. Güncellemeden sonra sağlık uç noktası HTTP 200, kimliksiz yükleme konumu isteği HTTP 401 döndürdü. Cihazlardaki build 95 ile iki 90 MiB testi bu dağıtımdan sonra yapıldı.

Yükleme deposu ve uçtan uca sunucu paketlerinde **91 test**, ilgili Flutter paketlerinde **96 test**, Rust paketinde **14 test** geçti. Android için dağıtılan üç yerel kitaplığın dosya özetleri de doğrulandı. Fiziksel 90 MiB sonuçları iki Android cihaza ve bu hücresel oturumlara aittir. Aynı karşılaştırmanın iOS ölçümü henüz yok. [Önceki cihaz ölçümlerinin ayrıntıları](../qa/gercek_hayat/FIZIKSEL_CIHAZ_2026-12-08.md)
