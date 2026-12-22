# İhracat uyumu · şifreleme

**Teknik yanıt** · Uygulama şifreleme kullanır. Apple işletim sisteminin sağladığı şifrelemeye ek olarak haricî kütüphaneler içerir. iOS plist dosyasında `ITSAppUsesNonExemptEncryption=false` yazıyor. Bu anahtarın anlamı, muafiyet dışı şifreleme kullanılmadığı beyanıdır. Yorum satırında geçen 5D992.c sınıflandırması bağımsız bir onay belgesi sayılmaz.

| İşlev | Kaynak |
|---|---|
| Birebir ve grup mesajlaşması | `native/securechat_crypto/Cargo.toml` içinde vodozemac 0.9, Olm ve Megolm |
| Medya ve veri koruma | Rust chacha20poly1305, Dart cryptography, iOS SQLCipher |
| Arama ve iletişim | flutter_webrtc, WebRTC medya aktarımı, TLS üzerinden sinyal ve dosya aktarımı |

1. App Store Connect → App Information → App Encryption Documentation ve ilgili build’in Export Compliance sorularını açın. Önce aynı kapsamı ve ülke listesini kapsayan geçerli bir karar bulunup bulunmadığını kontrol edin.
2. Uygulamanın yalnızca işletim sistemi şifrelemesi kullandığı şıkkını seçmeyin. Kullanılan algoritmaların standardizasyonunu, protokol ve uygulama farklarını, dağıtım sınıfını ve muafiyet dayanağını yetkili kişi doğrulamalı.
3. [Apple belge tablosuna](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/) göre işletim sistemi dışındaki standart algoritma kategorisinde Fransız beyanı yalnız Fransa dağıtımında istenir. Standart kurumların kabul etmediği özel algoritmalar kategorisi için ABD CCATS ve Fransa’ya dağıtım varsa ilgili Fransız belgesi gündeme gelir. Aşağıdaki teknik yazı bu belgelerin yerine geçmez.
4. Muafiyet teyit edilirse kanıtı saklayın. Aksi durumda plist yanıtını ve gerekiyorsa Apple’ın verdiği `ITSEncryptionExportComplianceCode` değerini güncelleyip doğru build’i üretin. ABD ihracat raporlaması ve bölgesel gereklilikler ayrıca incelenmeli. [Apple karar ve yükleme akışı](https://developer.apple.com/help/app-store-connect/manage-app-information/determine-and-upload-app-encryption-documentation/).

Dışarıya verilebilecek İngilizce işlev özeti aynı dizindeki `Encryption_Overview_EN.txt` dosyasındadır. Sertifika veya izin numarası üretilmedi.
