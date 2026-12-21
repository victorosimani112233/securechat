// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Turkish (`tr`).
class AppLocalizationsTr extends AppLocalizations {
  AppLocalizationsTr([String locale = 'tr']) : super(locale);

  @override
  String get news_title => 'Bu sürümdeki yenilikler';

  @override
  String get news_done => 'Devam et';

  @override
  String get news_calls => 'Görüntülü arama araçları';

  @override
  String get news_calls_body =>
      'Arka planı bulanıklaştırma, ekran paylaşımı ve küçük pencere seçenekleri artık aynı menüde.';

  @override
  String get news_photos => 'Fotoğraf düzenleme';

  @override
  String get news_photos_body =>
      'Fotoğrafları göndermeden önce kırpabilir, üzerine çizim veya metin ekleyebilir ve kaliteyi seçebilirsiniz.';

  @override
  String get news_groups => 'Grup etkinlikleri';

  @override
  String get news_groups_body =>
      'Etkinlik oluşturabilir, katılım durumunu görebilir ve QR koduyla gruba davet gönderebilirsiniz.';

  @override
  String get news_privacy => 'Sohbet gizliliği';

  @override
  String get news_privacy_body =>
      'Her sohbet için ayrı parola belirleyebilir ve tek izlemelik video gönderebilirsiniz.';

  @override
  String get news_notes => 'Notlar ve hatırlatıcılar';

  @override
  String get news_notes_body =>
      'Kendinize mesaj gönderebilir veya bir mesaja basılı tutarak hatırlatıcı kurabilirsiniz.';

  @override
  String get personal_notes => 'Kendime mesaj';

  @override
  String get jump_date => 'Tarihe git';

  @override
  String get no_messages_date => 'Bu tarihte mesaj yok';

  @override
  String get search_filters => 'Arama filtreleri';

  @override
  String get filter_person => 'Gönderen';

  @override
  String get filter_direct => 'Birebir';

  @override
  String get remind_me => 'Bana hatırlat';

  @override
  String get reminder_body => 'Kaydettiğin mesajı kontrol et';

  @override
  String get reminder_done => 'Hatırlatıcı kuruldu';

  @override
  String get reminder_failed =>
      'Hatırlatıcı kurulamadı. Bildirim iznini ve saati kontrol et.';

  @override
  String get photo_quality => 'Fotoğraf kalitesi';

  @override
  String get photo_original => 'Orijinal boyut';

  @override
  String get photo_standard => 'Standart';

  @override
  String get edit_photo => 'Fotoğrafı düzenle';

  @override
  String get photo_crop => 'Kırp';

  @override
  String get photo_draw => 'Çiz';

  @override
  String get photo_text => 'Yazı ekle';

  @override
  String get photo_error => 'Fotoğraf hazırlanamadı';

  @override
  String get photo_privacy => 'Konum bilgisi kaldırılır';

  @override
  String get poll_end => 'Anketi sonlandır';

  @override
  String get poll_ended => 'Anket sona erdi';

  @override
  String get poll_deadline => 'Bitiş zamanı';

  @override
  String get group_event => 'Grup etkinliği';

  @override
  String get event_start => 'Etkinlik tarihi';

  @override
  String get event_yes => 'Katılıyorum';

  @override
  String get event_no => 'Katılmıyorum';

  @override
  String get event_maybe => 'Belki';

  @override
  String get group_link => 'Grup daveti ve QR kodu';

  @override
  String get join_link => 'Davet bağlantısıyla katıl';

  @override
  String get invite_invalid => 'Davet geçersiz veya süresi doldu';

  @override
  String get invite_request => 'Katılma isteği gönder';

  @override
  String get invite_review => 'Katılım isteğini onayla';

  @override
  String get invite_info => 'Bağlantı 24 saat geçerli. Yönetici onayı gerekir.';

  @override
  String get screen_share => 'Ekran paylaş';

  @override
  String get stop_screen => 'Paylaşımı durdur';

  @override
  String get pip_mode => 'Küçük pencere';

  @override
  String get call_blur_short => 'Bulanıklık';

  @override
  String get call_blur => 'Arka planı bulanıklaştır';

  @override
  String get data_saver => 'Düşük veri tüketimi';

  @override
  String get noise_filter => 'Gürültü engelleme';

  @override
  String get ask_video => 'Görüntülü görüşmeye geç';

  @override
  String get video_consent =>
      'Kameranı açıp görüntülü görüşmeye geçmek istiyor musun?';

  @override
  String get video_pending => 'Yanıt bekleniyor';

  @override
  String get feature_failed => 'İşlem tamamlanamadı';

  @override
  String get change_chat_password => 'Sohbet parolasını değiştir';

  @override
  String get hide_keyboard => 'Klavyeyi kapat';

  @override
  String get calls_filter_video => 'Görüntülü';

  @override
  String get calls_filter_empty => 'Bu filtrede arama yok';

  @override
  String get group_added_notification => 'Bir gruba eklendiniz.';

  @override
  String get group_create_failed =>
      'Grup oluşturulamadı. Bağlantınızı kontrol edip tekrar deneyin.';

  @override
  String get group_call_active_voice => 'Devam eden sesli arama';

  @override
  String get group_call_active_video => 'Devam eden görüntülü arama';

  @override
  String get group_call_join => 'Katıl';

  @override
  String get group_call_return => 'Aramaya dön';

  @override
  String get group_call_join_failed =>
      'Arama artık aktif değil veya katılım sağlanamadı.';

  @override
  String get identity_review_title => 'Kimliği doğrula';

  @override
  String get identity_review_warning =>
      'Kimlik değişikliği hesap kurtarma, yeni bir cihaz veya saldırı anlamına gelebilir. Onaylamadan önce güncel SHA-256 parmak izini bu kişiyle yüz yüze veya güvenilir, bağımsız bir kanal üzerinden karşılaştırın. Bu sohbetteki bir mesaja güvenmeyin. Karşınızdaki kişi de sizin parmak izinizi kendi cihazında karşılaştırabilir.';

  @override
  String get identity_review_previous =>
      'Önceden güvenilen parmak izi (SHA-256)';

  @override
  String get identity_review_current =>
      'Karşı tarafın güncel parmak izi (SHA-256)';

  @override
  String get identity_review_local => 'Sizin parmak iziniz (SHA-256)';

  @override
  String get identity_review_no_previous => 'Önceden güvenilen bir kimlik yok';

  @override
  String get identity_review_unchanged =>
      'Güncel kimlik, kayıtlı kimlikle eşleşiyor.';

  @override
  String get identity_review_confirm =>
      'Bu parmak izini güvenilir, bağımsız bir kanal üzerinden karşılaştırdım.';

  @override
  String get identity_review_approve => 'Bu kimliği onayla';

  @override
  String get identity_review_approved =>
      'Kimlik onaylandı. Sohbete dönebilirsiniz.';

  @override
  String get identity_review_stale =>
      'İnceleme sırasında kimlik değişti. Yeniden yükleyip tekrar doğrulayın.';

  @override
  String get identity_review_failed =>
      'Kimlik doğrulanamadı. Yeni bir kimlik onaylanmadı.';

  @override
  String get identity_review_retry => 'Kimliği yeniden yükle';

  @override
  String get recovery_error_expired =>
      'Bu doğrulamanın süresi doldu. Yeni kod isteyin veya yeni doğrulama başlatın.';

  @override
  String get recovery_error_trusted_device =>
      'Kurtarma e-postası eklemek için güvenilir, oturumu açık cihazınız gerekir. Yeniden denemeden önce oturumunuzu kontrol edin.';

  @override
  String get recovery_error_signed_in =>
      'Bu cihazda zaten oturum açık. Yeni doğrulama başlatmak yerine hesabınıza dönün.';

  @override
  String get recovery_restart => 'Yeni doğrulama başlat';

  @override
  String get recovery_restart_warning =>
      'Önceki giriş şifreleme kimliğinizi değiştirmiş ve eski oturumları iptal etmiş olabilir. Yalnızca yeniden deneme tamamlanamıyorsa baştan başlayın. Yeni e-posta kodu ve açık kimlik onayı gerekecektir. Önceki giriş doğrulanmışsa o girişin kimliği korunur.';

  @override
  String get recovery_login_title => 'Mevcut hesaba giriş yap';

  @override
  String get session_expired_title => 'Oturumun sona erdi';

  @override
  String get session_expired_body =>
      'Mesajların bu cihazda duruyor. Devam etmek için aynı hesapla yeniden giriş yap.';

  @override
  String get session_expired_start_over => 'Farklı hesapla başla';

  @override
  String get session_expired_start_over_title =>
      'Eski hesap bu cihazdan silinsin mi?';

  @override
  String get session_expired_start_over_body =>
      'Yeni hesap açmak için bu cihazdaki eski hesabın mesajları, medyası ve anahtarları silinir. Eski hesaba kurtarma e-postasıyla girebiliyorsan önce onu dene; giremiyorsan bu veriler geri gelmez.';

  @override
  String get session_expired_start_over_confirm => 'Sil ve devam et';

  @override
  String get registration_device_has_account =>
      'Bu cihazda hâlâ eski bir hesap kayıtlı, bu yüzden yeni hesap açılamadı. O hesaba yeniden giriş yap ya da \"Farklı hesapla başla\" ile eski hesabı bu cihazdan kaldır.';

  @override
  String get recovery_email_title => 'Kurtarma e-postası';

  @override
  String get recovery_email_settings =>
      'Bu oturum açık cihazda hesap kurtarmayı yönetin.';

  @override
  String get recovery_login_description =>
      'Hesabına kurtarma adresi olarak eklediğin e-postayı gir. Hesap açarken \"hesap kurtarma için de kullan\" kutusu işaretliyse bu, kayıt e-postandır. Kod yalnız bu adrese gelir.';

  @override
  String get recovery_enrollment_description =>
      'Bu güvenilir, oturum açık cihazdan kurtarma e-postanızı doğrulayın. Yalnızca ilk adres bağlanabilir; adres burada görüntülenemez veya değiştirilemez.';

