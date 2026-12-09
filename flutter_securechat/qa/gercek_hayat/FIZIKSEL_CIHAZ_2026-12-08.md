# ELÇİM iki Samsung ile fiziksel test · 8 Aralık 2026

Saatler Türkiye saatidir. A ve B birer fiziksel Samsung SM-S731B. Android paket yöneticisi A için 1.0.78 (78), B için 1.0.80 (92) gösterdi. İki mevcut test hesabını, diğer telefondaki birebir sohbetle eşleştirdikten sonra işlemleri ELÇİM ve Android arayüzünden yaptım. Oturum sırasında Android bağlantı servisinde iki telefonun varsayılan ağı da hücreseldi. Bu sonuçlar bu iki yüklü APK arasındaki uyumluluğu ölçüyor.

| Senaryo | Cihazda gözlenen sonuç |
|---|---|
| A → B ve B → A birebir mesaj | 15.45 ve 15.46'da iki ayrı test metni de karşı cihazın sohbetinde göründü. Gönderenlerde “Okundu” görüldü. |
| B → A birebir sesli arama | A'da cevaplandı, her iki cihazın sayacı ilerledi. Her iki sistem görüşme ses moduna geçti. Alıcı kapattığında iki geçmişe de 0:17 yazıldı. |
| B → A hızlı yeniden arama, görüntülü | Sesli aramanın kapatılmasından yaklaşık 5,5 saniye sonra yeniden arandı. A tekrar çaldı ve cevapladı. İki kamera ELÇİM tarafından kullanıldı. Arayan kapattı, iki geçmişte 0:27 görüldü. Görüşme sırasında A'da zil ses modu gözlendi. |
| B → A üç dosya | Aynı birebir sohbette 8.322, 1.048.706 ve 16.777.346 baytlık üç sentetik ZIP gönderildi. Üçü de A'da “Açmak için dokunun”, B'de “Okundu” gösterdi. 16 MiB dosya ilk 42 saniyelik gözlem penceresinde henüz görünmemişti, 15.51'de alıcının sohbetinde doğrulandı. |
| İki üyeli grup ve karşılıklı mesaj | B yalnızca A'yı ekleyerek yeni bir test grubu kurdu. A'nın listesinde grup oluştu. Her cihaz diğerinden gelen ayrı test metnini grup sohbetinde gösterdi. |
| B → A grup sesli arama | A'da cevaplandı. İki ekranda da iki katılımcı ve ilerleyen sayaç, iki cihazda da görüşme ses modu görüldü. Telefonların başındaki kullanıcı konuşma sesini iki yönde de duyduğunu doğruladı. B kapatınca iki geçmişte de 0:56 yazdı. |
| A → B grup görüntülü arama | B'de cevaplandı. İki ekranda da iki katılımcı görüldü. Kamera servisinin ürettiği kare sayısı ardışık örneklerde A'da 639'dan 847'ye, B'de 452'den 659'a çıktı. A kapatınca geçmişte A'da 0:26, B'de 0:27 yazdı. |
| Birebir aramayı reddetme | A'nın sesli araması B'ye geldi. B “Reddet”e bastığında A'nın arama ekranı kapandı ve sohbet geçmişinde “Giden sesli arama · Reddedildi” göründü. |
| Cevapsız arama bildirimi | Sonraki denemede B'de cevaplama ekranı göründükten sonra A aramayı kapattı. B'nin Android bildirim servisinde ELÇİM'in etkin `missed_call_channel` kaydı ve “Kaçırılan Sesli Arama” başlığı görüldü. |
| Ekranı kapalı ve kilitli B’ye A’dan birebir sesli arama | Aramadan önce B için Android güç durumu Dozing, tuş kilidi showing=true idi. Arama gelince Awake oldu ve kilit ekranında “Cevapla” göründü. B’den cevaplandı. Her iki sayaç ilerledi, iki cihaz görüşme ses moduna geçti. A kapatınca geçmişe 0:21 yazıldı. |
| A → B birebir görüntülü arama | B cevapladı. İki cihazın kameraları etkin ve ses modları görüşme durumundaydı. Kullanıcı iki yönde de konuşma sesini duyduğunu ve hareketli görüntüyü gördüğünü doğruladı. |
| A → B resim ve ses dosyası | A’dan bir sentetik PNG ve bir saniyelik WAV eklendi. B’de resim kendi dosya adıyla tam ekran önizlemede açıldı. WAV, B’nin sohbetinde kendi adıyla açılabilir ek olarak göründü. |
| Android ELÇİM işlemini sonlandırdıktan sonra kilit ekranına gelen arama | B’de Ayarlar ön plana getirildi. Android’in arka plan işlemini sonlandırma komutundan sonra ve çağrıdan hemen önce B’de ELÇİM ana işleminin bulunmadığı doğrulandı. Telefon Dozing ve kilitliydi. A arayınca B uyandı, “Cevapla” göründü ve yanıt verildi. Önce iki tarafta “Bağlanıyor…”, ardından A’da 00:08 ve B’de 00:06 görüldü. B kapatınca A’nın geçmişine 0:20 yazıldı. Bu senaryo Android ayarlarındaki “Zorla durdur” işleminden farklıdır. |
| B → A grup görüntülü arama ve insan gözlemi | Önceki grup görüntülü aramasının tersi yönde B aradı ve A cevapladı. A’da iki katılımcı göründü. Kullanıcı bu görüşmede iki yönde de sesi duyduğunu ve hareketli görüntüyü gördüğünü doğruladı. |
| B → A ikinci 16 MiB dosya, gönderirken uygulama değişimi | Gönder düğmesine basılınca 0,18 saniyede B’de Android Ayarlar açıldı. Ara kontrolde ELÇİM yeniden ön plandaydı. Aktarım hâlâ sürerken Ayarlar tekrar açıldı ve B kilitlendi. A’da dosyanın göründüğü 110,9. saniyede B’nin ekranı Dozing durumundaydı. Bu ölçüm, kilitliyken tamamlanan bir aktarımı doğruluyor. B’nin 110,9 saniyenin tamamını arka planda geçirdiği doğrulanmadı. |

