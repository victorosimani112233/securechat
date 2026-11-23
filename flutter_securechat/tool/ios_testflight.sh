#!/usr/bin/env bash
# TestFlight'a yukleme: arsiv + App Store imzali IPA + App Store Connect.
#
# `ios_build.sh` yalniz BAGLI CIHAZA kurar; magaza dagitimi ayri bir imza ve
# yukleme adimi istiyor. Bu betik o adimi tek komuta indiriyor.
#
# Xcode'da oturum acmaya GEREK YOK: sertifika, profil, imza ve yukleme
# tamami App Store Connect API anahtariyla yapilir. Oturumsuz bir makinede
# `flutter build ipa` "No Accounts / No signing certificate iOS
# Distribution" ile duruyordu.
#
# ONKOSULLAR (bir kez):
#   1. App Store Connect'te `com.elcim.app` icin uygulama kaydi acilmis olmali.
#   2. App Store Connect API anahtari: Users and Access > Integrations > Keys.
#      `.p8` dosyasi BIR KEZ indirilir ve su ada konur:
#        ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8
#   3. Key ID ve Issuer ID: ya ortamdan
#        export SECURECHAT_ASC_KEY_ID=XXXXXXXXXX
#        export SECURECHAT_ASC_ISSUER_ID=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee
#      ya da bir kez yerel dosyalara yazilir (her terminalde hazir olur):
#        echo XXXXXXXXXX > ~/.appstoreconnect/key_id
#        echo aaaaaaaa-.. > ~/.appstoreconnect/issuer_id
#      Dizinde tek bir .p8 varsa Key ID dosya adindan okunur; ayrintisi
#      `tool/ios_asc_env.sh` basliginda.
#   4. Takim kimligi varsayilan olarak 64VF59U75L; farkliysa:
#        export SECURECHAT_APPLE_TEAM_ID=XXXXXXXXXX
#
# Kullanim:
#   ./tool/ios_testflight.sh               # derle, dogrula, yukle
#   ./tool/ios_testflight.sh --no-upload   # yalniz IPA uret
#   ./tool/ios_testflight.sh --upload-only # elde duran IPA'yi yeniden yukle
#
# SUNUCU UYARISI: TestFlight derlemesi PRODUCTION APNs kullanir. Canli
# sunucuda `APNS_VOIP_HOST=api.sandbox.push.apple.com` satiri DURDUGU SURECE
# aramalar `BadDeviceToken` alir ve telefon hic calmaz. Yuklemeden sonra o
# satir silinip sunucu yeniden baslatilmali; cihaza Xcode'dan kurulan
# gelistirme derlemesi ise tam tersini, sandbox'i gerektirir. Ikisi ayni
# anda calismaz.
set -euo pipefail

step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
ok()   { printf '\033[32m    OK\033[0m %s\n' "$1"; }
die()  { printf '\033[31m    HATA\033[0m %s\n' "$1" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || die "Bu betik macOS icin."

script_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_directory="$(cd "$script_directory/.." && pwd)"
cd "$project_directory"

upload=1
upload_only=0
case "${1:-}" in
  "")              ;;
  "--no-upload")   upload=0 ;;
  # Yukleme aga takilip yarida kalirsa bastan derlemeye gerek yok: uretilmis
  # IPA oldugu gibi yeniden gonderilir (2026-11-12'de boyle oldu, altool
  # NSURLErrorDomain -1005 ile parcalari yeniden denerken iptal edildi).
  "--upload-only") upload_only=1 ;;
  *) printf 'Bilinmeyen secenek: %s (--no-upload | --upload-only)\n' "$1" >&2; exit 2 ;;
esac

# Apple Developer takim kimligi. Sunucudaki APNs yapilandirmasiyla ayni deger.
team_id="${SECURECHAT_APPLE_TEAM_ID:-64VF59U75L}"

# shellcheck source=tool/ios_defines.sh
source "$script_directory/ios_defines.sh"

step "Kapi: imza depodaki degerlerde mi"
# `ios_personal_signing.sh` ucretsiz hesap icin push yetkisini KALDIRIYOR ve
# bundle'a ek koyuyor. O haldeki bir agac magazaya yuklenirse arama
# uyandirmasi olmayan bir surum yayinlanir.
grep -q 'aps-environment' ios/Runner/Runner.entitlements \
  || die "ios/Runner/Runner.entitlements icinde aps-environment yok.
         Kisisel imza yamasi acik olabilir: ./tool/ios_personal_signing.sh --restore"