  @override
  String get recovery_request_sent =>
      'Bu e-posta bir hesaba kurtarma adresi olarak bağlıysa altı haneli bir kod gönderildi. Birkaç dakikada gelmezse spam klasörüne bak. Yine yoksa bu e-posta büyük ihtimalle hiçbir hesaba kurtarma adresi olarak bağlı değil; kurtarma e-postası hesap açarken ya da Ayarlar bölümünden eklenir.';

  @override
  String get recovery_send_code => 'Kod gönder';

  @override
  String get recovery_verify => 'Kodu doğrula';

  @override
  String get recovery_change_email => 'Başka e-posta kullan veya yeni kod iste';

  @override
  String get recovery_checking => 'Kurtarma durumu kontrol ediliyor…';

  @override
  String get recovery_retry => 'Yeniden dene';

  @override
  String get recovery_email_bound =>
      'Bu hesap için bir kurtarma e-postası doğrulanmış. Adres gösterilmez ve burada değiştirilemez.';

  @override
  String get recovery_approval_title => 'Hesaba girişi onayla';

  @override
  String get recovery_identity_warning =>
      'Bu giriş, hesabınız için yeni bir şifreleme kimliği oluşturur. Güvenlik numaranız değişir. Kişileriniz numarayı yeniden doğrulamalıdır.';

  @override
  String get recovery_sessions_warning =>
      'Önceki hesap oturumları iptal edilecek.';

  @override
  String get recovery_history_warning =>
      'Hesap kurtarma mesajları geri getirmez. Sohbet geçmişi yalnızca mevcut bir yedekten geri yüklenebilir.';

  @override
  String get recovery_identity_accept =>
      'Yeni şifreleme kimliğini ve önceki oturumların iptalini onaylıyorum.';

  @override
  String get recovery_login_accept =>
      'Bu girişi ve önceki oturumların iptalini onaylıyorum.';

  @override
  String get recovery_complete => 'Onayla ve giriş yap';

  @override
  String get recovery_pending_description =>
      'Daha önce onaylanan giriş tamamlanıyor. Yeniden denemek, başka bir kimlik oluşturmadan aynı girişi sürdürür.';

  @override
  String get recovery_resume_unavailable =>
      'Bekleyen giriş sürdürülemedi. Bu cihazın verilerini koruyun ve yeniden deneyin veya destek ile iletişime geçin.';

  @override
  String get recovery_error_rate_limit =>
      'Çok fazla deneme yapıldı. Yeniden denemeden önce bekleyin.';

  @override
  String get recovery_error_rejected =>
      'Kurtarma doğrulanamadı. Bilgilerinizi kontrol edin veya yeni kod isteyin.';

  @override
  String get recovery_error_generic =>
      'Kurtarma tamamlanamadı. Lütfen yeniden deneyin.';

  @override
  String get recovery_registration_existing =>
      'Bu telefon numarasıyla zaten bir hesap var. O hesaba \"Mevcut hesaba giriş yap\" bölümünden, hesabın kurtarma e-postasıyla girebilirsin. Yeni hesap için farklı bir numara kullan.';

  @override
  String get auth_login_unavailable =>
      'Mevcut hesaba kayıt yoluyla erişilemez. Mevcut hesaba giriş henüz kullanılamıyor. Oturumunuzun açık olduğu cihazı koruyun ve yöneticinizle iletişime geçin.';

  @override
  String get auth_setup_failed =>
      'Hesap kurulumu tamamlanamadı. Tekrar kayıt olmadan önce yöneticinizle iletişime geçin. Yeni deneme için yeni bir e-posta kodu gerekir.';

  @override
  String get auth_bind_recovery_email =>
      'Bu e-postayı hesap kurtarma için de kullan';

  @override
  String get auth_bind_recovery_email_hint =>
      'Bu telefonda oturumun düşerse bu adrese gelen kodla hesabına geri girebilirsin.';

  @override
  String notification_private_summary(int messageCount, int chatCount) {
    return '$chatCount sohbetten $messageCount yeni mesaj';
  }

  @override
  String get app_name => 'ELÇİM';

  @override
  String get group_info => 'Grup Bilgileri';

  @override
  String get group_settings => 'Grup Ayarları';

  @override
  String get add_member => 'Üye Ekle';

  @override
  String members_count(num arg1) {
    return 'Üyeler ($arg1)';
  }

  @override
  String get loading => 'Yükleniyor…';

  @override
  String get admin => 'Admin';

  @override
  String get you => 'Sen';

  @override
  String get remove_member => 'Üyeyi Çıkar';

  @override
  String get remove_from_group => 'Gruptan Çıkar';

  @override
  String get edit_group_name => 'Grup Adını Düzenle';

  @override
  String get group_name => 'Grup Adı';

  @override
  String get save => 'Kaydet';

  @override
  String get cancel => 'İptal';

  @override
  String get add_new_member => 'Yeni Üye Ekle';

  @override
  String get user_id => 'Kullanıcı ID';

  @override
  String get add => 'Ekle';

  @override
  String get remove_member_confirm => 'Üyeyi Çıkar';

  @override
  String remove_member_message(String arg1) {
    return '$arg1 kullanıcısını gruptan çıkarmak istediğinizden emin misiniz?';
  }

  @override
  String get remove => 'Çıkar';

  @override
  String get view_info => 'Bilgileri Gör';

  @override
  String get onboarding_subtitle => 'Güvenli mesajlaşma';

  @override
  String get onboarding_e2ee_notice =>
      'Mesajlarınız uçtan uca şifrelenir. Kimse okuyamaz.';

  @override
  String get register_title => 'Kayıt Ol';

  @override
  String get register_subtitle => 'Bilgilerinizi girerek başlayabilirsiniz.';

  @override
  String get register_name_label => 'Adınız';

  @override
  String get register_name_placeholder => 'Örneğin: Ahmet Yılmaz';

  @override
  String get register_country_code_label => 'Kod';

  @override
  String get register_phone_label => 'Telefon Numarası';

  @override
  String get register_phone_placeholder => '5XX XXX XX XX';

  @override
  String get register_start => 'Başla';

  @override
  String get contacts_permission_title => 'Rehber Erişimi Gerekli';

  @override
  String get contacts_permission_body =>
      'Rehber erişimi uygulamanın temel işlevleri için gereklidir. Kişilerinizi bulabilmek ve güvenli mesajlaşma başlatabilmek için lütfen rehber erişim iznini verin.';

  @override
  String get action_retry => 'Tekrar Dene';

  @override
  String get validation_name_empty => 'Adınızı giriniz';

  @override
  String validation_name_too_short(num arg1) {
    return 'En az $arg1 karakter';
  }

  @override
  String validation_name_too_long(num arg1) {
    return 'En fazla $arg1 karakter';
  }

  @override
  String get validation_name_invalid_chars =>
      'Yalnızca harf, boşluk, tire ve kesme işareti';

  @override
  String get validation_country_code_empty => 'Ülke kodu boş';

  @override
  String get validation_country_code_missing_plus => '+ ile başlamalı';

  @override
  String get validation_country_code_non_digit => 'Yalnızca rakam';

  @override
  String get validation_country_code_too_short => 'En az 1 hane';

  @override
  String get validation_country_code_too_long => 'En fazla 4 hane';

  @override
  String get validation_phone_empty => 'Telefon numaranızı giriniz';

  @override
  String get validation_phone_too_short => '10 hane gerekli';

  @override
  String get validation_phone_too_long => 'Sadece 10 hane';

  @override
  String get validation_phone_non_digit => 'Yalnızca rakam';

  @override
  String get otp_title => 'Doğrulama';

  @override
  String get otp_section_title => 'Doğrulama Kodu';

  @override
  String otp_description(String arg1) {
    return '$arg1 numarasına gönderilen\\n6 haneli doğrulama kodunu girin';
  }

  @override
  String get otp_incomplete_error => 'Lütfen 6 haneli kodu tamamen girin';

  @override
  String get otp_resend => 'Kodu Tekrar Gönder';

  @override
  String otp_resend_countdown(num arg1) {
    return 'Kodu tekrar gönder: ${arg1}s';
  }

  @override
  String get otp_verify => 'Doğrula';

  @override
  String get backup_prompt_title => 'Mevcut bir yedeğiniz var mı?';

  @override
  String get backup_prompt_body =>
      'Daha önce şifreli bir yedek oluşturduysanız, sohbetlerinizi geri yükleyebilirsiniz.';

  @override
  String get backup_prompt_yes => 'Evet, yedeği geri yükle';

  @override
  String get backup_prompt_no => 'Hayır, yeni başla';

  @override
  String get nav_back => 'Geri';

  @override
  String get email_otp_title => 'E-posta Doğrulama';

  @override
  String get email_otp_step_email => 'E-posta Adresiniz';

  @override
  String get email_otp_step_code => 'Doğrulama Kodu';

  @override
  String get email_otp_description_email =>
      'Hesabınızı doğrulamak için e-posta adresinizi girin. Kodu e-postanıza göndereceğiz.';

  @override
  String email_otp_description_code(String arg1) {
    return '$arg1 adresine gönderilen 6 haneli kodu girin.';
  }

  @override
  String get email_otp_email_label => 'E-posta';

  @override
  String get email_otp_code_label => '6 Haneli Kod';

  @override
  String get email_otp_send => 'Kod Gönder';

  @override
  String get email_otp_change_email => 'Farklı e-posta kullan';

  @override
  String get email_otp_dev_skip => 'Geliştirme Modu — Atla';

  @override
  String get email_otp_invalid_email => 'Geçerli bir e-posta girin';

  @override
  String get email_otp_sent => 'Kod e-postanıza gönderildi';

  @override
  String get email_otp_smtp_disabled =>
      'Sunucuda e-posta servisi yapılandırılmamış. Lütfen yöneticiyle iletişime geçin veya geliştirme modunda Atla butonunu kullanın.';