## Alıcıda dosya bütünlüğü

Her ZIP'i A'nın sohbetinden “Uygulamayla aç” ile Samsung Dosyalarım'da açtım. Tek üye olan `qa-synthetic.dat` dosyasını çıkardım ve A'da hesaplanan SHA-256 değerini gönderilen arşivdeki aynı dosyayla karşılaştırdım.

| ZIP boyutu | A'da açılan içeriğin SHA-256 değeri | Kaynakla eşleşme |
|---|---|---|
| 8.322 bayt | `a3f636f144d4b3f148b67b3832a22ad2bc2f43289dea813b86d61f44c8dc3ec1` | Evet |
| 1.048.706 bayt | `cbce4e316b41e9c61c0a9119db8b06e8ba6f5fdfe8b4b901e47496b7beaf4c3f` | Evet |
| 16.777.346 bayt | `42133dd093bb30186ba978b61996db557ccb2548ace0ec85f3d966f22d63d957` | Evet |

İkinci 16 MiB denemesinde alıcıda çıkarılan içeriğin SHA-256 değeri de kaynağıyla eşleşti (`c636cdaab8e2ff911c11791d63d93847a5aad5e5312d4d60b32614cc5d23bda3`).

## Ses yönlendirmesi için açık gözlem

A’daki build 78, cevaplanmış iki görüntülü görüşmede (bir birebir, bir grup) Android ses servisinde `Actual mode = MODE_RINGTONE` gösterdi. Aynı anlarda B’de `MODE_IN_COMMUNICATION` vardı. Grup aramasında A'nın ses modunun sahibi `com.android.server.telecom` idi. Sonraki birebir ve grup görüntülü görüşmelerinde iki telefon da görüşme moduna geçti ve kullanıcı iki yönlü medyayı doğruladı. Zil modunun gözlendiği ilk iki görüşmede ayrıca dinleme ölçümü yapılmadığı için bu durumun ses kaybına veya ses yönlendirme sorununa yol açıp açmadığı açık.

