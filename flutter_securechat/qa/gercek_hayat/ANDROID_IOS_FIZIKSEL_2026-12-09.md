# ELÇİM Android ve iPhone fiziksel testleri · 9 Aralık 2026

Samsung SM-S731B üzerinde ELÇİM 1.0.80 (95), iPhone17,3 üzerinde iOS 26.3 ve TestFlight 1.0.80 (86) kullanıldı. Saatler Türkiye saatidir. Denemeler iki cihazdaki mevcut test hesaplarıyla yapıldı.

## Yayını engelleyen iOS çökmesi

**12.09.16,545 TSİ** — iPhone’dan başlatılan grup görüntülü araması sırasında ELÇİM ön planda çöktü. Cihazın orijinal `Runner-2026-12-09-120917.ips` raporunda süreç `Runner`, build `86`, hata `EXC_BAD_ACCESS (SIGSEGV) / KERN_INVALID_ADDRESS` ve hatayı alan iş parçacığı `27 DartWorker` olarak görünüyor. Android Telecom aynı zaman aralığında grup çağrısını 12.08.46,009’da etkin, 12.09.16,994’te kapanmış kaydetti. Android’in kapanış kaydıyla iPhone’un çökme kaydı arasındaki yaklaşık yarım saniye nedensellik sırasını belirlemek için yeterli değildir.

Flutter 3.44.9’un resmi iOS release paketinden alınan arm64 dSYM’nin UUID’si, çökme raporundaki Flutter UUID’siyle birebir eşleşti (`4C4C4467-5555-3144-A192-3BD2FBB8A250`). Eşleşen sembollerle çözülen ilk üç adres aşağıdadır.

| Flutter imajındaki konum | Sembol |
|---|---|
| `0x5e44c0` | `dart::BaseGrowableArray::~BaseGrowableArray`, `dart::Log::~Log` ve `dart::OSThread::~OSThread` içinde |
| `0x5e4418` | `dart::OSThread::~OSThread` |
| `0x5e426c` | `dart::OSThreadPtr::~OSThreadPtr` |

