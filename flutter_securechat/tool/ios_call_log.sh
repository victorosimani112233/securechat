#!/usr/bin/env bash
# Bagli iPhone'dan arama teshis kaydini toplar, suzer ve GitHub'a gonderir
# (2026-11-04).
#
# Neden bu betik: `idevicesyslog` ve `flutter logs` bu iOS surumunde bos
# akiyor, calisan tek yol `log collect --device` + `log show`. Ustune iki
# ayri suzgec gerekiyor: Dart izleri (`[ws]`, `[voip]`, `[call]`) birlesik
# kayitta Flutter satirlari olarak, native izler (`[callkit]`) ise
# `com.elcim.app` alt sisteminde duruyor. Komutlari elle tasimak yerine
# burada duruyorlar.
#
# Kullanim:
#   ./tool/ios_call_log.sh              # son 20 dakika
#   ./tool/ios_call_log.sh 5m           # son 5 dakika
#
# Ortam:
#   IOS_CALL_LOG_NO_UPLOAD=1   kaydi GitHub'a gonderme, yalniz ekrana yaz
#
# Kayit `ios-build-logs` dalina `calls/<zaman>-<commit>.txt` olarak
# gonderilir (main'e dokunmaz); Linux tarafi oradan okur:
#   git fetch github-codemagic ios-build-logs
#   git show FETCH_HEAD:calls/<dosya>
set -euo pipefail

step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
ok()   { printf '\033[32m    OK\033[0m %s\n' "$1"; }
die()  { printf '\033[31m    HATA\033[0m %s\n' "$1" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || die "Bu betik macOS icin."

# 5 dakika kisa kaliyor: test ile toplama arasinda hep daha fazla geciyor.
window="${1:-20m}"
readonly public_url="${SECURECHAT_PUBLIC_REPO_URL:-https://github.com/victorosimani112233/securechat.git}"
readonly archive="${TMPDIR:-/tmp}/securechat-arama.logarchive"

github_remote() {
  local remote
  remote="$(git remote -v | awk '/victorosimani112233\/securechat/ {print $1; exit}')"
  if [[ -z "$remote" ]]; then
    remote="github"
    git remote add "$remote" "$public_url"
  fi
  echo "$remote"
}

step "Cihazdan toplama (son $window)"
# `log collect` arsivin var olmasina tahammul etmiyor.
rm -rf "$archive"
# Cihaz kaydi root ister; parola sorulabilir.
sudo log collect --device --last "$window" --output "$archive" >/dev/null \
  || die "Toplama basarisiz. iPhone USB ile bagli ve kilidi acik olmali.
         Birden fazla cihaz varsa: sudo log collect --device-udid <UDID> ..."
ok "$archive"

log_directory="${TMPDIR:-/tmp}/securechat-ios-calls"
mkdir -p "$log_directory"
log_file="$log_directory/$(date +%Y%m%d-%H%M%S).txt"

{
  echo "# ios_call_log.sh $window"
  echo "# $(date '+%Y-%m-%d %H:%M:%S %z'), $(sw_vers -productVersion 2>/dev/null)"
  echo "# commit $(git rev-parse --short HEAD 2>/dev/null)"
  echo
  echo "## Dart izleri"
  # Yuklem KULLANILMAZ: `process == "Runner"` native satirlari disarida
  # birakiyor, bu yuzden suzgec duz metin uzerinden.
  log show "$archive" --style compact \
    | grep -E '\[ws\]|\[voip\]|\[call\]|\[call-e2ee\]|PUSH-FAIL' \
    || echo "(satir yok)"
  echo
  echo "## Native izler (com.elcim.app)"
  log show "$archive" --style compact \
    --predicate 'subsystem == "com.elcim.app"' || echo "(satir yok)"
} > "$log_file"

step "Kayit"
cat "$log_file"
echo
ok "$log_file"

if [[ "${IOS_CALL_LOG_NO_UPLOAD:-0}" == "1" ]]; then
  exit 0
fi

step "GitHub'a gonderme"
upload() {
  local remote branch="ios-build-logs" parent="" name blob tree commit index_dir
  remote="$(github_remote)" || return 1
  name="calls/$(basename "$log_file" .txt)-$(git rev-parse --short HEAD).txt"
  if git fetch --quiet "$public_url" "$branch" 2>/dev/null; then
    parent="$(git rev-parse FETCH_HEAD)"
  fi
  blob="$(git hash-object -w "$log_file")" || return 1
  index_dir="$(mktemp -d)"
  (
    export GIT_INDEX_FILE="$index_dir/index"
    if [[ -n "$parent" ]]; then git read-tree "$parent"; else git read-tree --empty; fi
    git update-index --add --cacheinfo "100644,$blob,$name"
    git write-tree
  ) > "$index_dir/tree" || { rm -rf "$index_dir"; return 1; }
  tree="$(cat "$index_dir/tree")"
  rm -rf "$index_dir"
  commit="$(
    GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-$(git config user.name || echo ios-call-log)}" \
    GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-$(git config user.email || echo ios-call-log@localhost)}" \
    GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-$(git config user.name || echo ios-call-log)}" \
    GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-$(git config user.email || echo ios-call-log@localhost)}" \
    git commit-tree "$tree" ${parent:+-p "$parent"} -m "log: arama kaydi ($(git rev-parse --short HEAD))"
  )" || return 1
  # `--quiet` YOK ve cikti yakalanmaz: Git'in kullanici adi/jeton istemi
  # gorunmezse kullanici neden gonderilemedigini anlamiyor.
  git push "$remote" "$commit:refs/heads/$branch" || return 1
  printf '%s' "$name" > "$name_file"
}

name_file="$(mktemp)"
if upload; then
  ok "$(cat "$name_file")"
  echo "         Claude'a \"arama kaydina bak\" demen yeterli."
else
  cat <<INFO
    Gonderilemedi: bu Mac'te GitHub yazma kimligi yok.

    Bir kez kurmak yeter, sonra her kosu kendiliginden gonderir:
      brew install gh && gh auth login     # tarayicidan onay, en kolay yol
    Jetonla yapacaksan: github.com > Settings > Developer settings >
    Personal access tokens > Fine-grained, yalniz bu depo, Contents: write.
    Sonra bir kez it, Git jetonu anahtar zincirine yazar:
      git push https://github.com/victorosimani112233/securechat.git HEAD:refs/heads/ios-build-logs
      # kullanici adi: GitHub kullanici adin, parola: jeton

    Simdilik su dosyayi yapistirmak da yeter: $log_file
INFO
fi
rm -f "$name_file"