  @override
  String get email_otp_rate_limited =>
      'Çok fazla deneme. Lütfen birkaç dakika bekleyin.';

  @override
  String email_otp_send_error(String arg1) {
    return 'Kod gönderilemedi: $arg1';
  }

  @override
  String get email_otp_verify_failed => 'Kod hatalı veya süresi dolmuş';

  @override
  String get email_otp_incomplete => '6 haneli kodu eksiksiz girin';

  @override
  String get create_group_title => 'Yeni Grup';

  @override
  String get create_group_action => 'Oluştur';

  @override
  String create_group_selected_members(num arg1) {
    return 'Seçili Üyeler ($arg1)';
  }

  @override
  String get create_group_add_by_phone => 'Numara ile Ekle';

  @override
  String get create_group_user_not_found => 'Kullanıcı Bulunamadı';

  @override
  String get create_group_send_invite => 'Davet Gönder';

  @override
  String get create_group_close => 'Kapat';

  @override
  String get create_group_registered_contacts => 'Kayıtlı Kişiler';

  @override
  String get create_group_search_placeholder => 'Kişi ara…';

  @override
  String get invite_chooser_title => 'Davet gönder';

  @override
  String get cd_remove => 'Çıkar';

  @override
  String get cd_search => 'Ara';

  @override
  String get cd_clear => 'Temizle';

  @override
  String get cd_add => 'Ekle';

  @override
  String get cd_more => 'Daha Fazla';

  @override
  String get cd_connection_status => 'Bağlantı durumu';

  @override
  String get cd_new_chat_action => 'Sohbet başlat';

  @override
  String get cd_member_actions => 'Üye İşlemleri';

  @override
  String get network_error_title => 'Bağlantı Hatası';

  @override
  String get contacts_grant_permission => 'Rehber Erişimi Ver';

  @override
  String get contacts_invite_short => 'Davet Et';

  @override
  String contacts_on_elcim_section(int count) {
    return 'ELÇİM\'de ($count)';
  }

  @override
  String contacts_invite_section(int count) {
    return 'ELÇİM\'e davet et ($count)';
  }

  @override
  String get contacts_invite_section_body =>
      'Bu kişiler henüz ELÇİM kullanmıyor. Davet mesajını kendi SMS uygulamandan ya da istediğin bir uygulamadan gönderirsin; numaralar sunucuya gönderilmez.';

  @override
  String get contacts_invite_friends => 'Arkadaşlarını davet et';

  @override
  String get invite_via_sms => 'SMS ile gönder';

  @override
  String get invite_via_share => 'Başka bir uygulamayla paylaş';

  @override
  String invite_message(String link) {
    return 'Merhaba! ELÇİM\'de uçtan uca şifreli mesajlaşalım ve görüşelim. Uygulamayı buradan indirebilirsin: $link';
  }

  @override
  String get invite_copied => 'Davet mesajı panoya kopyalandı.';

  @override
  String get contacts_number_not_on_elcim =>
      'Bu numara ELÇİM\'de kayıtlı değil.';

  @override
  String get settings_title => 'Ayarlar';

  @override
  String get settings_nuke_dialog_title => 'Tüm Sohbetleri Sil';

  @override
  String get settings_nuke_dialog_body =>
      'Tüm sohbetler ve mesajlar kalıcı olarak silinecektir. Bu işlem geri alınamaz.';

  @override
  String get settings_nuke_confirm => 'Sil';

  @override
  String get settings_nuke_backup_first => 'Önce Yedekleme Yap';

  @override
  String get settings_nuke_all_data_warning =>
      'Tüm mesajlarınız, kişileriniz ve ayarlarınız silinecek.';

  @override
  String get settings_nuke_type_to_confirm =>
      'Onaylamak için \\\"SİL\\\" yazın:';

  @override
  String get settings_nuke_type_placeholder => 'SİL';

  @override
  String get settings_chat_theme => 'Sohbet Teması';

  @override
  String get settings_language => 'Dil';

  @override
  String get settings_backdrop => 'Arka Plan';

  @override
  String get backdrop_drifting => 'Hareketli desen';

  @override
  String get backdrop_still => 'Sabit desen';

  @override
  String get backdrop_plain => 'Düz';

  @override
  String get settings_fullscreen => 'Tam Ekran Modu';

  @override
  String get settings_show_message_preview => 'Mesaj içeriğini göster';

  @override
  String get settings_notification_sound => 'Bildirim Sesi';

  @override
  String get settings_incoming_call_screen => 'Gelen arama ekranı';

  @override
  String get settings_missed_call => 'Aramaları kaçırma';

  @override
  String get settings_battery_optimization => 'Pil optimizasyonu';

  @override
  String get settings_scheduled_messages => 'Planlı Mesajlar';

  @override
  String get settings_manage_scheduled => 'Planlı Mesajları Yönet';

  @override
  String get settings_manage_scheduled_desc =>
      'Mevcut planlı mesajları görüntüle ve düzenle';

  @override
  String get settings_e2ee => 'Uçtan uca şifreleme';

  @override
  String get settings_e2ee_desc => 'Mesajlarınız uçtan uca şifrelenir';

  @override
  String get settings_last_seen => 'Son görülme zamanı';

  @override
  String get settings_message_storage => 'Mesaj Depolama Politikası';

  @override
  String get settings_message_storage_desc =>
      'Mesajlar yalnızca bu cihazda saklanır';

  @override
  String get settings_backup => 'Yedekleme';

  @override
  String get settings_backup_desc =>
      'Sohbetleri şifreli olarak yedekle veya geri yükle';

  @override
  String get settings_storage_usage => 'Depolama';

  @override
  String get create_group_and_add => 'Grubu kur ve Kişileri Ekle';

  @override
  String get recipient_action_failed =>
      'İşlem tamamlanamadı. Lütfen tekrar deneyin.';

  @override
  String group_members_skipped(String names) {
    return '$names gruba eklenemedi: bu kişiyle şifreli bağlantı kurulamadı. Kişi ELÇİM\'i açtıktan sonra grup bilgilerinden tekrar ekleyebilirsiniz.';
  }

  @override
  String get group_members_unreachable =>
      'Seçilen kişilerin hiçbiriyle şifreli bağlantı kurulamadı. Kişilerin ELÇİM\'i güncel sürümle açmış olması gerekiyor.';

  @override
  String get settings_share_online => 'Çevrimiçi bilgimi paylaş';

  @override
  String get settings_read_receipts => 'Okundu bilgisi';

  @override
  String get settings_read_receipts_desc =>
      'Kapalıyken okundu bilgisi gönderilmez ve başkalarının okundu bilgisini göremezsiniz.';

  @override
  String get message_show_more => 'Daha fazlasını gör';

  @override
  String get message_show_less => 'Daha az göster';

  @override
  String get chat_info_note_label => 'Not';

  @override
  String get chat_info_search_placeholder => 'Mesajlarda ara…';

  @override
  String get conv_new_chat => 'Yeni Sohbet';

  @override
  String get conv_new_group => 'Yeni Grup';

  @override
  String get conv_bulk_message => 'Toplu Mesaj';

  @override
  String get conv_scheduled_messages => 'Planlı Mesajlar';

  @override
  String get conv_filter_all => 'Tümü';

  @override
  String get conv_filter_unread => 'Okunmamış';

  @override
  String get conv_filter_groups => 'Gruplar';

  @override
  String get conv_filter_favorites => 'Favoriler';

  @override
  String get conv_archive => 'Arşivle';

  @override
  String get conv_delete => 'Sil';

  @override
  String get conv_info => 'Bilgi';

  @override
  String get conv_delete_chat => 'Sohbeti Sil';

  @override
  String get group_view_profile => 'Profili Görüntüle';

  @override
  String get group_leave => 'Gruptan Çık';

  @override
  String get group_not_member => 'Artık bu grubun üyesi değilsiniz.';

  @override
  String get group_leave_failed =>
      'Ayrılma bildirimi gönderilemedi. Bağlantınızı kontrol edip tekrar deneyin.';

  @override
  String get chat_search_in_chat => 'Sohbette Ara';

  @override
  String get chat_export => 'Sohbeti Dışa Aktar';

  @override
  String get action_close => 'Kapat';

  @override
  String get chat_custom_duration => 'Özel Süre';

  @override
  String get msg_action_reply => 'Yanıtla';

  @override
  String get msg_action_copy => 'Kopyala';

  @override
  String get message_copied => 'Mesaj kopyalandı.';

  @override
  String get msg_action_edit => 'Düzenle';

  @override
  String get msg_action_edit_history => 'Düzenleme Geçmişi';

  @override
  String get msg_action_info => 'Bilgi';

  @override
  String get msg_action_forward => 'İlet';

  @override
  String get msg_action_delete_for_me => 'Benden Sil';

  @override
  String get msg_delete_title => 'Mesajı sil';

  @override
  String get msg_delete_cancel => 'Vazgeç';

  @override
  String get msg_edit_title => 'Mesajı Düzenle';

  @override
  String get sched_title => 'Planlı Mesajlar';

  @override
  String get sched_delete_title => 'Planlı Mesajı Sil';

  @override
  String get sched_delete_body => 'Bu planlı mesaj kalıcı olarak silinecektir.';

  @override
  String get sched_tab_create => 'Oluştur';

  @override
  String get sched_tab_existing => 'Planlar';

  @override
  String get sched_message_placeholder => 'Mesajınızı yazın…';

  @override
  String get sched_action_edit => 'Düzenle';

  @override
  String get sched_action_delete => 'Sil';

  @override
  String get sched_pick_time => 'Saat Seçin';

  @override
  String get sched_pick_day => 'Gün Seçimi';

  @override
  String get sched_pick_recipient => 'Alıcı Seç';

  @override
  String get action_ok => 'Tamam';

  @override
  String get conversations_title => 'Sohbetler';

  @override
  String get conversations_search => 'Sohbetlerde ara';

