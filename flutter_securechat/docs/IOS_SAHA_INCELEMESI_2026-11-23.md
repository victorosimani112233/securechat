# iOS bildirim, çevrimiçi durum ve arama incelemesi

23 Kasım 2026. Kullanıcı son okundu ve çevrimiçi görünme denemesinde iki iPhone’da da TestFlight build 82 kullandığını bildirdi. Yerel inceleme build 85 kaynak kodunda (`7e65e37`) yapıldı. Canlı sunucu 23 Kasım’da `c96b255` ve V35 çalıştırıyordu. Aşağıdaki olay saatleri 21 Kasım Cumartesi, Türkiye saatidir.

**İnceleme sonrası düzeltme.** Tüm saha bulguları çalışma kopyasında düzeltildi:
- **Rehber ve 429:** Adsız kayıt geçerli numarasıyla gösteriliyor; aynı numara için ad varsa o ad seçiliyor ve karşı tarafın paylaştığı `~Ad` bilgisi adsız rehber kayıtlarında da kullanılıyor. Eşzamanlı `directory/snapshot` çağrıları tek istekte birleştiriliyor ve HTTP 429 bekleme süresi hesap bazında cihazda saklanıyor.
- **Çevrimiçi durum:** Sunucu ön plan bilgisini onu bildiren bağlantıya bağlıyor ve bağlantı değişince açık sohbetlere güncel durumu iletiyor.
- **VoIP cihaz kaydı:** Geçici sunucu (`5xx`, `429`, `408`) ve ağ hatalarında oturum ile cihaz jetonu geçerliyken artan aralıklı otomatik tekrar ve sinyal bağlantısı yeniden kurulduğunda kayıt tamamlama eklendi.
- **Uygulama içi mesaj balonu:** Gösterimden hemen önce (okunmamış sorgusu ve dil yüklemesi sonrasında) açık olan sohbet yeniden kontrol ediliyor; hedef sohbet açıldığında o sohbete ait görünür balon anında kaldırılıyor.
- **APNs görünür uyarı ve ölçüm:** iOS ön plandayken gecikmeli APNs `"Yeni mesaj"` uyarısının sistem tarafından gösterilmesi kapatıldı. Görünür APNs uyarılarına kişisel veri taşımayan tek kullanımlık `eid` olay kimliği eklendi; sunucu kararı, sağlayıcı sonucu, iOS bildirim uzantısı kaydı ve yerel koordinatör sunum izi eşleştirilebilir hale getirildi.

Bu değişiklikler için canlı dağıtım ve fiziksel iPhone doğrulaması bekliyor. [Rehber regresyonları](../test/contact_service_test.dart) · [Bağlantı regresyonları](../server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/ConnectionLifecycleTest.kt) · [VoIP regresyonları](../test/voip_push_test.dart) · [Bildirim regresyonları](../test/message_notification_module_test.dart) · [Push izleme regresyonları](../server_hardened/signaling-server/src/test/kotlin/com/securechat/signaling/FcmPushSenderTest.kt)

## Canlı kayıtta görülenler

