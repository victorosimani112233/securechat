#!/usr/bin/env bash
# iOS derlemelerinin ORTAK girdileri. Hem cihaz testi (`ios_build.sh`) hem
# magaza arsivi (`ios_testflight.sh`) burayi okur.
#
# Neden ayri dosya: bu degerler iki betikte ayri ayri durdugunda SESSIZCE
# ayrisiyor. Firebase iOS app id tam bunu yapti -- betik eski bundle'in
# kaydini veriyordu, istemcinin varsayilani dogruydu, define onu eziyordu ve
# iOS'ta mesaj bildirimi haftalarca hic gelmedi (2026-11-04).
#
# Her deger ortamdan EZILEBILIR; varsayilanlar canli sunucuya isaret eder.

# Canli sunucu (185.22.184.114). Pinler sunucunun sundugu sertifikanin ve
# yedek anahtarin SPKI ozetleri; Android release ile ayni degerler.
export SECURECHAT_API_BASE_URL="${SECURECHAT_API_BASE_URL:-https://185.22.184.114}"
export SECURECHAT_SIGNALING_URL="${SECURECHAT_SIGNALING_URL:-wss://185.22.184.114}"
export SECURECHAT_CERT_PIN_HOST="${SECURECHAT_CERT_PIN_HOST:-185.22.184.114}"
export SECURECHAT_CERT_PIN_SHA256="${SECURECHAT_CERT_PIN_SHA256:-HiU372IT5EOlaX+olSXZOLLwzzl2n8GVydF3eVeLLd0=}"
export SECURECHAT_CERT_PIN_SHA256_BACKUP="${SECURECHAT_CERT_PIN_SHA256_BACKUP:-4oaRg+Six29KZ2tcFLyoYT+FKUZhYPzp1pI5BoK5RI4=}"

# Firebase iOS app id, bundle `com.elcim.app` kaydina ait.
export SECURECHAT_FIREBASE_IOS_APP_ID="${SECURECHAT_FIREBASE_IOS_APP_ID:-1:791820453236:ios:6cac4b0415538d6b685821}"

# Butun betiklerin ayni sirayla verdigi define listesi.
securechat_dart_defines() {
  printf '%s\n' \
    "--dart-define=SECURECHAT_ATTACHMENT_OVERLAP=${SECURECHAT_ATTACHMENT_OVERLAP:-false}" \
    "--dart-define=SECURECHAT_API_BASE_URL=$SECURECHAT_API_BASE_URL" \
    "--dart-define=SECURECHAT_SIGNALING_URL=$SECURECHAT_SIGNALING_URL" \
    "--dart-define=SECURECHAT_CERT_PIN_HOST=$SECURECHAT_CERT_PIN_HOST" \
    "--dart-define=SECURECHAT_CERT_PIN_SHA256=$SECURECHAT_CERT_PIN_SHA256" \
    "--dart-define=SECURECHAT_CERT_PIN_SHA256_BACKUP=$SECURECHAT_CERT_PIN_SHA256_BACKUP" \
    "--dart-define=SECURECHAT_FIREBASE_IOS_APP_ID=$SECURECHAT_FIREBASE_IOS_APP_ID"
}