  @override
  String get nav_chats => 'Sohbet';

  @override
  String get nav_calls => 'Arama';

  @override
  String get nav_contacts => 'Rehber';

  @override
  String get chat_e2ee => 'Uçtan uca şifreli';

  @override
  String get archive_remove => 'Arşivden çıkar';

  @override
  String get profile_photo_change => 'Profil fotoğrafını değiştir';

  @override
  String get settings_watermark_desc => 'Elçim filigranını göster';

  @override
  String get settings_scheduled_enabled_desc =>
      'Arka plan gönderimlerini etkinleştir';

  @override
  String get settings_local_data_desc => 'Mesajlar, kişiler, medya ve ayarlar';

  @override
  String get settings_account_data_desc =>
      'Sunucu hesabı ve bu cihazdaki tüm veriler';

  @override
  String get settings_logout => 'Çıkış yap';

  @override
  String get settings_notification_preview_desc =>
      'Kilit ekranı bildirim önizlemesi';

  @override
  String get settings_default_notification_sound => 'Varsayılan bildirim sesi';

  @override
  String get settings_silent => 'Sessiz';

  @override
  String get sound_system => 'Cihaz varsayılanı';

  @override
  String get sound_chime => 'Çınlama';

  @override
  String get sound_bell => 'Çan';

  @override
  String get sound_tap => 'Dokunuş';

  @override
  String get sound_warm => 'Sıcak';

  @override
  String get sound_soft => 'Yumuşak';

  @override
  String get sound_melody => 'Ezgi';

  @override
  String get sound_flow => 'Akış';

  @override
  String get sound_sparkle => 'Parıltı';

  @override
  String get sound_beep => 'Bip';

  @override
  String get sound_ding => 'Ding';

  @override
  String get sound_preview => 'Sesi dinle';

  @override
  String get sound_inherit => 'Uygulama ayarını kullan';

  @override
  String get sound_system_picker => 'Cihazdaki diğer sesler';

  @override
  String get sound_system_picker_desc =>
      'Sistem ayarlarından herhangi bir sesi seçin';

  @override
  String get settings_share_last_seen => 'Son görülmeyi paylaş';

  @override
  String get settings_system_call_history =>
      'Telefon’un Son Aramalar listesinde göster';

  @override
  String get settings_system_call_history_desc =>
      'Bu cihazdaki yeni ELÇİM aramalarını Telefon uygulamasının geçmişine ekler.';

  @override
  String get settings_share_phone_number => 'Telefon numaramı paylaş';

  @override
  String get settings_share_phone_number_desc =>
      'Yalnızca birebir mesaj gönderdiğim kişilerle, uçtan uca şifreli. Önceden paylaşılan numara geri alınamaz.';

  @override
  String get settings_screen_protection => 'Ekran koruması etkin';

  @override
  String get camera => 'Kamera';

  @override
  String get gallery => 'Galeri';

  @override
  String get profile_photo_remove => 'Fotoğrafı kaldır';

  @override
  String get settings_delete_local_data => 'Tüm yerel verileri sil';

  @override
  String get settings_delete_account => 'Hesabı kalıcı olarak sil';

  @override
  String get settings_delete_account_body =>
      'Sunucu hesabınız ve bu cihazdaki tüm veriler silinecek. Bu işlem geri alınamaz.';

  @override
  String get theme_system => 'Sistem';

  @override
  String get theme_light => 'Açık';

  @override
  String get theme_dark => 'Koyu';

  @override
  String get settings_content_hidden => 'Mesaj içeriği gizli';

  @override
  String get settings_content_visible => 'İçerik görünür';

  @override
  String get settings_block_identity_changes => 'Kimlik değişiminde onay iste';

  @override
  String get settings_block_identity_changes_desc =>
      'Açık: bir kişinin güvenlik numarası değiştiğinde sohbet, sen yeni kimliği doğrulayana kadar durur. Kapalı: yalnız parmak izini bizzat doğruladığın kişilerde durur; diğerlerinde sohbet devam eder ve değişiklik sohbette uyarı olarak görünür.';

  @override
  String get settings_guide => 'Ayarlar rehberi';

  @override
  String get settings_guide_summary =>
      'Gizlilik, ses, aramalar ve hesap kurtarma ayarlarını keşfet.';

  @override
  String get guide_privacy =>
      'Birebir mesaj gönderdiğin kişilerin telefon numaranı görüp göremeyeceğini buradan seçebilirsin. Kilit ekranında mesaj içeriğinin görünüp görünmeyeceğini de seçebilirsin.';

  @override
  String get guide_sounds =>
      'Bir sesi dinlemek için yanındaki oynat düğmesine, kullanmak için sesin adına dokun.';

  @override
  String get guide_calls =>
      'Telefonun kilitliyken aramalar çalmıyorsa bu ekranda cihazındaki arama ayarlarını kontrol edebilirsin. Sesli aramalar mikrofonu, görüntülü aramalar mikrofonu ve kamerayı kullanır.';

  @override
  String get guide_recovery =>
      'Hesabına yeniden giriş yapabilmek için erişebildiğin bir e-posta adresini ekle ve doğrula.';

  @override
  String get guide_backup =>
      'Sohbet geçmişini saklamak için şifreli bir yedek oluştur. Geri yüklerken yedek dosyana ve parolana ihtiyacın olacak.';

  @override
  String get guide_open_setting => 'Bu ayarı aç';

  @override
  String get guide_first_chat => 'İlk sohbetini başlat';

  @override
  String get guide_phone_sharing =>
      'Bu kişiye birebir mesaj gönderdiğinde telefon numaranı görebilir.';

  @override
  String get guide_stop_sharing => 'Numaramı paylaşmayı kapat';

  @override
  String get settings_privacy => 'Gizlilik';

  @override
  String get settings_last_seen_hidden => 'Son görülme paylaşılmıyor';

  @override
  String get settings_last_seen_shared => 'Son görülme paylaşılıyor';

  @override
  String get settings_fullscreen_ios_desc =>
      'iOS sistem alanlarını korur; kenardan kenara görünüm uygulanır';

  @override
  String get settings_fullscreen_android_desc =>
      'Android sistem çubuklarını uygulama içinde gizle';

  @override
  String get settings_auto_download => 'Otomatik indirme';

  @override
  String get settings_auto_download_desc => 'Wi-Fi ve mobil veri kuralları';

  @override
  String get settings_call_readiness => 'Arama hazırlığı';

  @override
  String get settings_call_readiness_desc =>
      'Pil, bildirim ve kilit ekranı izinleri';

  @override
  String get settings_bulk_message => 'Toplu mesaj';

  @override
  String get settings_bulk_message_desc =>
      'Birden fazla sohbete güvenli gönderim';

  @override
  String get settings_storage_desc => 'Medya ve sohbet kullanımı';

  @override
  String get settings_presence_immediate_desc =>
      'Değişiklik çevrimiçi durum protokolüne hemen iletilir';

  @override
  String get settings_screen_protection_desc =>
      'Android ekran yakalamayı engeller. iPhone’da sohbet içeriği ekran görüntülerinde gizlenir.';

  @override
  String get chat_capture_unavailable =>
      'Ekran koruması açılamadı. Sohbet içeriğini görmek için tekrar deneyin.';

  @override
  String get group_not_found => 'Grup bulunamadı.';

  @override
  String get group_admin_only => 'Sadece yöneticiler yazabilir';

  @override
  String get group_announcement_desc => 'Grubu duyuru kanalı olarak kullan';

  @override
  String get mute => 'Sessize al';

  @override
  String get chat_lock => 'Sohbet kilidi';

  @override
  String get chat_lock_desc => 'Sohbet parolasıyla erişim';

  @override
  String get chat_lock_create_title => 'Sohbet parolası belirle';

  @override
  String get chat_lock_create_body =>
      'Bu sohbet bu cihazda her açıldığında bu parola istenecek.';

  @override
  String get chat_lock_unlock_title => 'Sohbet kilidini aç';

  @override
  String chat_lock_unlock_body(String chatName) {
    return '$chatName için sohbet parolasını girin.';
  }

  @override
  String get chat_lock_unlock_action => 'Kilidi aç';

  @override
  String get chat_lock_wrong_password => 'Parola yanlış.';

  @override
  String get chat_lock_update_failed => 'Sohbet kilidi güncellenemedi.';

  @override
  String get export_history => 'Dışa aktarma geçmişi';

  @override
  String get make_admin => 'Yönetici yap';

  @override
  String get no_contacts_to_add => 'Eklenebilecek kayıtlı kişi yok.';

  @override
  String get confirmation => 'Onay';

  @override
  String get confirm => 'Onayla';

  @override
  String get background_unavailable => 'Arka plan servisi kullanılamıyor.';

  @override
  String get storage_service_unavailable => 'Depolama hizmeti kullanılamıyor.';

  @override
  String get edit_mode => 'Düzenleme modu';

  @override
  String get repeat_once => 'Tek';

  @override
  String get repeat_daily => 'Her gün';

  @override
  String get repeat_custom => 'Özel';

  @override
  String get weekdays_short => 'Pzt,Sal,Çar,Per,Cum,Cmt,Paz';

  @override
  String get schedule_days_label => 'Günler';

  @override
  String get schedule_days_empty => 'Gün seçin';

  @override
  String get delivery_time => 'Gönderim saati';

  @override
  String get message_content => 'Mesaj içeriği';

  @override
  String get recipients => 'Alıcılar';

  @override
  String get recipient_required => 'En az bir kişi veya grup seçin';

  @override
  String get schedule => 'Planla';

  @override
  String get update => 'Güncelle';

  @override
  String get no_scheduled_messages => 'Henüz planlı mesaj yok.';

  @override
  String get schedule_saved => 'Planlı mesaj kaydedildi.';

  @override
  String get form_incomplete => 'Form eksik.';

  @override
  String get over_wifi => 'Wi-Fi üzerinden';

  @override
  String get over_cellular => 'Hücresel veri üzerinden';

