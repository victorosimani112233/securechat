#!/usr/bin/env bash
# Mac'teki kosu ciktisini `mac-cikti.txt` olarak GitHub'daki main'e gonderir.
#
#   ./tool/mac_cikti_gonder.sh                 # mevcut mac-cikti.txt'yi gonder
#   ./tool/mac_cikti_gonder.sh cikti.log       # once bu dosyayi kopyala
#   ./tool/mac_cikti_gonder.sh --pano          # macOS panosundan al (pbpaste)
#   ./tool/ios_testflight.sh 2>&1 | ./tool/mac_cikti_gonder.sh -
#
# Dal ayrildiysa -- uzakta yeni commit varken yerelde de commit atildiysa --
# betik YALNIZ mac-cikti.txt'ye dokunan yerel commitleri atar ve uzagi esas
# alir. Baska bir dosyaya dokunan yerel commit ya da kirli calisma agaci
# varsa durur; is kaybetmektense durmak yeglenir. Cikti her durumda once
# gecici bir dosyaya yedeklenir.
#
# Renk kodlari temizlenir: dosyayi Linux tarafi duz metin olarak okuyor.
set -euo pipefail

ok()   { printf '\033[32mOK\033[0m   %s\n' "$1"; }
die()  { printf '\033[31mHATA\033[0m %s\n' "$1" >&2; exit 1; }

script_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_directory="$(cd "$script_directory/.." && pwd)"
cd "$project_directory"

target="mac-cikti.txt"
source_argument="${1:-}"

case "$source_argument" in
  "")        ;;  # mevcut dosya kullanilir
  "-")       cat > "$target" ;;
  "--pano")  command -v pbpaste >/dev/null || die "pbpaste yok (bu macOS degil)."
             pbpaste > "$target" ;;
  *)         [[ -r "$source_argument" ]] || die "Okunamadi: $source_argument"
             cp "$source_argument" "$target" ;;
esac

[[ -s "$target" ]] || die "$target bos. Once ciktiyi icine koyun:
     ./tool/ios_testflight.sh 2>&1 | tee $target
     ya da: ./tool/mac_cikti_gonder.sh --pano"

# Panodan gelen icerik cogu zaman yalniz KOMUT satiri oluyor: kullanici
# komutu secip kopyaliyor, ciktiyi degil. Bes satirdan kisa bir dosya
# neredeyse her zaman budur ve karsi tarafa bos bir tur yaptiriyor.
lines="$(wc -l < "$target" | tr -d ' ')"
if (( lines < 5 )) && [[ "${2:-}" != "--zorla" ]]; then
  printf 'Dosyada yalniz %s satir var:\n' "$lines" >&2
  sed 's/^/  | /' "$target" >&2
  die "Bu bir kosu ciktisina benzemiyor; gondermedim.
     Terminalde Cmd+A ile TUMUNU secip Cmd+C yapin, sonra tekrar deneyin.
     Daha saglami, komutu calistirirken yazdirmak:
       ./tool/ios_testflight.sh 2>&1 | tee $target
     Gercekten bu kisa metni gondermek istiyorsaniz: $0 ${1:---pano} --zorla"
fi

# Renk kodlarini at.
sed $'s/\033\\[[0-9;]*m//g' "$target" > "$target.tmp" && mv "$target.tmp" "$target"

backup="$(mktemp "${TMPDIR:-/tmp}/mac-cikti.XXXXXX")"
cp "$target" "$backup"
ok "cikti yedeklendi: $backup ($(wc -l < "$target" | tr -d ' ') satir)"

# Hedef depo: ortam > depodaki github uzagi > bilinen adres.
url="${SECURECHAT_MAC_CIKTI_URL:-}"
if [[ -z "$url" ]]; then
  url="$(git remote -v | awk '/victorosimani112233\/securechat/ {print $2; exit}')"
  url="${url:-https://github.com/victorosimani112233/securechat.git}"
fi

repository_root="$(git rev-parse --show-toplevel)"
relative_path="${project_directory#"$repository_root"/}/$target"

# Calisma agacinda cikti disinda degisiklik varsa dokunma.
dirty="$(git status --porcelain --untracked-files=no | awk '{print $2}' | grep -v "^$relative_path$" || true)"
[[ -z "$dirty" ]] || die "Calisma agacinda baska degisiklikler var:
$dirty
     Once onlari commitleyin ya da `git stash` ile saklayin."

git fetch --quiet "$url" main || die "GitHub'dan cekilemedi."

extra="$(git log --oneline FETCH_HEAD..HEAD)"
if [[ -n "$extra" ]]; then
  touched="$(git diff --name-only FETCH_HEAD...HEAD | sort -u)"
  if [[ "$touched" == "$relative_path" ]]; then
    git reset --quiet --hard FETCH_HEAD
    ok "ayrilan yerel cikti commitleri atildi, uzak esas alindi"
  else
    die "Yerelde uzakta olmayan commitler var ve yalniz ciktiya dokunmuyorlar:
$extra
     Dokunulan dosyalar:
$touched
     Bunlari kaybetmemek icin durdum; ne yapmak istediginizi soyleyin."
  fi
else
  git merge --quiet --ff-only FETCH_HEAD 2>/dev/null || true
fi

cp "$backup" "$target"
git add -- "$target"
if git diff --cached --quiet; then
  ok "degisiklik yok; gonderilecek bir sey bulunamadi"
  exit 0
fi

author=()
git config user.email >/dev/null 2>&1 || author=(-c user.name=mac -c user.email=mac@elcim.local)
git ${author[@]+"${author[@]}"} commit --quiet -m "chore: mac cikti $(date '+%Y-%m-%d %H:%M')"

git push --quiet "$url" HEAD:main || die "Push reddedildi.

     Kullanici adi/parola sorduysa: GitHub parola kabul etmiyor, Personal
     Access Token gerekiyor. Ugrasmak istemezseniz ciktiyi dogrudan
     sohbete yapistirin:  tail -40 $target"

ok "gonderildi: $(git rev-parse --short HEAD)"
printf '\nLinux tarafi artik okuyabilir.\n'