grep -q 'com\.elcim\.app' ios/Runner.xcodeproj/project.pbxproj \
  || die "Bundle ID com.elcim.app degil; kisisel imza yamasini geri alin."
ok "Imza degerleri depodaki halinde"

step "Izler KAPALI (magaza arsivi)"
# Cihaz betigi izleri varsayilan olarak aciyor; magaza surumunde arama
# teshis izlerinin kullanici cihazinda akmasi istenmez.
trace="${SECURECHAT_VOIP_TRACE:-false}"
[[ "$trace" == "false" ]] || ok "UYARI: SECURECHAT_VOIP_TRACE=$trace"
ok "SECURECHAT_VOIP_TRACE=$trace"

step "App Store Connect kimligi"
# Kimlik ortamda yoksa ~/.appstoreconnect altindaki yerel dosyalardan okunur;
# boylece her yeni terminalde elle `export` etmek gerekmiyor.
# shellcheck source=tool/ios_asc_env.sh
source "$script_directory/ios_asc_env.sh"
key_id="${SECURECHAT_ASC_KEY_ID:-}"
issuer="${SECURECHAT_ASC_ISSUER_ID:-}"
asc_directory="${SECURECHAT_ASC_DIR:-$HOME/.appstoreconnect}"
[[ -n "$key_id" && -n "$issuer" ]] \
  || die "App Store Connect kimligi eksik. Ya ortama verin:
           export SECURECHAT_ASC_KEY_ID=XXXXXXXXXX
           export SECURECHAT_ASC_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
         ya da bir kez su dosyalara yazin:
           echo <KEY_ID>    > $asc_directory/key_id
           echo <ISSUER_ID> > $asc_directory/issuer_id"
key_file="$HOME/.appstoreconnect/private_keys/AuthKey_$key_id.p8"
[[ -r "$key_file" ]] || die "Anahtar bulunamadi: $key_file"
ok "AuthKey_$key_id.p8"

# --upload-only: derleme ve Apple dogrulama adimi atlanir. Eldeki IPA'nin
# native simgeleri yuklemeden once yine denetlenir. `else` normal akis.
if [[ "$upload_only" == "1" ]]; then
  step "Mevcut IPA"
  ipa="$(ls -t build/ios/ipa/*.ipa 2>/dev/null | head -1)"
  [[ -n "$ipa" ]] || die "build/ios/ipa altinda IPA yok.
         Once --upload-only olmadan calistirin."
  ok "$ipa"
  shasum -a 256 "$ipa"
else

step "Paketler ve kripto cekirdegi"
flutter pub get >/dev/null
./tool/build_native_crypto.sh ios
ok "SecureChatCrypto.xcframework hazir"

step "Arsiv"
# `mapfile` bash 4 ile geldi; macOS hala bash 3.2 ile geliyor ve betik
# "mapfile: command not found" ile duruyordu. Dongu her iki surumde calisir.
defines=()
while IFS= read -r define; do
  defines+=("$define")
done < <(securechat_dart_defines)
# Flutter Release girdilerini ve eklentileri hazirlar. Imzali arsivi asagida
# Xcode olusturur, boylece Runner ve MessageNotification ayni takimi kullanir.
flutter build ios --release --config-only --no-codesign \
  --obfuscate \
  --split-debug-info="$project_directory/build/private_symbols/ios" \
  "${defines[@]}" \
  --dart-define=SECURECHAT_VOIP_TRACE="$trace"

archive="build/ios/archive/Runner.xcarchive"
provisioning_args=(
  -allowProvisioningUpdates
  -authenticationKeyPath "$key_file"
  -authenticationKeyID "$key_id"
  -authenticationKeyIssuerID "$issuer"
)
xcodebuild archive \
  -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
  -destination 'generic/platform=iOS' \
  -clonedSourcePackagesDirPath "$project_directory/build/ios/SourcePackages" \
  -archivePath "$archive" \
  "DEVELOPMENT_TEAM=$team_id" CODE_SIGN_STYLE=Automatic \
  "${provisioning_args[@]}"