Bu oturum iki Samsung ve iki üyeli bir grup ile yürütüldü. iOS, üç veya daha çok katılımcı ve bu raporda belirtilmeyen sürüm/ağ kombinasyonları kapsam dışındadır.

## İki telefonda 1.0.80 (93) ile yeniden test

Her iki Samsung da aynı imzalı APK ile yerinde güncellendi. Paket yöneticisi iki cihazda da build 93'ü ve önceki ilk kurulum tarihini gösterdi. İki mevcut hesap da kendi sohbetini açabildi.

| Fiziksel kontrol | Sonuç |
|---|---|
| B → A, aynı 16.777.346 baytlık ZIP, iki cihaz da hücresel ağda | Gönder düğmesine basılmasından A'nın sohbetinde açılabilir ekin görülmesine kadar build 92'de 62,0 sn, build 93'te 56,9 sn geçti. Her sürümde bir aktarım ölçüldü. |
| Build 93'te gönderim yüzdesi ve dosya bütünlüğü | B'nin dosya balonunda ilerleme %12'den %100'e kadar izlendi. A'da arşiv açılıp dosya çıkarıldı. SHA-256 değeri kaynakla eşleşti. |
| A → kilitli B, birebir metin, build 93 | B'nin Android kaydında 16.32.11'de FCM mesaj uyandırması görüldü. Gönderende ilk durum örneklemesinde tek tik (Gönderildi), yaklaşık beşinci saniyede B kilitliyken çift tik (Alındı) görüldü. B'de sohbet açılınca durum Okundu'ya geçti. |

## 70 MiB dosyada üç hücresel kesinti

8 Aralık’ta iki fiziksel Samsung’un mevcut ELÇİM sohbeti ve canlı sinyal sunucusu kullanıldı. Çalışan sunucu JAR’ı yedeklendi ve güncelleme sonrasında sağlık uç noktası HTTP 200 döndürdü. Telefonlara aynı imzalı 1.0.80 (94) APK yerinde kuruldu. Paket özeti ve her iki telefonun ilk kurulum tarihleri kontrol edildi.

İlk denemede 70 MiB dosya, gönderende yaklaşık %49 görünürken veri kesildi. Sunucu sonraki istekte 34.955.261 baytı doğruladı ve alıcıda arşivden çıkarılan içeriğin SHA-256 özeti kaynakla eşleşti. Gönderen balonu aktarım sürerken “Başarısız” gösterdi. 30 saniyeden eski gönderimleri işaretleyen bakım işlemi, diskte yeniden denemeye hazır eki olan mesajları koruyacak şekilde güncellendi.

İkinci denemede farklı içerikli 73.400.320 baytlık bir ZIP gönderildi. B’nin hücresel verisi üç kez kapatıldı. Wi-Fi kapalıydı. Her satır, veri yeniden açıldıktan sonra gönderenin canlı sunucudan aldığı devam konumunu gösterir. Şifreli aktarımın toplamı 73.418.264 bayttı.

| Kesinti | Veri kapalı | Sunucuda korunan bayt | Gönderilecek kalan bayt | Veri açıldıktan sonraki ilk başarılı konum sorgusu |
|---|---:|---:|---:|---:|
| 1 | 8,2 sn | 12.421.916 | 60.996.348 | 53,4 sn |
| 2 | 8,2 sn | 30.821.142 | 42.597.122 | 53,5 sn |
| 3 | 8,2 sn | 55.350.827 | 18.067.437 | 53,7 sn |

