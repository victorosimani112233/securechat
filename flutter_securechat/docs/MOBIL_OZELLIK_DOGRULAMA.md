# ELÇİM mobil özellikleri ve sürüm kontrolü

Bu paketin öncesindeki yerel dönüş noktası `backup/ozellikler-oncesi-9a478ab` dalında, `9a478ab` commit’indedir. Sunucu veya veritabanı şeması değişmedi. Yeni davranışların iki tarafta da görülebilmesi için iki telefonda aynı istemci sürümü kullanılmalı.

## Simge menüsü

Android’de güncellemeden sonra uygulamayı bir kez açın. Ana ekranda simgeye basılı tutun. iOS’ta üç eylem uygulama paketinde tanımlanır.

| Eylem | Beklenen sonuç |
| --- | --- |
| Yeni sohbet | Kişi seçimi açılır. Seçim yapılmadan ileti gitmez. |
| Kendime mesaj | O hesap için cihazda tutulan notlar açılır. Sohbet kilitliyse kimlik doğrulaması istenir. |
| Aramalar | ELÇİM arama geçmişi açılır. Otomatik arama başlamaz. |

Menüde kişi veya mesaj verisi yoktur. Her seçeneği uygulama açıkken, arka plandayken ve süreç kapalıyken deneyin. Oturum yoksa önce karşılama veya giriş akışı tamamlanmalıdır. Bir kısayolla girip geri dönün ve uygulamayı tekrar öne getirin. Aynı işlem ikinci kez tetiklenmemelidir. Kilitli notların parolasını yanlış girin ve içeriğin görünmediğini kontrol edin.

## Sohbet ve medya

| Özellik | Cihazdaki kontrol |
| --- | --- |
| Kendime mesaj | Uçak modunda metin ve fotoğraf kaydedin. Yeniden açınca içeriği ve ikinci telefona gönderim olmadığını kontrol edin. Notlar cihazlar arasında eşitlenmez. |
| Mesaj sabitleme | Birebir sohbette bir mesaja uzun basıp **Mesajı sabitle** seçeneğine dokunun. İki telefonda üst bant ve raptiye görünmeli. Sohbeti tekrar açıp banda dokunun. Eski mesajın bulunduğu sayfa yüklenmeli. |
| Sabit mesajı değiştirme | Başka bir mesaja uzun basın. **Sabitlenmiş mesaja git** ile ilk mesaja dönün. Üst bantta × ile sabitlemeyi kaldırın. Artık ikinci mesajı sabitleyebilmelisiniz. |
| Sabitleme yetkisi ve süre | Grupta yönetici mesaj sabitleyebilmeli, diğer üyeler banda dokunup mesajı görebilmeli. Tek gösterimlik içerikte sabitleme sunulmamalı. Süreli mesajın süresi dolunca sohbet açıkken bant kendiliğinden kalkmalı. |
| Fotoğraf albümü | Birlikte seçilen fotoğrafları gönderin. Ayrı ayrı açın, kaydırarak yanıtlayın, uzun basıp iletin ve teslim işaretlerini kontrol edin. Araya başka bir mesaj girerse sıra korunmalı. |
| Hatırlatıcı | Kalıcı bir mesaja uzun basıp gelecek zamanı seçin. Yerel uyarıda mesaj metni görünmemeli. Android zamanlaması kesin değildir. |
| Arama ve tarihe gitme | Sohbet listesinde gönderen, gün, konuşma ve içerik türünü birlikte filtreleyin. Arama açıkken sohbeti kilitleyip sonuçlardan çıktığını kontrol edin. Sohbet menüsünden eski bir güne gidin. |
| Sohbet kilidi | İki sohbete farklı parola koyun. Birinin parolasını değiştirin. Eski parolası ve diğer sohbetin parolası o sohbeti açmamalı. |
| Tek görüntülemelik video | Kısa MP4 ve MOV gönderin. Video bitince ve uygulama arkaya alınınca tekrar açılamamalı. Dış uygulamaya aktarma ve paylaşma seçenekleri görünmemeli. Kodek desteği her cihazda ayrıca denenmeli. |
| Fotoğraf düzenleme | Kırpın, çizim ve yazı ekleyin. Gönderim önizlemesini ve alıcıdaki sonucu karşılaştırın. GPS etiketli bir kaynakla her kaliteyi deneyin. Kaynak değişmemeli, gönderilen fotoğrafta konum bulunmamalı. |

