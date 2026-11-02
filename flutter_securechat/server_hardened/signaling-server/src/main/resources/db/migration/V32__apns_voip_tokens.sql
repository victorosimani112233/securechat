-- APNs VoIP cihaz token'lari.
--
-- Neden ayri tablo: VoIP token APNs'in ayri bir token turudur, FCM token'i ile
-- ayni deger degildir ve ayni cihazin ikisine birden sahip olmasi normaldir.
-- `fcm_tokens` satirina ikinci bir kolon eklemek, canli FCM kayit yolunu ve
-- onun v4 -> v5 zarf gocunu da riske atardi; o yol dokunulmadan birakildi.
--
-- Gizlilik ozellikleri `fcm_tokens` ile ayni:
--   * Ham kullanici UUID'si tutulmaz. `user_index`, ayri privacy key ile
--     uretilmis deterministic bir blind index'tir.
--   * `token` AEAD ciphertext'tir ve AAD ile `user_index`'e baglidir; PostgreSQL
--     icinde anahtar bulunmadigi icin veritabanini okuyan biri token'i
--     cozemez.
--   * Zaman yalniz GUN hassasiyetinde tutulur. Tam kayit zamani bir davranis
--     sinyalidir ve retention icin gerekli degildir.
--
-- `user_index` blind index etiketi `fcm_tokens` ile AYNI DEGILDIR
-- ("apns-voip-user" vs "push-user"). Ayni olsaydi veritabanina erisen biri iki
-- tabloyu ayni kullanici uzerinden eslestirebilirdi; amac-ayrimli anahtar
-- kullanimi bunu yapisal olarak engeller.

CREATE TABLE IF NOT EXISTS apns_voip_tokens (
    id            BIGSERIAL PRIMARY KEY,
    user_index    VARCHAR(64) NOT NULL,
    token         TEXT NOT NULL,
    registered_on DATE NOT NULL DEFAULT CURRENT_DATE
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_apns_voip_private_user
    ON apns_voip_tokens(user_index);

-- Retention taramasi gun uzerinden yuruyor.
CREATE INDEX IF NOT EXISTS idx_apns_voip_registered_on
    ON apns_voip_tokens(registered_on);