  @override
  String get photos => 'Fotoğraflar';

  @override
  String get videos => 'Videolar';

  @override
  String get documents => 'Belgeler';

  @override
  String cellular_limit(num arg1) {
    return 'Hücresel üst sınırı: $arg1 MB';
  }

  @override
  String get no_chats_yet => 'Henüz sohbet yok';

  @override
  String storage_summary(num arg1, num arg2, String arg3) {
    return '$arg1 mesaj · $arg2 dosya · $arg3';
  }

  @override
  String get clear_media => 'Medyayı temizle';

  @override
  String clear_media_body(String arg1) {
    return '“$arg1” sohbetindeki medya ve dosya mesajları silinecek. Metin mesajları korunur.';
  }

  @override
  String get no_exports_yet => 'Henüz dışa aktarma yapılmadı';

  @override
  String message_count(num arg1) {
    return '$arg1 mesaj';
  }

  @override
  String get entire_chat => 'Tüm sohbet';

  @override
  String get admin_only_screen => 'Bu ekran sadece grup yöneticilerine açıktır';

  @override
  String get bulk_unavailable => 'Toplu gönderim kullanılamıyor.';

  @override
  String get bulk_explainer_title => 'Herkese ayrı ayrı gider';

  @override
  String get bulk_explainer_body =>
      'Seçtiğiniz her sohbete aynı mesaj ayrı bir mesaj olarak gönderilir. Alıcılar birbirini görmez ve grup oluşturulmaz.';

  @override
  String get bulk_search_hint => 'Kişi veya grup ara';

  @override
  String bulk_selected_count(Object arg1, Object arg2) {
    return '$arg1 / $arg2 seçili';
  }

  @override
  String get bulk_no_recipients => 'Gönderilecek sohbet yok';

  @override
  String get bulk_no_results => 'Eşleşen sohbet yok';

  @override
  String get bulk_message_required => 'Önce mesajınızı yazın';

  @override
  String get select_all => 'Tümünü seç';

  @override
  String get group => 'Grup';

  @override
  String send_to_recipients(num arg1) {
    return '$arg1 alıcıya gönder';
  }

  @override
  String bulk_result(num arg1, num arg2) {
    return '$arg1 gönderildi, $arg2 başarısız.';
  }

  @override
  String get encrypted_backup => 'Şifreli Yedekleme';

  @override
  String get backup_explanation =>
      'Sohbetler, kişiler, çağrı kayıtları, planlı mesajlar ve uçtan uca şifreleme durumu parola ile korunan .elbk dosyasına kaydedilir. Oturum erişim anahtarları yedeğe eklenmez.';

  @override
  String get create_backup => 'Yeni yedek oluştur';

  @override
  String get restore_backup_file => 'Yedek dosyasını geri yükle';

  @override
  String get backups_on_device => 'Bu cihazdaki yedekler';

  @override
  String get no_local_backups => 'Henüz yerel yedek yok';

  @override
  String get backup_password => 'Yedek parolası';

  @override
  String get backup_unavailable => 'Yedekleme hizmeti kullanılamıyor.';

  @override
  String get save_encrypted_backup => 'Şifreli yedeği kaydet';

  @override
  String get backup_created => 'Yedek şifreli olarak oluşturuldu.';

  @override
  String backup_create_failed(String arg1) {
    return 'Yedek oluşturulamadı: $arg1';
  }

  @override
  String get backup_restored => 'Yedek geri yüklendi.';

  @override
  String wrong_password_attempts(num arg1) {
    return 'Parola yanlış. $arg1 deneme kaldı.';
  }

  @override
  String get backup_deleted_after_attempts =>
      'Beş yanlış deneme sonrası yedek dosyası silindi.';

  @override
  String get backup_delete_failed_after_attempts =>
      'Deneme sınırı doldu; dosya platform tarafından silinemedi.';

  @override
  String get password => 'Parola';

  @override
  String get password_min_length => 'En az 8 karakter';

  @override
  String get password_repeat => 'Parola tekrar';

  @override
  String get password_too_short => 'Parola en az 8 karakter olmalı.';

  @override
  String get password_mismatch => 'Parolalar eşleşmiyor.';

  @override
  String get restore => 'Geri yükle';

  @override
  String get no_call_history => 'Henüz arama kaydı yok.';

  @override
  String get video_call => 'Görüntülü ara';

  @override
  String get voice_call => 'Sesli ara';

  @override
  String get outgoing => 'Giden';

  @override
  String get incoming => 'Gelen';

  @override
  String get video => 'görüntülü';

  @override
  String get voice => 'sesli';

  @override
  String get missed => 'Cevapsız';

  @override
  String get rejected => 'Reddedildi';

  @override
  String get busy => 'Meşgul';

  @override
  String get failed => 'Başarısız';

  @override
  String call_description(String arg1, String arg2, String arg3) {
    return '$arg1 $arg2 arama$arg3';
  }

  @override
  String get recheck_status => 'Durumu yeniden denetle';

  @override
  String get calls_ready => 'Aramalar için hazırsınız';

  @override
  String get calls_readiness_missing =>
      'Aramaların gecikmemesi için eksikleri tamamlayın';

  @override
  String get battery_optimization_desc =>
      'Data-only push ve arka plan işlerinin Doze gecikmesini azaltır';

  @override
  String get fullscreen_call_notification => 'Tam ekran arama bildirimi';

  @override
  String get fullscreen_call_notification_desc =>
      'Android 14+ kilit ekranı arama görünümü';

  @override
  String get notification_permission => 'Bildirim izni';

  @override
  String get notification_permission_desc =>
      'Mesaj ve gelen arama bildirimleri';

  @override
  String get ios_call_readiness_note =>
      'iOS’ta pil optimizasyonu ve tam ekran intent uygulama tarafından değiştirilemez. Gelen çağrı uyandırması APNs/CallKit ve sistem politikalarına bağlıdır.';

  @override
  String get secure_communication => 'Güvenli Haberleşme';

  @override
  String get onboarding_private_subtitle =>
      'Mesajlarınız yalnızca sizin aranızda';

  @override
  String get onboarding_private_body =>
      'Her mesaj cihazınızda şifrelenir; sunucu içeriği göremez.';

  @override
  String get onboarding_direct_call => 'Doğrudan arama';

  @override
  String get onboarding_webrtc_subtitle => 'Sesli ve görüntülü WebRTC';

  @override
  String get onboarding_webrtc_body =>
      'Bire bir aramalar ve 8 kişiye kadar grup aramaları cihazlar arasında doğrudan kurulur.';

  @override
  String get onboarding_privacy_control => 'Tam gizlilik kontrolü';

  @override
  String get onboarding_you_decide => 'Siz karar verirsiniz';

  @override
  String get onboarding_privacy_body =>
      'Tek gösterim, süreli mesaj, ekran koruması ve grup export politikası.';

  @override
  String get skip => 'Atla';

  @override
  String get lets_start => 'Başlayalım';

  @override
  String get continue_action => 'Devam et';

  @override
  String get notifications => 'Bildirimler';

  @override
  String get notifications_permission_reason => 'Yeni mesaj ve aramalar için.';

  @override
  String get contacts_permission_reason =>
      'Kişileri yalnızca hash ile keşfetmek için.';

  @override
  String get microphone => 'Mikrofon';

  @override
  String get microphone_permission_reason =>
      'Sesli ve görüntülü aramalar için.';

  @override
  String get camera_permission_reason => 'Görüntülü aramalar için.';

  @override
  String get permissions_required => 'Birkaç izin gerekiyor';

  @override
  String get permissions_intro =>
      'İstediklerinizi şimdi verebilir, kalanlarını daha sonra ayarlardan açabilirsiniz.';

  @override
  String get grant_permission => 'İzin ver';

  @override
  String get permission_granted => 'İzin verildi';

  @override
  String get chat_not_found => 'Sohbet bulunamadı.';

  @override
  String get contact_info => 'Kişi Bilgileri';

  @override
  String get starred_messages => 'Yıldızlı Mesajlar';

  @override
  String get media => 'Medya';

  @override
  String get disappearing_messages => 'Süreli mesajlar';

  @override
  String disappearing_timer_enabled_by_you(String duration) {
    return 'Süreli mesajları $duration olarak ayarladınız.';
  }

  @override
  String get disappearing_timer_disabled_by_you =>
      'Süreli mesajları kapattınız.';

  @override
  String disappearing_timer_enabled_by_peer(String sender, String duration) {
    return '$sender, süreli mesajları $duration olarak ayarladı.';
  }

  @override
  String disappearing_timer_disabled_by_peer(String sender) {
    return '$sender, süreli mesajları kapattı.';
  }

  @override
  String get contact_note => 'Kişiye not';

  @override
  String get tap_to_add_note => 'Not eklemek için dokun';

  @override
  String get no_records => 'Kayıt bulunamadı';

  @override
  String get add_contact_note => 'Kişiye not ekle';

  @override
  String get off => 'Kapalı';

  @override
  String hours(num arg1) {
    return '$arg1 saat';
  }

  @override
  String days(num arg1) {
    return '$arg1 gün';
  }

  @override
  String files_selected(num arg1) {
    return '$arg1 dosya seçildi';
  }

  @override
  String get add_caption => 'Açıklama ekle...';

  @override
  String get view_once => 'Tek gösterim';

  @override
  String get view_once_protected => 'Tek gösterimlik · ekran korumalı';

  @override
  String get share => 'Paylaş';

  @override
  String get tap_to_close_view_once =>
      'Kapatmak için dokunun · bir daha açılamaz';

  @override
  String file_open_failed(String arg1) {
    return 'Dosya açılamadı: $arg1';
  }

  @override
  String file_share_failed(String arg1) {
    return 'Dosya paylaşılamadı: $arg1';
  }

  @override
  String get file => 'Dosya';

  @override
  String get open_with_app => 'Uygulamayla aç';

  @override
  String get media_not_found => 'Medya dosyası bulunamadı';