Belleğe geçersiz erişim, Dart iş parçacığı kapanırken ona ait günlük tamponu temizlendiğinde ortaya çıktı. Hatalı bellek durumunu başlatan kod bu çağrı yığınından belirlenemiyor. Flutter hata kaydında başka bir ekip de WebRTC ve CallKit görüşmesi sonlanırken benzer izi bildirmiş. O ekip eklentiyi değiştirdikten sonra 16 kapanışta tekrar görmediğini belirtmiş. ELÇİM deposunda `flutter_webrtc` sürümü `1.6.0` olarak sabit. Eklenti sürümünü tek değişken tutan bir iOS karşılaştırma derlemesi ve aynı iki telefonda görüşme kapanışı kontrolü gerekiyor. [Benzer saha raporu ve karşılaştırmanın sınırları](https://github.com/flutter/flutter/issues/192369#issuecomment-5771630135)

Android’de ayrıca etkin görüşme açıkken ikinci bir Telecom kaydı çalmaya geçti (12.08.47,519). Bu kayıt 12.09.47,463’te kapandı. Ayrı bir arama girişimi mi yoksa aynı çağrı için ikinci kayıt mı olduğu belirlenemedi.

## Birebir mesaj ve arama

| Yön ve senaryo | Cihazdaki gözlem |
|---|---|
| Android → iPhone, metin | Samsung’un 11.37’de gönderdiği işaretli mesajı kullanıcı iPhone’da gördü. Samsung’da aynı mesaj önce “Gönderildi”, daha sonra “Okundu” göründü. Ara “Alındı” durumunun süresi ölçülmedi. |
| iPhone → Android, metin | iPhone’dan gönderilen yanıt Samsung’daki aynı sohbette 11.41 zamanıyla göründü. |
| Android → kilitli iPhone, sesli arama | 11.31.32’deki aramanın VoIP push’u yaklaşık bir saniye sonra iPhone kaydına düştü. Kullanıcı iPhone’un çaldığını ve gelen arama ekranını gördüğünü doğruladı. Arayan 11.31.58’de kapattı. Bu sonuç önceki çalmayan aramaların nedenini açıklamıyor. |
| iPhone → Android, görüntülü arama | 11.43’te Samsung cevapladı. Android Telecom aramayı etkin, Android ses servisi görüşme modunu kaydetti. iPhone 11.43.58’de ses oturumunu etkinleştirdi. Kullanıcı ses ve görüntü olduğunu bildirdi. |
| Android → iPhone, sesli arama | iPhone 11.45.04’te kabulün tamamlandığını ve ses oturumunun etkinleştiğini kaydetti. Samsung’daki arama etkinleşti ve arayan kapatınca sonlandı. Kullanıcı iki yönde konuşma sesini doğruladı. |
| Android → iPhone, sonraki görüntülü arama | Önceki çağrının iOS kapanış kaydı 11.45.26. Görüntülü çağrının push’u 11.45.35’te, kabulü ve ses aktivasyonu 11.45.45’te görüldü. İki yönde konuşma sesi ve hareketli görüntü kullanıcı tarafından doğrulandı. |
| Android → iPhone, arayanın vazgeçmesi ve 5–6 saniyede yeniden araması | İlk çağrı Android Telecom’da 11.57.01,716’da kapandı. İkinci çağrı 11.57.07,340’ta başladı. Aradaki süre 5,624 saniyeydi. iPhone iki ayrı VoIP push aldı (11.56.47 ve 11.57.09) ve CallKit ikisini de hatasız raporladı. İki çağrıyı da arayan kapattı. |

## Grup ve eşzamanlı kullanım

Samsung’da yalnız bu iki hesabı içeren bir grup kuruldu. Grup başlığında iki üye göründü. Samsung’dan gönderilen grup mesajı ilk incelemede “Gönderildi” durumundaydı. Samsung’dan başlatılan grup görüntülü aramasının push’u 11.55.37’de iPhone’a ulaştı ve CallKit gelen aramayı başarıyla bildirdi. Bu 35 saniyelik denemede Samsung görüşmede tek katılımcı gösterdi. Arayan kapattı.

12.06’daki kontrolde grup mesajı “Alındı” durumundaydı. Bu kez Samsung’dan yapılan grup **sesli** aramasında iPhone önce push’u aldı (12.06.31), ardından kabul işlemini tamamladı (12.06.38) ve ses oturumunu açtı (12.06.39). Samsung’da iki katılımcı ve Telecom kaydında etkin görüşme görüldü. Bu aramaya özgü iki yönlü işitme kontrolü yapılmadı.

Son kontrolde Samsung’un grup mesajı “Okundu” durumundaydı. iPhone’dan yazılan işaretli grup yanıtı da Samsung’daki aynı grupta 12.07 zamanıyla görüldü.

90 MiB yüklemesi sırasında Samsung’da sohbet içinde 24 kaydırma uygulandı (tohum `9121148`). Doğru sohbete dönüldüğü denetlendi. Peş peşe gönderilen üç ayrı test metninin her biri Samsung’da bir kez göründü ve üçü de “Alındı” durumuna geçti.

## Dosya aktarımı

Samsung aynı sohbete 8.322, 1.048.706 ve 16.777.346 baytlık üç ayrı test ZIP’i gönderdi. Üç gönderinin balonunda da “Okundu” görüldü. Bu durum, arşiv açma ve içerik bütünlüğü ölçümlerinden ayrı değerlendirildi.

70 MiB ZIP gönderilirken Samsung’un hücresel verisi üç kez sekizer saniye kapatıldı. Aşağıdaki süreler, veriyi açma komutunun tamamlanmasından sunucudaki konumun öğrenilmesine kadardır. Toplam şifreli yük 73.418.264 bayttır.

| Kesinti | Sunucuda korunmuş bayt | İlerleme | Yeniden başlama konumunun öğrenilmesi |
|---|---:|---:|---:|
| 1 | 10.169.116 | %13,9 | 1,12 sn |
| 2 | 27.429.657 | %37,4 | 3,17 sn |
| 3 | 45.692.462 | %62,2 | 0,84 sn |

70 MiB ZIP ve ayrı WAV dosyası için Samsung’daki durum önce “Gönderildi”, sonra “Alındı” oldu. Bu gözlem iPhone’daki dosyanın SHA-256 ölçümü değildir.

90 MiB arşivin kesintisiz gönderiminde gönder düğmesinden Samsung’da “Gönderildi” görülmesine kadar 314,5 saniye geçti. Ardından “Alındı” da gözlendi. Bu süre içinde küçük mesajlar gönderildi ve arama denemeleri yapıldı. Süre eşzamanlı kullanımı içerir.

İkinci 90 MiB gönderiminde üç ayrı veri kesintisi uygulandı. Sunucu verinin tekrar açılmasından 0,77, 0,81 ve 0,79 saniye sonra sırasıyla 13.249.308, 33.576.497 ve 53.835.312 baytın korunduğunu bildirdi. Şifreli yükün tamamı 94.394.904 bayttı.

| 90 MiB, Android → iPhone | Gönder düğmesinden Samsung’da “Gönderildi” görülmesine | Sonraki teslim göstergesi |
|---|---:|---|
| Kesintisiz | 5 dk 14,5 sn | Alındı |
| Üç hücresel veri kesintisiyle | 5 dk 31,5 sn | Alındı |

İki ölçüm arasındaki fark 17,0 saniyeydi. Mobil ağ hızı ve eşzamanlı kullanım değiştiği için bu farktan tek başına kesinti başına maliyet hesaplanamaz.

Samsung ikinci bir 16 MiB ZIP gönderirken Android Ayarlar öne alındı ve ekran kilitlendi. Ekran 3,0 ve 53,1. saniyelerde `Dozing` durumundaydı. ELÇİM’e dönüldüğünde 56,9. saniyede dosya “Gönderildi” gösterdi. Yüklemenin tam olarak hangi saniyede bittiği saptanmadı.

**16 MiB gidiş-dönüş bütünlüğü doğrulandı.** iPhone’dan geri gönderilen ZIP, Samsung’da 12.08 zamanıyla ayrı bir gelen dosya olarak görüldü. Bu balondan açılan arşivden `qa-synthetic.dat` çıkarıldı. İçeriğin SHA-256 değeri kaynak arşivdeki aynı dosyayla eşleşti (`42133dd093bb30186ba978b61996db557ccb2548ace0ec85f3d966f22d63d957`). iPhone’da gönderime basılma anı ölçülmediği için ters yönde aktarım süresi verilmedi.

## Açık kalan fiziksel doğrulamalar

Çapraz platform matrisinin tamamı geçmedi. iPhone’dan başlatılan birebir sesli arama, iki tarafın aynı anda araması, karşılıklı ret ve kilit ekranında cevapsız arama bildirimi, iPhone göndericiyken küçük ve büyük dosyalarda kesinti ve arka plana alma, iPhone tarafında rastgele gezinme ve görüntü/ses eklerini iki cihazda açma hâlâ ayrı doğrulama gerektiriyor. Grup görüntülü aramasının kapanışında üretim adayı için yukarıdaki çökme açık.