Standart ve HD için uzun kenar sınırları 1600 ve 3200 pikseldir. Orijinal boyut seçeneği çözünürlüğü korur, düzenlenmiş veya konum bilgisi temizlenmiş görüntüyü PNG olarak kaydeder. Bu kopya kaynak JPEG’den daha büyük olabilir. Hareketli GIF ayrı işlenir. Konum temizliği fotoğraf gönderme akışı içindir, arşiv içindeki veya belge olarak taşınan içerikleri kapsamaz.

## Gruplar

- Grup etkinliği oluşturun. İkinci hesaptan katılım yanıtını değiştirin ve geri çekin. Adlar ve sayılar etkinlik kartında güncellenmeli. Yanıtlar için ayrıca sistem bildirimi üretilmez.
- Bir ankete bitiş saati ekleyin. Başka bir katılımcının erken kapatamadığını, oluşturanın kapatabildiğini ve kapandıktan sonra yeni oy kabul edilmediğini doğrulayın. Eski istemciler yeni alanları tanımayabilir.
- Duyuru modunu açın. Yönetici ve üye hesaplarından metin ve dosya göndermeyi deneyin. Yeni üye ekleyin ve kısıtlamanın ona da uygulandığını kontrol edin.
- Grup bilgisi ekranından davet bağlantısını paylaşın ve QR kodunu diğer telefonda okutun. Yöneticiye katılım isteği gitmeli. Yönetici onayından önce erişim açılmamalı. Bağlantı 24 saat geçerlidir ve daveti üreten yönetici cihazının yerel kaydına bağlıdır. Bağlantıyı açan cihazda ELÇİM kurulu olmalıdır.

## Aramalar

İki fiziksel telefonda Android → iOS, iOS → Android ve iOS → iOS yönlerini deneyin. İlk aramayı kapatıp 5 saniye sonra yeniden arayın. İki yönlü ses ve görüntüyü her denemede doğrulayın.

- Ayarlardaki düşük veri tüketimi ve gürültü engelleme seçeneklerini ayrı ayrı değiştirin. Yeni birebir ve grup aramalarını karşılaştırın. Düşük veri seçimi 480 × 270 ve saniyede 15 kare hedefler. Gerçek ağ trafiğini saha testinde ölçün.
- Birebir sesli görüşmede görüntülüye geçiş isteği gönderin. Önce reddedin, sonra kabul edin. Kabulden önce kamera açılmamalı. Kamera iznini reddedince sesli arama çalışmaya devam etmeli.
- Birebir görüntülü görüşmede arka planı bulanıklaştırın. Ön ve arka kamerayı deneyin. Etkiyi karşı taraftan doğrulayın.
- Ekran paylaşma iznini reddedin, ardından tekrar deneyip kabul edin. Android’de sistemin seçtirdiği içeriği, iPhone’da başka bir uygulamaya geçince o uygulamanın hareketli görüntüsünü kontrol edin. [iPhone yayın ve gizlilik kontrollerini](IOS_EKRAN_PAYLASIMI.md) uygulayın. Korumalı ekranlar gizli kalmalı. Paylaşımı durdurun ve görüşmeyi kapatınca yakalamanın sonlandığını doğrulayın.
- Küçük pencereye geçin ve geri dönün. Diğer telefon kapattığında pencerede sohbet içeriği kalmamalı.

## Yayın öncesi

Flutter testleri ile Android derlemesi, iOS imzalı derleme ve fiziksel cihaz kontrollerini kapsamaz. Mac üzerinde Runner ve RunnerTests hedeflerini derleyip test edin. Özellikle iOS’ta uygulama simgesi, AVKit, Vision, ekran paylaşımı ve sonlandırılmış uygulamadaki gelen çağrıyı cihazda doğrulayın. Bu pakette sürüm numarası yükseltilmedi.