17.41.44’te gönder düğmesine basıldı. 17.49.31’de A’nın sohbetinde dosyanın tek balonda açılabilir olduğu görüldü. Arada elle yeniden gönderme yapılmadı. 7 dk 46,5 sn içine kesintiler, otomatik yeniden denemeler ve alıcının indirmesi dahildir. B’nin sohbetinde yüzde yeniden ilerledi, kesintiler boyunca örneklenen ekranlarda “Başarısız” görünmedi ve son durum “Okundu” oldu. A’da arşiv açıldı ve tek üyesi olan 73.400.190 baytlık dosya çıkarıldı. SHA-256 özeti kaynakla aynıydı (`f7257b57e39a2d15811e11294a08ca7b4e9b53f29942ab5b532036bfafdb6bae`).

## İki cihaz arasında monkey testi

8 Aralık 2026’da iki Samsung’un mevcut birebir sohbetinde 1.0.80 (94) ile çalıştırıldı. Rastgele sıra için tohum `8121752` kullanıldı. Chat ekranındaki kaydırmalar Android Monkey ile, mesaj ve arama işlemleri görünür düğmeleri kullanarak yürütüldü.

| Senaryo | Cihazdaki gözlem |
|---|---|
| Aynı anda iki yönde mesaj, peş peşe gönderim ve alıcının ana ekrandan geri dönmesi | Dosyayla eşzamanlı giden metin dahil, işaretli 10 ayrı test mesajının her biri iki sohbet ekranında birer kez görüldü. |
| Bir telefon 256 KiB ZIP gönderirken diğerinin metin göndermesi | Alıcıda ZIP açılabilir tek balon olarak göründü. Ters yönde metin de iki ekranda birer kez görüldü. |
| Sohbet geçmişi ve gezinme | İki cihazda toplam 96 rastgele kaydırma uygulandı. Sohbet geçmişi eski satırlarda kalınca son mesaja dönülerek görünürlük denetimi tekrarlandı. |
| Sesli ve görüntülü arama, ret ve arayanın vazgeçmesi | Sesli ve görüntülü arama kabul edildi. Görüntülü çağrıda Android Telecom, B’de 17.57.12 ve A’da 17.57.13’te ACTIVE kaydetti. İki cihazın kameraları etkindi. Ayrı çağrılarda görüntülü çağrıyı reddetmek ve çalan sesli çağrıyı arayanın kapatması iki tarafı da sohbet ekranına döndürdü. Bu turda ses ve görüntü kalitesi insan tarafından değerlendirilmedi. |
| Aynı anda karşılıklı sesli arama (ARA-01) | 17.59.44 ve 18.01.23’te tekrarlandı. Her iki seferde iki telefonda da giden çağrı ekranı kaldı. Android Telecom her iki cihazda geçici gelen ve giden kayıtlar açtı. Dört gözlemin hiçbirinde ACTIVE görülmedi. Giden aramanın başlangıcından son çağrı kaydının kapanmasına kadar ilk denemede 60,5 / 61,1 sn, ikincide 60,4 / 61,2 sn geçti. Sonraki tek taraflı sesli arama kuruldu ve kapatıldı. |
| Uygulama sağlığı | Test aralığında iki cihazın Android olay günlüğünde ELÇİM için sıfır çökme ve sıfır ANR kaydı görüldü. Test sonunda iki hesap kendi sohbetindeydi. Hücresel veri açık ve ekran yönü önceki otomatik ayarındaydı. |

`CallManager._handleOffer`, aynı kişiyle canlı birebir oturum varken onun yeni teklifini de mevcut oturumun tekrarı gibi ele alıp erken dönüyor. Karşılıklı iki bağımsız teklif için kazanan seçilmiyor ve bu daldan meşgul cevabı gitmiyor. Var olan `qa/gercek_hayat/ara_01_es_zamanli_teklif_glare_test.dart` aynı sürümde yeniden çalıştırıldı ve aynı beklentide başarısız oldu. ARA-01 açık kaldı.