| Saat | Kayıt | Neyi açıklıyor? |
|---|---|---|
| 16.00–17.00 | Rehberin `directory/snapshot` isteği 16.09.26 ve 16.09.27’de HTTP 429 aldı. VoIP cihaz kaydında 11 başarılı istek ve 2 adet 401 vardı. TURN 16.10, 16.12 ve 16.20 civarında toplam 12 hedef adres reddi yazdı. | İki rehber isteği gerçekten hız sınırına takıldı. İstekleri sorunu bildiren tek bir cihaza bağlayan veri yok. |
| 19.40–20.10 | 7 mesaj amaçlı ve 1 arama destekli WebSocket yükseltmesi, 5 başarılı kimlik yenilemesi görüldü. | HTTP 101 soketin yükseltildiğini gösterir. Kullanıcının uygulamayı açtığını veya iOS’un bildirim gösterdiğini buradan çıkaramayız. |
| 20.52 | Nginx erişim kaydında o dakika sıfır satır vardı. Bildirime bağlanabilen bir sağlayıcı gönderim kaydı veya telefon kaydı bulunamadı. | Açık soketten gelen bir olay, telefonda oluşturulan yerel bildirim ve daha önce gönderilip sonradan teslim edilen APNs uyarısı bu kayıttan ayırt edilemiyor. |
| 20.55–21.10 | VoIP cihaz kaydında 11 başarılı istek vardı. 20.59.29 ve 21.03.36’da iki kayıt isteği 401 aldı. TURN, 21.01.02, 21.01.03 ve 21.01.32’de özel ağ adreslerine (RFC 1918) yöneltilen üç isteği reddetti. | 401 uygulamanın sunucuya cihaz kaydı sırasında alındı. TURN satırları belirli medya adaylarının elendiğini gösteriyor. Aramayı tanımlayan ortak kayıt veya seçilen bağlantı çifti olmadan, iki yöndeki başarısız aramaları bu olaylara atfetmek mümkün olmadı. |

Nginx arşivi ve coturn'ün dosyası ayrı ayrı okundu. Akşam aralığına ait, belirli bir aramayı PushKit veya CallKit’e kadar izleyebilen sunucu ve cihaz kaydı elde edilemedi. APNs gönderiyi kabul ettikten sonra cihaz koşullarına bağlı olarak saklayıp daha sonra teslim edebilir. [Apple’ın APNs teslim açıklaması](https://developer.apple.com/documentation/usernotifications/viewing-the-status-of-push-notifications-using-metrics-and-apns)

## Güncel kodda tekrarlanan davranışlar

