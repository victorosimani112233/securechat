#!/usr/bin/env bash
# App Store Connect kimligini bu Mac'te BIR KEZ kurar.
#
#   ./tool/ios_asc_setup.sh [ISSUER_ID]
#
# Iki dosya yazar; ikisi de yalniz bu makinede kalir, depoya girmez:
#   ~/.appstoreconnect/key_id      kullanilacak anahtarin kimligi
#   ~/.appstoreconnect/issuer_id   hesabin issuer kimligi
#
# `ios_testflight.sh` bunlari `ios_asc_env.sh` uzerinden kendisi okur; artik
# her terminalde `export` etmek gerekmiyor.
set -euo pipefail

ok()  { printf '\033[32mOK\033[0m   %s\n' "$1"; }
die() { printf '\033[31mHATA\033[0m %s\n' "$1" >&2; exit 1; }

directory="${SECURECHAT_ASC_DIR:-$HOME/.appstoreconnect}"
keys="$directory/private_keys"

# Hesabin issuer kimligi. App Store Connect > Users and Access >
# Integrations > Keys sayfasinin ustunde yazar; hesap basina tektir ve
# anahtar degisince degismez.
issuer="${1:-${SECURECHAT_ASC_ISSUER_ID:-959e85c7-8f46-4a15-ae16-f055bb9d204c}}"

# 2026-11-09: ilk uretilen anahtar App Manager rolundeydi; bulut imzalama
# (sertifika + profil uretme) icin yetmedi ve "Cloud signing permission
# error" verdi. Admin rolunde yenisi uretildi, eskisi burada elenir.
excluded="${SECURECHAT_ASC_EXCLUDE_KEY_ID:-78XQPX42WT}"

[[ -d "$keys" ]] || die "Anahtar dizini yok: $keys
     .p8 dosyasini oraya koyun (App Store Connect'ten bir kez indirilir)."

# Kurulmus ve dosyasi yerinde duran bir kimlik varsa dokunma: yeni bir
# anahtar eklenmis olabilir ve o zaman aday secimi gereksizce bulaniklasir.
if [[ -r "$directory/key_id" ]]; then
  existing="$(tr -d '[:space:]' < "$directory/key_id")"
  if [[ -n "$existing" && -r "$keys/AuthKey_$existing.p8" ]]; then
    printf '%s\n' "$issuer" > "$directory/issuer_id"
    chmod 600 "$directory/issuer_id"
    ok "key_id    $existing (zaten kurulu, korundu)"
    ok "issuer_id $issuer"
    printf '\nSira derlemede:  ./tool/ios_testflight.sh\n'
    exit 0
  fi
fi

candidates=()
for file in "$keys"/AuthKey_*.p8; do
  [[ -r "$file" ]] || continue
  name="${file##*/AuthKey_}"
  name="${name%.p8}"
  [[ "$name" == "$excluded" ]] && continue
  candidates+=("$name")
done

count=${#candidates[@]}
if (( count == 0 )); then
  printf 'Dizinde kullanilabilir .p8 yok: %s\n' "$keys" >&2
  printf 'Icerik:\n' >&2
  ls -1 "$keys" | cat -v >&2 || true
  die "Dosya adi AuthKey_<KEY_ID>.p8 olmali (uzantisi tam olarak .p8).
     Tek elenen kimlik: $excluded"
elif (( count > 1 )); then
  printf 'Birden fazla aday var; hangisi Admin rolunde bilemem:\n' >&2
  for name in ${candidates[@]+"${candidates[@]}"}; do printf '  %s\n' "$name" >&2; done
  die "Dogrusunu elle yazin:  echo <KEY_ID> > $directory/key_id"
fi

printf '%s\n' "${candidates[0]}" > "$directory/key_id"
printf '%s\n' "$issuer" > "$directory/issuer_id"
chmod 600 "$directory/key_id" "$directory/issuer_id"

ok "key_id    ${candidates[0]}"
ok "issuer_id $issuer"
printf '\nSira derlemede:  ./tool/ios_testflight.sh\n'