## 9 Aralık takibi

İki Samsung mevcut hesapları korunarak aynı imzalı 1.0.80 (95) APK ile yerinde güncellendi. Testler kurulmuş iki hesabın birebir sohbetinde yürütüldü.

| ARA-01 | Samsung A | Samsung B |
|---|---:|---:|
| İlk eşzamanlı arama, iki dokunuşun başlangıcından son Telecom kapanışına | 1,04 sn | 1,02 sn |
| İkinci eşzamanlı arama, aynı ölçüm | 1,02 sn | 0,94 sn |

İki denemede de telefonlar kendiliğinden sohbete döndü. Ardından A tek başına aradı, B cevapladı ve iki cihazda görüşme kuruldu. Düzeltme, birbirini aynı anda arayan iki tarafın girişimini “meşgul” ile sonlandırır. Her iki teklifin referansı ayrı ayrı kapatılır. Düzeltme öncesinde ARA-01 testinde iki taraf da `ringing` durumunda kalmıştı. Aynı test ve yeni gecikmiş teklif/kapatma regresyonları düzeltmeyle geçti. iOS’ta fiziksel deneme yapılmadı.

**Hücresel veri döndükten sonraki bekleme.** Canlı sunucuda aynı yeniden başlatılabilir yükleme yoluna 16 MiB test ZIP’i gönderildi. Veri 09.58.15’te kesildi ve 09.58.23,445’te tekrar açıldı. İstemcinin gönderdiği konum sorgularında aşağıdaki yanıtlar kaydedildi.

| Saat (TSİ) | Sunucu yanıtı | Sonraki işlem |
|---|---|---|
| 09.58.24,051 | HTTP 409 | 2 saniye sonra yeniden dene |
| 09.58.26,182 | HTTP 409 | 5 saniye sonra yeniden dene |
| 09.58.31,306 | HTTP 409 | 15 saniye sonra yeniden dene |
| 09.58.46,524 | HTTP 409 | 30 saniye sonra yeniden dene |
| 09.59.16,800 | HTTP 200 | 4.164.380 bayt korunmuştu, kalan 12.616.956 bayt gönderildi |

Aynı anahtar ve uzunlukla yapılan sorgunun sonradan başarılı olması, önceki isteğin aktarım kilidini tuttuğu süreyle uyumlu. Sunucunun kilidi bıraktığı kesin an son 409 ile ilk 200 arasındadır. Mobil veri açıldıktan ilk başarılı konum sorgusuna kadar 53,4 saniye geçti. Alıcıda dosya tek ve açılabilir bir balon olarak doğrulandı.

**Sunucu düzeltmesinin doğrulaması.** İki Samsung, USB üzerinden yerel Ktor sunucusuna bağlandı. Gönderenin HTTP bağlantısı açık tutulurken 70 MiB dosyanın veri akışı üç kez durduruldu. Her duruşun başında erken konum sorgusu 409 aldı. Veri akışı 3,35 saniye durduktan sonra yeni bağlantının ilk sorgusu aşağıdaki sonuçları verdi.

| Sunucuda korunmuş konum | Konum sorgusu ve yanıtı |
|---|---:|
| 12 MiB | 88 ms |
| 32 MiB | 88 ms |
| 54 MiB | 77 ms |

Her seferinde gönderim bu konumdan sürdü. Diğer Samsung aynı ek kimliğiyle 73.400.320 baytı aldı ve SHA-256 kaynakla eşleşti. Bu ölçüm telefonların TCP bağlantılarıyla yapıldı. Ardından düzeltme canlı sunucuya kuruldu ve aynı iki Samsung'da ELÇİM içinden 90 MiB arşiv üç kesintiyle ve kesintisiz gönderildi. [90 MiB süreleri ve bütünlük sonuçları](../../docs/DOSYA_AKTARIMI_SAHA_TESTLERI_2026-12-09.md)