[[ -d "$archive" ]] || die "Arsiv uretilmedi: $archive"
ok "$archive"

step "App Store imzali IPA (API anahtariyla)"
export_plist="$(mktemp -t elcim-export).plist"
cat > "$export_plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>teamID</key><string>$team_id</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
  <key>destination</key><string>export</string>
</dict>
</plist>
PLIST
rm -rf build/ios/ipa
# `-allowProvisioningUpdates` eksik sertifika ve profili API anahtariyla
# uretir; Xcode'da oturum acmaya gerek kalmaz.
xcodebuild -exportArchive \
  -archivePath "$archive" \
  -exportOptionsPlist "$export_plist" \
  -exportPath build/ios/ipa \
  "${provisioning_args[@]}" \
  || die "Ihracat basarisiz.

         'Cloud signing permission error' yaziyorsa anahtarin YETKISI
         yetmiyor: bulut imzalama (sertifika ve profil uretmek) icin
         App Store Connect API anahtari ADMIN erisimli olmali. App Manager
         yalniz YUKLEMEYE yetiyor. Anahtarin rolu sonradan degistirilemez;
         Users and Access > Integrations > Keys altinda Admin erisimli YENI
         bir anahtar uretip eskisini iptal edin.

         Alternatif: Xcode > Settings > Accounts'a Apple ID ile bir kez
         giris yapin; Xcode dagitim sertifikasini kendisi uretir ve bu
         betik yuklemeyi mevcut anahtarla yapar."

ipa="$(ls -t build/ios/ipa/*.ipa 2>/dev/null | head -1)"
[[ -n "$ipa" ]] || die "IPA uretilmedi."
ok "$ipa"
shasum -a 256 "$ipa"

step "IPA: Dart FFI simgeleri korunmus mu"
bash "$script_directory/verify_ios_ipa_symbols.sh" "$ipa"

if [[ "$upload" != "1" ]]; then
  step "Yukleme atlandi (--no-upload)"
  exit 0
fi

step "Dogrulama"
# Yuklemeden ONCE dogrulamak, Apple tarafinda reddedilecek bir arsivi
# dakikalarca yuklemekten kurtariyor.
xcrun altool --validate-app -f "$ipa" -t ios \
  --apiKey "$key_id" --apiIssuer "$issuer" \
  || die "Dogrulama basarisiz; yukleme yapilmadi."
ok "Arsiv gecerli"
fi

step "Yukleme"
# --upload-only also checks the exact existing IPA before contacting Apple.
if [[ "$upload_only" == "1" ]]; then
  bash "$script_directory/verify_ios_ipa_symbols.sh" "$ipa"
fi
xcrun altool --upload-app -f "$ipa" -t ios \
  --apiKey "$key_id" --apiIssuer "$issuer" \
  || die "Yukleme basarisiz."

# Calistigi kanitlanan kimligi sabitle: dizinde birden fazla anahtar varsa
# bir sonraki kosu hangisinin Admin oldugunu sormak zorunda kalmasin.
if [[ ! -e "$asc_directory/key_id" ]]; then
  printf '%s\n' "$key_id" > "$asc_directory/key_id" 2>/dev/null \
    && ok "Kimlik sabitlendi: $asc_directory/key_id"
fi
if [[ ! -e "$asc_directory/issuer_id" ]]; then
  printf '%s\n' "$issuer" > "$asc_directory/issuer_id" 2>/dev/null \
    && ok "Issuer sabitlendi: $asc_directory/issuer_id"
fi

cat <<'INFO'

    Yuklendi. App Store Connect tarafinda kalan adimlar:
      1. Build isleniyor (genelde 5-15 dakika). Bitince TestFlight'ta gorunur.
      2. Export compliance: sifreleme KULLANILIYOR, standart kriptografi
         istisnasi. Ilk build'de bir kez sorulur.
      3. Dahili test (kendi ekibin) incelemesizdir. HARICI test icin Beta App
         Review gerekiyor.
      4. SUNUCU: `APNS_VOIP_HOST` satirini dev.env'den SIL ve sunucuyu
         yeniden baslat. TestFlight derlemesi production APNs kullanir;
         sandbox satiri kalirsa aramalar BadDeviceToken alir.
INFO
