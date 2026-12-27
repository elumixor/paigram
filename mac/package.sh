#!/bin/bash
# Package a local Apple Silicon build. Never touch the installed Telegram or copy its session.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
source_app="${1:-$HOME/Library/Developer/Xcode/DerivedData/Paigram/Build/Products/Release/Telegram.app}"
destination="${2:-$HOME/Applications/Paigram.app}"
[[ -x "$source_app/Contents/MacOS/Telegram" ]] || { echo "Missing Telegram executable" >&2; exit 1; }
[[ "$destination" == */Paigram.app && ! -e "$destination" ]] || { echo "Choose an unused Paigram.app path" >&2; exit 1; }
mkdir -p "$(dirname "$destination")"
work=$(mktemp -d "$(dirname "$destination")/.paigram.XXXXXX")
trap 'trash "$work"' EXIT
app="$work/Paigram.app"
# Sharing and intent extensions require a provisioned app group.
rsync -a --exclude='/Contents/PlugIns' --exclude='/Contents/Extensions' "$source_app/" "$app/"
mkdir "$work/icon"
xcrun actool "$root/Telegram/Telegram-iOS/Telegram.icon" --app-icon Telegram --platform macosx \
    --minimum-deployment-target 13.0 --compile "$work/icon" --output-partial-info-plist "$work/icon.plist" >/dev/null
cp "$root/Telegram/Telegram-iOS/Telegram.icon/Assets/Pai.svg" "$app/Contents/Resources/PaigramStatus.svg"
cp "$work/icon/Telegram.icns" "$app/Contents/Resources/Paigram.icns"
python3 - "$app/Contents" "$root/build-system/paigram.json" <<'PY'
import json, plistlib, sys
from pathlib import Path
contents = Path(sys.argv[1])
info = contents / "Info.plist"
plist = plistlib.loads(info.read_bytes())
if plist['CFBundleIdentifier'] != 'com.elumixor.paigram.mac':
    raise SystemExit("Unexpected bundle identifier")
config = json.loads(Path(sys.argv[2]).read_text())
plist.update(CFBundleName="Paigram", CFBundleDisplayName="Paigram", CFBundleIconFile="Paigram.icns",
             PaigramApiId=int(config['api_id']), PaigramApiHash=config['api_hash'], PaigramTeam=config['team_id'],
             SUEnableAutomaticChecks=False, SUFeedURL="")
plist.pop("CFBundleIconName", None)
for path in contents.glob('Resources/*.lproj/InfoPlist.strings'):
    import subprocess
    data = plistlib.loads(subprocess.check_output(['plutil', '-convert', 'xml1', '-o', '-', path]))
    for key in ('CFBundleDisplayName', 'CFBundleName'):
        if key in data: data[key] = 'Paigram'
    path.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_BINARY))
info.write_bytes(plistlib.dumps(plist))
PY
identity="${PAIGRAM_MAC_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')}"
codesign --force --deep --timestamp=none --sign "${identity:--}" "$app"
codesign --verify --deep --strict "$app"
mv "$app" "$destination"
echo "$destination"
