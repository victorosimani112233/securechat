# iPhone ekran paylaşımı ve ekran görüntüsü koruması

Birebir görüntülü görüşmede **Ekran paylaş** seçeneğini açın. Yayın simgesine dokunun, iOS’ta yayını başlatın ve paylaşılacak uygulamaya geçin. Diğer uygulamaların içeriği ve bildirimler görünebilir. ELÇİM açıkken karşıya yalnızca gizlilik paneli gönderilir. Görüşme mikrofonu WebRTC’de kalır. Cihazın oynattığı ses paylaşılmaz.

ELÇİM’e dönüp **Paylaşımı durdur** seçeneğine dokunun veya iOS’un yayın göstergesinden durdurun. iOS ekran seçicisini kapatıp yayın başlatmadıysanız panelden **Vazgeç** seçeneğini kullanın. Uygulama içinden sonlandırmada ReplayKit bir bitiş uyarısı gösterebilir.

## Mac ve imzalama

1. [Apple Developer Identifiers](https://developer.apple.com/account/resources/identifiers/list) ekranında aynı geliştirici takımıyla açık App ID olarak `com.elcim.app.broadcast` kaydını kontrol edin. Yoksa oluşturun.
2. [App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups) altında mevcut `group.com.elcim.app.share` grubunu bu kimliğe de bağlayın. Runner ve ShareExtension aynı grubu kullanmaya devam eder. Başka grup eklemeyin.
3. Xcode’da Runner ve ScreenBroadcast aynı takım ile imzalanmalı. Otomatik imzalama kullanılıyorsa profilleri yenileyin. Projeyi Mac’te derleyip RunnerTests’i çalıştırın. Ücretsiz Personal Team bu paylaşım için yeterli olmaz.
4. TestFlight öncesinde yeni build numarasının önceki yüklemeden büyük olduğunu kontrol edin. `tool/verify_ios_ipa_symbols.sh` paketlenmiş uzantıyı, sürüm ve grup bilgilerini kontrol eder. İmzalama ve cihaz denemesi ayrıca gereklidir.

## Fiziksel kontrol listesi

- iPhone’dan Android’e ve ikinci bir iPhone’a görüntülü arama yapın. İzin iptalinde kamera ile ses sürmeli. Ardından aynı görüşmede paylaşımı tekrar başlatın.
- Kişisel veri içermeyen bir uygulamada kaydırın ve telefonu çevirin. Karşı uçta hareket ve yön değişimini, iki tarafta konuşma sesini kontrol edin. ELÇİM’e dönünce sohbet veya kamera önizlemesi görünmemeli.
- Paylaşımı sırayla iOS göstergesinden ve ELÇİM düğmesinden durdurun. Karşı uçta kameraya dönüşü kontrol edin. Paylaşım açıkken ve sistem onayı beklerken karşı uçtan kapatın. Sonraki arama yayın başlatmamalı.
- Android’den iPhone’a ters yönde de ekran paylaşımı yapın. Aramayı kilit ekranından alıp uygulamaya dönmeyi ve ekranı tekrar kilitlemeyi deneyin.
- Sohbet listesi, açık sohbet, medya görüntüleyici ve ayarlarda yalnız test içeriğiyle ekran görüntüsü alın. Fotoğraflar’da uygulama alanının siyah olup olmadığını kontrol edin. Normal kullanımda dokunma, klavye ve görüntü etkilenmemeli.
- Harici ekran kaydı başlatın. Uygulama içeriği kapatılmalı. Kayıt sonlandığında ve uygulama ön plana döndüğünde siyah katman kalkmalı.

## Sınırlar

[Apple ekran görüntüsü bildirimini](https://developer.apple.com/documentation/uikit/uiapplication/userdidtakescreenshotnotification) çekimden sonra iletir. Siyah maske UIKit’in güvenli metin alanının mevcut çizim davranışına dayanır. Sürüm değişiklikleri, sistem pencereleri ve klavye için kesin koruma vaat edilemez. Bu yüzden yayın sırasında ayrıca opak bir panel kullanılır.

[ReplayKit yayın seçicisi](https://developer.apple.com/documentation/replaykit/rpsystembroadcastpickerview) iOS 15 ve mevcut WebRTC sürümü için kullanılıyor. Apple yeni SDK’lar için ScreenCaptureKit’e geçiş öneriyor. Ekran kareleri App Group içine dosya olarak yazılmaz. Geçici oturum işaretleri ve WebRTC’nin yerel soketi bu gruptadır.
