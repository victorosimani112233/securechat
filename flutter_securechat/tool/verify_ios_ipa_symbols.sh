#!/usr/bin/env bash
# Check the EXPORTED IPA, after distribution stripping, before uploading it.
# Does not install the app, modify the archive, or access account data.
set -euo pipefail
[[ $# == 1 && -f "$1" ]] || { echo "Usage: $0 path/to/app.ipa" >&2; exit 2; }
script_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
python3 - "$1" "$script_directory/../native/securechat_crypto/include/securechat_crypto.h" <<'PY'
import pathlib
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile

ipa, header = map(pathlib.Path, sys.argv[1:])
required = set(re.findall(r'\b(sc_[a-z_0-9]+)\s*\(', header.read_text()))
if not required:
    sys.exit('Crypto ABI header has no symbols; verification cannot proceed.')
required |= {'sqlite3_key', 'sqlite3_open_v2', 'sqlite3_prepare_v2',
             'sqlite3_step', 'sqlite3_close_v2', 'sqlite3_libversion'}
with zipfile.ZipFile(ipa) as archive, tempfile.TemporaryDirectory(prefix='elcim-ipa-check-') as directory:
    infos = [p for p in archive.namelist()
             if re.fullmatch(r'Payload/[^/]+\.app/Info\.plist', p)]
    if len(infos) != 1:
        sys.exit('IPA must contain exactly one main app Info.plist.')
    info = plistlib.loads(archive.read(infos[0]))
    executable = info['CFBundleExecutable']
    if '/' in executable or executable in ('.', '..'):
        sys.exit('Invalid CFBundleExecutable.')
    member = str(pathlib.PurePosixPath(infos[0]).parent / executable)
    binary = pathlib.Path(directory) / executable
    binary.write_bytes(archive.read(member))
    result = subprocess.run(['xcrun', 'dyld_info', '-exports', str(binary)],
                            text=True, capture_output=True)
    if result.returncode:
        sys.exit('Cannot inspect IPA exports with xcrun dyld_info: ' + result.stderr)
    # Check dynamic exports, not strings or dSYM names. Imported references
    # to the system SQLite library do not satisfy this check.
    exported = set(re.findall(r'\b_((?:sc_|sqlite3_)[a-zA-Z0-9_]+)\b', result.stdout))
    missing = sorted(required - exported)
    if missing:
        sys.exit('IPA is missing required native exports: ' + ', '.join(missing))
    print('IPA native exports OK: ' + str(len(required)) + ' symbols; version ' +
          str(info.get('CFBundleShortVersionString', '?')) + ' (' +
          str(info.get('CFBundleVersion', '?')) + ')')
PY
