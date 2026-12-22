#!/usr/bin/env bash
# Check the EXPORTED IPA, after distribution stripping, before uploading it.
# Does not install the app, modify the archive, or access account data.
set -euo pipefail
[[ $# == 1 && -f "$1" ]] || { echo "Usage: $0 path/to/app.ipa" >&2; exit 2; }
script_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
python3 - "$1" "$script_directory/../native/securechat_crypto/include/securechat_crypto.h" \
    "$script_directory/../ios/Flutter/AppVersion.xcconfig" <<'PY'
import pathlib
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile

ipa, header, version_config = map(pathlib.Path, sys.argv[1:])
config = version_config.read_text()
def setting(name):
    values = re.findall(r'^[ \t]*' + name + r'[ \t]*=[ \t]*([0-9]+(?:\.[0-9]+)*)[ \t]*$', config, re.M)
    if len(values) != 1:
        sys.exit(f'Expected one numeric {name} in {version_config.name}.')
    return values[0]

expected = (setting('FLUTTER_BUILD_NAME'), setting('FLUTTER_BUILD_NUMBER'))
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
    if info.get('UIDeviceFamily') != [1]:
        sys.exit('Runner must target iPhone only. Check TARGETED_DEVICE_FAMILY in Xcode.')
    app = pathlib.PurePosixPath(infos[0]).parent
    targets = [('Runner', info)]
    for target in ['MessageNotification', 'ShareExtension', 'ScreenBroadcast']:
        entry = str(app / f'PlugIns/{target}.appex/Info.plist')
        if entry not in archive.namelist():
            sys.exit(f'{target} is missing from the exported IPA.')
        targets.append((target, plistlib.loads(archive.read(entry))))
    share = dict(targets)['ShareExtension']
    if (share.get('NSExtension', {}).get('NSExtensionPointIdentifier') != 'com.apple.share-services'
            or not info.get('ShareGroup', '').startswith('group.')
            or share.get('ShareGroup') != info['ShareGroup']):
        sys.exit('ShareExtension must register as a share service and use the same App Group as Runner.')
    broadcast = dict(targets)['ScreenBroadcast']
    replay = broadcast.get('NSExtension', {})
    if (replay.get('NSExtensionPointIdentifier') != 'com.apple.broadcast-services-upload'
            or replay.get('RPBroadcastProcessMode') != 'RPBroadcastProcessModeSampleBuffer'
            or replay.get('NSExtensionPrincipalClass') != 'ScreenBroadcast.SampleHandler'
            or info.get('RTCAppGroupIdentifier') != info['ShareGroup']
            or broadcast.get('ShareGroup') != info['ShareGroup']
            or info.get('RTCScreenSharingExtension') != info.get('CFBundleIdentifier', '') + '.broadcast'
            or broadcast.get('CFBundleIdentifier') != info.get('RTCScreenSharingExtension')):
        sys.exit('ScreenBroadcast must match Runner, ReplayKit sample buffers and the WebRTC App Group.')
    for target, plist in targets:
        version = plist.get('CFBundleShortVersionString')
        build = plist.get('CFBundleVersion')
        if (version, build) != expected:
            sys.exit(f'{target}: IPA {version} ({build}), expected {expected[0]} ({expected[1]}). '
                     'Rebuild with ./tool/ios_testflight.sh before uploading.')
    for target, bundle in [('Runner', app), ('ScreenBroadcast', app / 'PlugIns/ScreenBroadcast.appex')]:
        path = str(bundle / 'PrivacyInfo.xcprivacy')
        if path not in archive.namelist():
            sys.exit(f'{target} is missing PrivacyInfo.xcprivacy.')
        manifest = plistlib.loads(archive.read(path))
        entries = manifest.get('NSPrivacyAccessedAPITypes', [])
        for category, reason in [('FileTimestamp', 'C617.1'), ('SystemBootTime', '35F9.1')]:
            if not any(item.get('NSPrivacyAccessedAPIType') == 'NSPrivacyAccessedAPICategory' + category
                       and reason in item.get('NSPrivacyAccessedAPITypeReasons', []) for item in entries):
                sys.exit(f'{target}: PrivacyInfo.xcprivacy is missing {reason} for {category}.')
    print(f'IPA version OK: Runner, MessageNotification, ShareExtension and ScreenBroadcast {expected[0]} ({expected[1]})')
    executable = info['CFBundleExecutable']
    if '/' in executable or executable in ('.', '..'):
        sys.exit('Invalid CFBundleExecutable.')
    member = str(app / executable)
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