  @override
  String get call_service_unavailable => 'Çağrı hizmeti başlatılamadı.';

  @override
  String get locked_chat => 'Kilitli Sohbet';

  @override
  String get disable_export => 'Dışa aktarmayı kapat';

  @override
  String get enable_export => 'Dışa aktarmayı aç';

  @override
  String get clear_chat => 'Sohbeti temizle';

  @override
  String get read_only_announcement =>
      'Bu grup sadece yöneticilerin yazabildiği bir duyuru kanalıdır.';

  @override
  String get no_matching_messages => 'Eşleşen mesaj bulunamadı';

  @override
  String get cancel_selection => 'Seçimi iptal et';

  @override
  String messages_selected(num arg1) {
    return '$arg1 mesaj seçildi';
  }

  @override
  String get forward_selected => 'Seçilenleri ilet';

  @override
  String get record_voice_message => 'Sesli mesaj kaydet';

  @override
  String get poll => 'Anket';

  @override
  String get add_reaction => 'Tepki ver';

  @override
  String get remove_star => 'Yıldızı kaldır';

  @override
  String get add_star => 'Yıldızla';

  @override
  String get unpin => 'Sabitlemeyi kaldır';

  @override
  String get pin => 'Sabitle';

  @override
  String get choose_reaction => 'Tepki seç';

  @override
  String get delete_for_everyone => 'Herkesten sil';

  @override
  String get clear_chat_confirm => 'Sohbet temizlensin mi?';

  @override
  String get clear_chat_body =>
      'Bu cihazdaki tüm mesajlar kalıcı olarak silinir.';

  @override
  String get clear_group_history_body =>
      'Yalnızca bu grubun bu cihazdaki mesajları silinir. Grup ve üyeliğiniz korunur. Diğer üyelerin mesajları etkilenmez.';

  @override
  String get voice_message => 'Sesli mesaj';

  @override
  String get recording_start_failed => 'Kayıt başlatılamadı';

  @override
  String get recording_paused => 'Kayıt duraklatıldı';

  @override
  String get recording_active => 'Kayıt sürüyor';

  @override
  String get send => 'Gönder';

  @override
  String get poll_load_failed => 'Anket yüklenemedi';

  @override
  String get single_choice => 'Tekli seçim';

  @override
  String get multiple_choice => 'Çoklu seçim';

  @override
  String total_votes(num arg1) {
    return 'Toplam $arg1 oy';
  }

  @override
  String get message_info => 'Mesaj Bilgisi';

  @override
  String get sent => 'Gönderildi';

  @override
  String get read => 'Okundu';

  @override
  String get delivered => 'Alındı';

  @override
  String get send_failed_no_plaintext =>
      'Gönderim başarısız. Plaintext fallback uygulanmadı.';

  @override
  String get forward_to_chat => 'Sohbete ilet';

  @override
  String get read_only_chat => 'Salt okunur sohbet';

  @override
  String participant_count(num arg1) {
    return '$arg1 katılımcı';
  }

  @override
  String get create_poll => 'Anket Oluştur';

  @override
  String get question => 'Soru';

  @override
  String option_number(num arg1) {
    return 'Seçenek $arg1';
  }

  @override
  String get add_option => 'Seçenek ekle';

  @override
  String get member_export_permission =>
      'Üyelerin kopyalama ve dışa aktarma yetkisi';

  @override
  String get admin_change_only => 'Yalnızca yönetici değiştirebilir';

  @override
  String remove_member_named(String arg1) {
    return '$arg1 gruptan çıkarılsın mı?';
  }

  @override
  String get leave_group_confirm => 'Bu gruptan ayrılmak istiyor musunuz?';

  @override
  String get archive => 'Arşiv';

  @override
  String get remove_favorite => 'Favorilerden çıkar';

  @override
  String get add_favorite => 'Favoriye ekle';

  @override
  String get mark_read => 'Okundu işaretle';

  @override
  String get mark_unread => 'Okunmadı işaretle';

  @override
  String delete_chat_body(String arg1) {
    return '$arg1 sohbeti ve bu cihazdaki mesajları kalıcı olarak silinsin mi?';
  }

  @override
  String get reject => 'Reddet';

  @override
  String get answer => 'Cevapla';

  @override
  String get unmute => 'Sesi aç';

  @override
  String get speaker => 'Hoparlör';

  @override
  String get flip_camera => 'Çevir';

  @override
  String get end_call => 'Bitir';

  @override
  String get call_preparing => 'Arama hazırlanıyor…';

  @override
  String get incoming_call => 'Gelen arama';

  @override
  String get ringing => 'Çalıyor…';

  @override
  String get connecting => 'Bağlanıyor…';

  @override
  String get reconnecting => 'Yeniden bağlanıyor…';

  @override
  String get weak_connection_disable_video =>
      'Bağlantı zayıf — videoyu kapatıp sesli devam et';

  @override
  String get call_ended => 'Arama sona erdi';

  @override
  String get call_rejected => 'Arama reddedildi';

  @override
  String get connection_failed => 'Bağlantı kurulamadı';

  @override
  String get voice_service_unavailable => 'Sesli mesaj hizmeti başlatılamadı.';

  @override
  String get voice_encrypting => 'Sesli mesaj şifrelenip gönderiliyor…';

  @override
  String get voice_sent => 'Sesli mesaj gönderildi.';

  @override
  String voice_send_failed(String arg1) {
    return 'Sesli mesaj gönderilemedi: $arg1';
  }

  @override
  String get file_transfer_unavailable =>
      'Dosya aktarım hizmeti başlatılamadı.';

  @override
  String media_pick_failed(String arg1) {
    return 'Medya seçilemedi: $arg1';
  }

  @override
  String get media_encrypting => 'Medya şifrelenip gönderiliyor…';

  @override
  String media_send_failed(String arg1) {
    return 'Medya gönderilemedi: $arg1';
  }

  @override
  String media_sent(num arg1) {
    return '$arg1 medya şifreli olarak gönderildi.';
  }

  @override
  String media_failed(num arg1, String arg2) {
    return '$arg1 medya gönderilemedi: $arg2';
  }

  @override
  String get poll_unavailable => 'Anket hizmeti kullanılamıyor.';

  @override
  String get poll_send_failed => 'Anket gönderilemedi.';

  @override
  String get vote_send_failed => 'Oy güvenli olarak gönderilemedi.';

  @override
  String get pin_failed => 'Sabitleme yetkisi yok veya sinyal gönderilemedi.';

  @override
  String get forward_service_unavailable =>
      'Mesaj iletme hizmeti başlatılamadı.';

  @override
  String forward_encrypting(num arg1, String arg2) {
    return '$arg1 mesaj $arg2 için yeniden şifreleniyor…';
  }

  @override
  String forward_encryption_result(num arg1, num arg2) {
    return '$arg1 mesaj iletildi; $arg2 mesaj şifrelenemedi ve gönderilmedi.';
  }

  @override
  String forward_sent(num arg1) {
    return '$arg1 mesaj iletildi.';
  }

  @override
  String forward_partial(num arg1, num arg2) {
    return '$arg1 mesaj iletildi; $arg2 mesaj gönderilemedi.';
  }

  @override
  String get reaction_failed => 'Tepki gönderilemedi.';

  @override
  String get edit_failed => 'Mesaj düzenlenemedi.';

  @override
  String get delete_signal_failed => 'Silme bildirimi gönderilemedi.';

  @override
  String get export_unavailable => 'Dışa aktarma kullanılamıyor.';

  @override
  String get chat_exported => 'Sohbet dışa aktarıldı.';

  @override
  String get group_policy_unavailable => 'Grup ilkesi kullanılamıyor.';

  @override
  String get export_disabled => 'Dışa aktarma kapatıldı.';

  @override
  String get export_enabled => 'Dışa aktarma açıldı.';

  @override
  String get chat_unmuted => 'Sohbet sesi açıldı.';

  @override
  String get chat_muted => 'Sohbet sessize alındı.';

  @override
  String get invalid_voice_recording => 'Geçerli bir ses kaydı oluşturulamadı.';

  @override
  String get audio_not_found => 'Ses dosyası bulunamadı';

  @override
  String get audio_play_failed => 'Ses kaydı oynatılamadı';

  @override
  String get opened => 'Açıldı';

  @override
  String get view_once_photo => 'Tek gösterimlik fotoğraf';

  @override
  String get media_no_longer_available => 'Bu medya artık açılamaz';

  @override
  String get tap_to_open => 'Açmak için dokunun';

  @override
  String get attachment => 'Ek ekle';

  @override
  String get dialpad => 'Tuş takımını aç';

  @override
  String get remove_option => 'Seçeneği kaldır';

  @override
  String get auth_unavailable => 'Kimlik doğrulama hizmeti yapılandırılmamış.';

  @override
  String rate_limit_seconds(num arg1) {
    return 'Çok fazla istek. $arg1 saniye bekleyin.';
  }

  @override
  String get chat_cleared => 'Sohbet temizlendi.';

  @override
  String get no_registered_contacts =>
      'Kayıtlı kişi bulunamadı. Rehber izni verip yenilemeyi deneyin.';

  @override
  String get contacts_secure_directory_unavailable_title =>
      'Güvenli rehber hizmeti kullanılamıyor';

  @override
  String get contacts_secure_directory_unavailable_body =>
      'Sunucu özel rehber protokolünü henüz sunmuyor. Daha az güvenli bir yönteme geçilmedi; önceden doğrulanan kişiler yalnızca cihazında korunuyor.';

  @override
  String get contacts_secure_directory_server_upgrade_title =>
      'Sunucu güncellemesi gerekiyor';

  @override
  String get contacts_secure_directory_server_upgrade_body =>
      'Bağlantı kuruldu ancak sunucuda güvenli rehber modülü etkin değil. Rehber verilerin gönderilmedi; sunucu güncellendikten sonra yeniden deneyebilirsin.';

