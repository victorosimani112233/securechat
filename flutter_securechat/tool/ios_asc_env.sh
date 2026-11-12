#!/usr/bin/env bash
# App Store Connect kimligini ortama koyar.
#
#   source tool/ios_asc_env.sh
#
# `ios_testflight.sh` bunu kendisi okur; elle export etmeye gerek yok.
#
# Hicbir hesap kimligi DEPODA durmaz; iki deger de once ortamdan, yoksa
# ~/.appstoreconnect altindaki yerel dosyalardan okunur:
#
#   ~/.appstoreconnect/issuer_id              Issuer ID (Keys sayfasinin ustunde)
#   ~/.appstoreconnect/key_id                 kullanilacak Key ID (istege bagli)
#   ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8
#
# Key ID verilmemisse ve dizinde tek bir .p8 varsa o secilir. Birden
# fazlaysa betik karar VERMEZ, adaylari yazar ve kullaniciyi secime birakir:
# dosya adindan anahtarin rolu anlasilmaz ve App Manager rolundeki bir
# anahtar bulut imzalamada "Cloud signing permission error" verir
# (2026-11-09'da tam bunu yasadik). Basarili bir yuklemeden sonra
# `ios_testflight.sh` secilen kimligi `key_id` dosyasina yazar, boylece
# sonraki kosularda soru kalmaz.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  echo "Bu betik 'source tool/ios_asc_env.sh' ile kullanilir; dogrudan" >&2
  echo "calistirildiginda disari aktardigi degiskenler kaybolur." >&2
  exit 2
fi

securechat_asc_directory="${SECURECHAT_ASC_DIR:-$HOME/.appstoreconnect}"

# Dosyadaki tek satirlik degeri okur; bos ya da okunamazsa bos doner.
securechat_asc_read() {
  local path="$1" value
  [[ -r "$path" ]] || return 0
  value="$(tr -d '[:space:]' < "$path" 2>/dev/null || true)"
  printf '%s' "$value"
}

if [[ -z "${SECURECHAT_ASC_ISSUER_ID:-}" ]]; then
  SECURECHAT_ASC_ISSUER_ID="$(securechat_asc_read "$securechat_asc_directory/issuer_id")"
fi

if [[ -z "${SECURECHAT_ASC_KEY_ID:-}" ]]; then
  SECURECHAT_ASC_KEY_ID="$(securechat_asc_read "$securechat_asc_directory/key_id")"
fi

if [[ -z "${SECURECHAT_ASC_KEY_ID:-}" ]]; then
  # macOS bash 3.2: bos dizi + `set -u` patlar, ${a[@]+"${a[@]}"} ile okunur.
  securechat_asc_candidates=()
  for securechat_asc_file in "$securechat_asc_directory"/private_keys/AuthKey_*.p8; do
    [[ -r "$securechat_asc_file" ]] || continue
    securechat_asc_name="${securechat_asc_file##*/AuthKey_}"
    securechat_asc_candidates+=("${securechat_asc_name%.p8}")
  done
  securechat_asc_count=${#securechat_asc_candidates[@]}
  if (( securechat_asc_count == 1 )); then
    SECURECHAT_ASC_KEY_ID="${securechat_asc_candidates[0]}"
  elif (( securechat_asc_count > 1 )); then
    echo "Birden fazla App Store Connect anahtari var; hangisini kullanacagimi" >&2
    echo "dosya adindan anlayamam (rol dosyada yazmiyor). Adaylar:" >&2
    for securechat_asc_name in ${securechat_asc_candidates[@]+"${securechat_asc_candidates[@]}"}; do
      echo "  $securechat_asc_name" >&2
    done
    echo "Admin rolunde olani secin:" >&2
    echo "  echo <KEY_ID> > $securechat_asc_directory/key_id" >&2
    echo "Rolleri App Store Connect > Users and Access > Integrations > Keys gosterir." >&2
  fi
fi

export SECURECHAT_ASC_ISSUER_ID SECURECHAT_ASC_KEY_ID

unset -f securechat_asc_read
unset securechat_asc_directory securechat_asc_file securechat_asc_name \
  securechat_asc_candidates securechat_asc_count