| Konu | Deney ve sonuç | Önerilen düzeltme |
|---|---|---|
| Kapalı iPhone’un çevrimiçi görünmesi | İlk soket ön planda olduğunu bildirdi. Aynı hesap için yeni, arama destekli bir soket onun yerini aldı ve ön plan bildirimi göndermedi. Buna rağmen başka hesaptan yapılan yeni sorgu çevrimiçi döndü. Önceden açık oturumu olmayan, yalnızca mesaj almak için bağlanan istemci ayrı testte çevrimdışı kaldı. | Ön plan bilgisinin sahibi onu bildiren soket olmalı. Oturum değişirken eski durum temizlenip izleyicilere iletilmeli. Yeni oturum kendi ön plan bildirimini gönderince çevrimiçi olmalı. [Sunucudaki durum yönetimi](../server_hardened/signaling-server/src/main/kotlin/com/securechat/signaling/ConnectionManager.kt#L66) |
| Uygulama içindeki mesaj balonu | A sohbetindeyken B’den mesaj alındı. Okunmamış mesaj sorgusu sürerken B açıldı. Gösterim anında B zaten ekranda olmasına rağmen balon göründü. | Sunumdan hemen önce o anda açık olan sohbet yeniden kontrol edilmeli. [Bildirim koordinatörü](../lib/src/notifications/message_notification_service.dart#L432) |
| Rehberde eksik kişi | iOS iki geçerli numara döndürdü. Adı boş olan kayıt keşfe alınmadı. Dart hem numarayı hem adı zorunlu tutuyor. Bu kusur 429 oluşmadan da tekrarlanıyor. | Erişim verilmiş rehberdeki geçerli numarayı keşfe dahil edip ad eksikse numarayı göster. [Kişi filtresi](../lib/src/contacts/contact_service.dart#L80) |
| Yeni kurulumda arama bildirimi | İlk VoIP cihaz kaydı deneyde 503 aldı. Sunucu düzeldikten sonraki üç saniyede ikinci istek çıkmadı. Aynı jetonla kayıt yenilemesi çağrılınca hemen başarılı oldu. Kodda bu geçici hata için zamanlanmış tekrar bulunmuyor. | Oturum ve jeton hâlâ geçerliyken geçici ağ ve sunucu hatalarında sınırlı, aralığı artan tekrar eklenmeli. Üretimdeki iki akşam hatası 401 olduğu için onları bu 503 deneyiyle açıklayamayız. [VoIP kayıt akışı](../lib/src/push/voip_push_service.dart#L212) |

## Okundu, yazıyor ve boş bildirim

- Sunucunun denenen okundu ve yazıyor yolları görünür mesaj bildirimi üretmedi. Build 82’de ayrı bir hata aynı izlenimi verebiliyor. Aynı sohbette başka okunmamış mesaj kaldığında, daha önce okunmuş bir mesajın kuyrukta bekleyen yerel bildirimi gösterilebiliyordu. Build 84, gösterim öncesinde ilgili mesajın kendisini kontrol ediyor. [Gösterim kontrolü](../lib/src/notifications/message_notification_service.dart#L497)
- Uygulama kapalıyken gerçek bir mesaj için sunucunun ürettiği genel “Yeni mesaj” uyarısı iOS tarafından gösterilebiliyor. Bildirim uzantısı yalnızca ses tercihini uyguluyor. Mesajın o anda telefondaki sohbet veritabanına işlendiğini denetlemiyor. Bu yüzden 20.52 olayını bir okundu bilgisine ya da belirli bir mesaja bağlayamadık. [iOS bildirim uzantısı](../ios/MessageNotification/NotificationService.swift#L4)
- Sonraki olayda kaynağı ayırt edecek en küçük ölçüm, kişisel veri içermeyen tek kullanımlık olay kimliğiyle görünür push kararını, sağlayıcı sonucunu ve cihazdaki yerel gösterim kararını eşleştirmek. Telefon çevrimdışıyken veya süreç açılmadan iOS’un gösterdiği uyarılarda, eksik cihaz kaydı ayrıca belirtilmeli.

## Görüntülü arama ve arama geçmişi

- Başka sohbetten gelen mesaj için uygulama içi balon build 83’te eklendi. Görüntülü aramada denetimler normal kullanımda dört saniye sonra gizleniyor. Ekrana dokunmak denetimleri, kendi önizlemesine dokunmak büyük görüntüyü değiştiriyor. Erişilebilir gezinme açıkken süre davranışı farklı. [Balon](../lib/src/app.dart#L134) · [Arama ekranı](../lib/src/features/calls/call_screen.dart#L54)
- Build 83 ve sonrasında geçerli zaman damgası olan arama kayıtlarında tarih ve saat cihazın yerel biçimiyle gösteriliyor. Zamanı hiç kaydedilmemiş eski satırlarda alan boş bırakılıyor. [Geçmiş ekranı](../lib/src/features/calls/call_history_screen.dart#L291)
- Aramadaki iki ayrı kullanıcı deneyimi farklı kanıt gerektiriyor. Telefon hiç çalmadıysa teklifin oluşturulması, VoIP gönderimi, cihazın uyanması ve CallKit raporu izlenmeli. Telefon çaldı ve kabulden sonra bağlantı kurulamadıysa iki uçtaki ICE durumu ve seçilen aday çiftinin türleri incelenmeli. Bunlar IP adresi veya görüşme içeriği toplamadan kaydedilebilir. [WebRTC istatistikleri](https://www.w3.org/TR/webrtc-stats/#dom-rtcicetransportstats-selectedcandidatepairid)

İlgili mevcut testlerden 398 Flutter ve 73 sunucu testi geçti. Eski çevrimiçi durumun yeni sokete geçmesi, yanlış anda gösterilen sohbet balonu ve adsız rehber kaydı için ayrı yerel deneyler beklenen davranışın sağlanmadığını gösterdi. VoIP kaydının geçici hatadan sonraki davranışı dördüncü bir deneyle ölçüldü. Fiziksel iPhone’da yeni bir çağrı yapılmadı. İnceleme sırasında çalışan serviste veya uygulama kodunda değişiklik yapılmadı.