  @override
  String get contacts_secure_directory_verification_failed_body =>
      'Güvenli rehber doğrulaması tamamlanamadı. Gizliliğini korumak için eski keşif yöntemine geçilmedi.';

  @override
  String get contacts_sync_failed_body =>
      'Rehber eşitlemesi tamamlanamadı. Cihazındaki mevcut güvenli eşleşmeler değiştirilmedi; tekrar deneyebilirsin.';

  @override
  String get clear_search => 'Aramayı temizle';

  @override
  String get conversations_archived_title => 'Arşivlenmiş Sohbetler';

  @override
  String get conversations_no_results => 'Sonuç bulunamadı';

  @override
  String get conversations_no_results_body =>
      'Farklı bir arama terimi veya filtre deneyin.';

  @override
  String get conversations_empty_body =>
      'Yeni bir güvenli sohbet başlatmak için sağ üstteki menüyü kullanın.';

  @override
  String get conversation_typing => 'yazıyor…';

  @override
  String get conversation_locked_preview => 'Bu sohbet gizlendi';

  @override
  String get conversations_messages_section => 'Mesajlarda';

  @override
  String get signaling_disconnected => 'Sunucu bağlantısı kesildi';

  @override
  String get connected => 'Bağlandı';

  @override
  String get chat_online => 'çevrimiçi';

  @override
  String chat_last_seen(String time) {
    return 'son görülme $time';
  }

  @override
  String get chat_encryption_notice => 'Mesajlar uçtan uca şifrelenmiştir.';

  @override
  String get chat_today => 'Bugün';

  @override
  String get chat_yesterday => 'Dün';

  @override
  String get chat_pin_message => 'Mesajı sabitle';

  @override
  String get chat_jump_to_pin => 'Sabitlenmiş mesaja git';

  @override
  String get chat_pinned_message => 'Sabitlenmiş Mesaj';

  @override
  String get chat_admins_only => 'Sadece yöneticiler mesaj gönderebilir';

  @override
  String get chat_message_hint => 'Mesaj yazın…';

  @override
  String get chat_scroll_bottom => 'Sohbetin sonuna git';

  @override
  String get chat_you => 'Sen';

  @override
  String get chat_edited => 'düzenlendi';

  @override
  String get chat_attachment_options => 'Ek seçenekleri';

  @override
  String get chat_empty_secure => 'Bu güvenli sohbette henüz mesaj yok.';

  @override
  String get chat_previous_result => 'Önceki sonuç';

  @override
  String get chat_next_result => 'Sonraki sonuç';

  @override
  String get sending => 'Gönderiliyor';

  @override
  String get return_to_call => 'Aramaya dön';

  @override
  String get settings_open_source_licenses => 'Açık kaynak lisansları';

  @override
  String get settings_open_source_licenses_desc =>
      'Bu derlemeye dahil edilen yazılım lisanslarını inceleyin.';

  @override
  String get settings_about => 'Hakkında';

  @override
  String get settings_about_desc => 'Sürüm, güvenlik notları ve lisanslar';

  @override
  String get about_security_title => 'Güvenlik';

  @override
  String get about_security_body =>
      'Mesajlar cihazdan çıkmadan önce uçtan uca şifrelenir ve ratchet her mesaj için yeni bir mesaj anahtarı üretir. Sunucu düz metni veya sohbet geçmişini saklamaz; teslim edilmemiş şifreli zarf yalnızca kısa süreli RAM kuyruğunda ACK ya da süre sonuna kadar tutulabilir. Yerel veritabanı SQLCipher ile şifrelenir.';

  @override
  String get about_version => 'Sürüm';

  @override
  String get about_connection_title => 'Bağlantı teşhisi';

  @override
  String get about_connection_hint =>
      'Yalnız bu oturumun sayaçları. Mesaj, kişi veya adres kaydedilmez.';

  @override
  String get about_connection_connects => 'Bağlantı';

  @override
  String get about_connection_failures => 'Başarısız deneme';

  @override
  String get about_connection_retries => 'Tekrar deneme';

  @override
  String get about_connection_auth => 'Kimlik reddi';

  @override
  String get about_connection_last_failure => 'Son hata';

  @override
  String get about_connection_none => 'Kayıtlı hata yok';

  @override
  String get about_connection_unavailable => 'Teşhis verisi yok';

  @override
  String get call_back => 'Geri ara';

  @override
  String get missed_call => 'Kaçırılan arama';

  @override
  String get missed_video_call => 'Kaçırılan Görüntülü Arama';

  @override
  String get missed_voice_call => 'Kaçırılan Sesli Arama';

  @override
  String missed_call_from(Object peer) {
    return '$peer tarafından';
  }

  @override
  String get missed_calls_channel => 'Kaçırılan Aramalar';

  @override
  String get missed_calls_channel_desc => 'Cevaplanmayan arama bildirimleri';

  @override
  String get messages_channel => 'Elçim Mesajlar';

  @override
  String get messages_channel_silent => 'Elçim Mesajlar (Sessiz)';

  @override
  String get messages_channel_desc => 'Gelen güvenli mesaj bildirimleri';

  @override
  String get messages_channel_silent_desc =>
      'Sessize alınmış veya uygulama içi mesajlar';

  @override
  String get security_number_changed_blocked =>
      'Güvenlik numarası değişti ve bu sohbet durduruldu: mesaj gönderilemez, arama yapılamaz. Bu kişi uygulamayı yeniden kurmuş olabilir. Devam etmek için sohbet bilgisinden \"Kimliği doğrula\" ile yeni kimliği karşılaştırıp onayla.';

  @override
  String get security_number_changed =>
      'Güvenlik numarası değişti. Bu kişi uygulamayı yeniden kurmuş olabilir. Emin değilsen kimliğini başka bir kanaldan doğrula.';

  @override
  String get security_message_unreadable =>
      'Bir mesaj çözülemedi ve gösterilemiyor. Göndericiden tekrar göndermesini isteyebilirsiniz.';

  @override
  String get chat_jump_to_replied_message => 'Yanıtlanan mesaja git';

  @override
  String get contacts_empty_body =>
      'Rehberinizdeki kişiler yalnızca hash ile eşleştirilir. elçim kullanan biri çıkarsa burada görünür.';

  @override
  String get calls_empty_body =>
      'Yaptığınız ve gelen aramalar burada listelenir. Arama içeriği hiçbir zaman kaydedilmez.';

  @override
  String get group_unknown_member => 'Bilinmeyen üye';

  @override
  String get backup_passwords_match => 'Parolalar eşleşmeli';

  @override
  String get sched_tab_history => 'Geçmiş';

  @override
  String get sched_history_note =>
      'Gönderildi durumu, alıcının mesajı aldığı veya okuduğu anlamına gelmez.';

  @override
  String get sched_history_empty => 'Henüz gönderim geçmişi yok.';

  @override
  String get sched_history_locked => 'Kilitli sohbet içeriği';

  @override
  String get sched_history_sent => 'Gönderildi';

  @override
  String get sched_history_partial_failure => 'Kısmen başarısız';

  @override
  String get sched_history_failed => 'Gönderilemedi';

  @override
  String get sched_history_encryption_failed => 'Şifreleme başarısız';

  @override
  String get sched_history_delivery_failed => 'İletim başarısız';

  @override
  String get sched_history_details => 'Gönderim ayrıntıları';

  @override
  String get sched_history_executed_at => 'Gönderim zamanı';

  @override
  String get sched_history_status => 'Durum';

  @override
  String get sched_history_content_omitted =>
      'Gizlilik nedeniyle içerik geçmişe kaydedilmedi.';

  @override
  String get storage_reload => 'Yenile';

  @override
  String get storage_load_failed => 'Depolama bilgisi yüklenemedi.';

  @override
  String get storage_filter => 'Dosyaları filtrele';

  @override
  String get storage_all_files => 'Tüm dosyalar';

  @override
  String get storage_audio => 'Sesler';

  @override
  String get storage_no_files => 'Bu kategoride medya veya dosya yok.';

  @override
  String get storage_local_missing => 'Bu cihazda bulunmuyor';

  @override
  String storage_delete_action(int arg1) {
    return 'Seçilenleri sil ($arg1)';
  }

  @override
  String storage_delete_selected(int arg1) {
    return 'Seçilen $arg1 medya/dosya mesajı yalnızca bu cihazdan silinecek. Metin mesajları ve diğer kişilerin kopyaları korunur. Bu işlem geri alınamaz.';
  }

  @override
  String storage_cleanup_result(int arg1, String arg2) {
    return '$arg1 kayıt silindi · $arg2 alan boşaltıldı';
  }

  @override
  String storage_cleanup_failed(int arg1) {
    return '$arg1 kayıt silinemedi. Diğer dosyalar güncellendi; yeniden deneyebilirsiniz.';
  }

  @override
  String get safety_block => 'Engelle';

  @override
  String get safety_unblock => 'Engeli kaldır';

  @override
  String get safety_block_confirm_title => 'Bu kişi engellensin mi?';

  @override
  String get safety_block_confirm_body =>
      'Engellenen kişi sana artık arama yapamaz ve mesaj gönderemez. Engellendiği kendisine bildirilmez.';

  @override
  String get safety_blocked_notice => 'Kişi engellendi';

  @override
  String get safety_unblocked_notice => 'Engel kaldırıldı';

  @override
  String get safety_blocked_banner =>
      'Bu kişiyi engelledin. Mesaj ve arama gönderemez, alamazsın.';

  @override
  String get safety_report => 'Bildir';

  @override
  String get safety_report_group => 'Grubu bildir';

  @override
  String get safety_report_title => 'Neden bildiriyorsun?';

  @override
  String get safety_report_e2ee_note =>
      'Mesajlar uçtan uca şifrelidir. Bildirim hesabı ve seçtiğin sebebi içerir, mesaj içeriği içermez.';

  @override
  String get safety_reason_spam => 'Spam';

  @override
  String get safety_reason_harassment => 'Taciz veya zorbalık';

  @override
  String get safety_reason_inappropriate => 'Uygunsuz içerik';

  @override
  String get safety_reason_child_safety => 'Çocuk güvenliği';

  @override
  String get safety_reason_impersonation => 'Kimliğe bürünme';

  @override
  String get safety_reason_other => 'Diğer';

  @override
  String get safety_report_note_hint => 'Ayrıntı ekle (isteğe bağlı)';

  @override
  String get safety_report_also_block => 'Bu kişiyi de engelle';

  @override
  String get safety_report_submit => 'Bildirimi gönder';

  @override
  String get safety_report_sent =>
      'Bildirim gönderildi. Bildirimler 24 saat içinde incelenir.';

  @override
  String get safety_report_failed => 'Bildirim gönderilemedi. Tekrar dene.';

  @override
  String get safety_blocked_contacts => 'Engellenen kişiler';

  @override
  String get safety_blocked_contacts_empty => 'Engellenen kişi yok';

  @override
  String get legal_consent_notice =>
      'Devam ederek Kullanım Şartları’nı ve Gizlilik Politikası’nı kabul etmiş olursun.';

  @override
  String get legal_terms => 'Kullanım Şartları';

  @override
  String get legal_privacy => 'Gizlilik Politikası';

  @override
  String get legal_child_safety => 'Çocuk güvenliği standartları';

  @override
  String get legal_open_failed => 'Sayfa açılamadı.';

  @override
  String get logout_confirm_title => 'Çıkış yapılsın mı?';

  @override
  String get logout_confirm_body =>
      'Çıkış yapınca bu cihazdaki tüm mesajlar, medya, arama geçmişi ve yerel yedekler silinir. Hesabınız sunucuda kalır; tekrar girişte geçmiş geri gelmez.';

  @override
  String get logout_no_recovery_title => 'Bu hesaba bir daha giremeyebilirsin';

  @override
  String get logout_no_recovery_body =>
      'Bu hesaba bağlı bir kurtarma e-postası yok. Çıkış yaparsan bu hesaba ve bu telefon numarasıyla bir daha giriş yapamazsın. Önce kurtarma e-postası ekle.';

  @override
  String get logout_recovery_unknown_body =>
      'Kurtarma e-postan şu an kontrol edilemedi. Bağlı bir kurtarma e-postan yoksa çıkış yaptıktan sonra bu hesaba bir daha giriş yapamazsın.';

  @override
  String get logout_no_recovery_ack => 'Bu hesabı kaybedebileceğimi anlıyorum';

  @override
  String get logout_add_recovery => 'Kurtarma e-postası ekle';

  @override
  String get logout_anyway => 'Yine de çık';

  @override
  String get call_no_answer => 'Cevap yok';

  @override
  String get view_once_unsupported_type =>
      'Bu dosya türü tek gösterimlik açılamaz.';

  @override
  String get view_once_only_photo_or_text =>
      'Tek gösterim fotoğraf, MP4, MOV ve düz metin dosyalarını destekler.';

  @override
  String get recipient_no_results => 'Eşleşen kişi yok';

  @override
  String get contacts_sync => 'Rehberi eşitle';

  @override
  String get unknown_contact => 'Bilinmeyen kişi';

  @override
  String get not_in_contacts_banner => 'Bu kişi rehberinizde değil';

  @override
  String get not_in_contacts_hint =>
      'Tanıdığınız biri değilse mesajlaşmadan önce emin olun.';

  @override
  String get not_in_contacts_no_number =>
      'Numarasını paylaşmadığı için rehbere eklenemiyor.';

  @override
  String get add_to_contacts => 'Rehbere ekle';

  @override
  String get add_to_contacts_failed => 'Rehber açılamadı.';

  @override
  String get settings_share_profile_name => 'Profil adımı paylaş';

  @override
  String get settings_share_profile_name_desc =>
      'Yalnızca birebir mesaj gönderdiğin kişilerle, uçtan uca şifreli. Seni rehberinde kayıtlı tutmayanlar adını ~Ad olarak görür.';

  @override
  String get view_once_message => 'Tek gösterimlik mesaj';

  @override
  String get message_no_longer_available => 'Bu mesaj artık açılamaz';

  @override
  String get view_once_video => 'Tek gösterimlik video';

  @override
  String get view_once_file => 'Tek gösterimlik dosya';

  @override
  String get poll_view_once_unsupported =>
      'Anketler tek gösterimlik gönderilemez.';

  @override
  String get recovery_reminder_banner =>
      'Hesabını kaybetmemek için kurtarma e-postası ekle';

  @override
  String get identity_recovery_banner =>
      'Bu cihazın kimliği hesabınla uyuşmuyor; yeni mesaj alamazsın. Kurtarma e-postanla yeniden giriş yap.';

  @override
  String get profile_name_title => 'Adın';

  @override
  String get profile_name_hint => 'Mesajlaştığın kişilerin göreceği ad';

  @override
  String get profile_name_add => 'Adını ekle';

  @override
  String get profile_name_edit => 'Adını değiştir';

  @override
  String get profile_complete_title => 'Profilini tamamla';

  @override
  String get profile_complete_description =>
      'Adın ve numaran hesabınla birlikte geri gelmedi. Seni bulabilmeleri ve adını görebilmeleri için tekrar gir.';

  @override
  String get profile_complete_save => 'Kaydet';

  @override
  String get profile_complete_later => 'Şimdi değil';

  @override
  String get profile_complete_phone_mismatch =>
      'Bu numara hesabınla eşleşmiyor. Kayıt olurken kullandığın numarayı gir.';

  @override
  String get profile_complete_phone_taken => 'Bu numara başka bir hesaba ait.';

  @override
  String get profile_complete_check_failed =>
      'Numaran kontrol edilemedi. Bağlantını kontrol edip tekrar dene.';

  @override
  String get mention_suggestions_label => 'Bahsedilebilecek üyeler';

  @override
  String get group_description => 'Grup açıklaması';

  @override
  String get group_description_add => 'Grup açıklaması ekle';

  @override
  String get group_photo_choose => 'Fotoğraf seç';

  @override
  String get group_photo_remove => 'Fotoğrafı kaldır';

  @override
  String get group_photo_change => 'Grup fotoğrafını değiştir';

  @override
  String conversation_draft_preview(String text) {
    return 'Taslak: $text';
  }

  @override
  String get bulk_choose_recipients => 'Alıcıları seç';

  @override
  String get bulk_new_selection => 'Kişileri tek tek seç';

  @override
  String get bulk_saved_lists => 'Kayıtlı listeler';

  @override
  String bulk_list_members(int count) {
    return '$count alıcı';
  }

  @override
  String get bulk_list_save => 'Liste olarak kaydet';

  @override
  String get bulk_list_name => 'Liste adı';

  @override
  String bulk_list_saved(String name) {
    return '“$name” listesi kaydedildi';
  }

  @override
  String get bulk_list_delete => 'Listeyi sil';

  @override
  String get bulk_list_error_name => 'Liste adı boş olamaz.';

  @override
  String get bulk_list_error_limit =>
      'En fazla 50 liste, listede en fazla 256 alıcı olabilir.';

  @override
  String get registration_lock_title => 'Kayıt kilidi';

  @override
  String get registration_lock_on => 'Açık';

  @override
  String get registration_lock_off => 'Kapalı';

  @override
  String get registration_lock_explain =>
      'Hesabın başka bir cihazda kurtarılırken e-posta kodunun yanında bu PIN de istenir. E-postana erişen biri hesabını PIN olmadan başka cihaza taşıyamaz.';

  @override
  String get registration_lock_forget_warning =>
      'PIN\'i unutursan hesabını yeni bir cihazda kurtaramazsın. Güvenli bir yere not et.';

  @override
  String get registration_lock_pin_label => 'PIN (6-12 rakam)';

  @override
  String get registration_lock_pin_repeat => 'PIN\'i tekrar gir';

  @override
  String get registration_lock_pin_mismatch => 'PIN\'ler aynı değil.';

  @override
  String get registration_lock_pin_invalid => 'PIN 6-12 rakam olmalı.';

  @override
  String get registration_lock_enable => 'Kayıt kilidini aç';

  @override
  String get registration_lock_disable => 'Kayıt kilidini kapat';

  @override
  String get registration_lock_disable_confirm =>
      'Kayıt kilidi kapatılsın mı? Hesabın yalnızca e-posta koduyla yeni bir cihaza taşınabilir.';

  @override
  String get registration_lock_enabled_done => 'Kayıt kilidi açıldı.';

  @override
  String get registration_lock_disabled_done => 'Kayıt kilidi kapatıldı.';

  @override
  String get registration_lock_failed =>
      'Kayıt kilidi değiştirilemedi. Bağlantını kontrol edip tekrar dene.';

  @override
  String get registration_lock_status_failed =>
      'Kayıt kilidinin durumu alınamadı.';

  @override
  String get registration_lock_enter_pin =>
      'Bu hesapta kayıt kilidi açık. Devam etmek için PIN\'i gir.';

  @override
  String get registration_lock_wrong_pin =>
      'PIN yanlış. Çok fazla yanlış denemede kurtarma 24 saat kilitlenir.';

  @override
  String get registration_lock_locked =>
      'Çok fazla yanlış PIN denemesi. Kurtarma 24 saat kilitlendi.';

  @override
  String get startup_failed => 'Uygulama başlatılamadı.';

  @override
  String get startup_slow => 'Açılış beklenenden uzun sürüyor…';

  @override
  String get startup_reopen =>
      'Uygulamayı kapatıp yeniden açın. Sorun devam ederse tanı raporunu paylaşın.';

  @override
  String get startup_share_report => 'Tanı raporunu paylaş';

  @override
  String get startup_share_failed => 'Tanı raporu paylaşılamadı.';

  @override
  String get file_receiving_banner => 'Dosya indiriliyor…';

  @override
  String get file_sending_banner => 'Dosya gönderiliyor…';
}
