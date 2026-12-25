#!/bin/bash
# Apply the Paigram changes to a dedicated TelegramSwift checkout and produce a local Mac app.
set -euo pipefail
export PATH="/opt/homebrew/bin:$PATH"
export CMAKE_POLICY_VERSION_MINIMUM=3.5
here=$(cd "$(dirname "$0")" && pwd)
cd "${1:?Pass a dedicated TelegramSwift checkout with its submodules}"
base=579cebbf0c01fd41b712eff3647fa7f69db9665d
if ! git apply --reverse --check --unidiff-zero "$here/telegram.patch" 2>/dev/null; then
    if [[ "$(git rev-parse HEAD)" != "$base" ]]; then
        echo "Expected TelegramSwift $base" >&2
        exit 1
    fi
    [[ -z "$(git status --porcelain --ignore-submodules)" ]] || { echo "Use a clean checkout" >&2; exit 1; }
    git apply --unidiff-zero "$here/telegram.patch"
fi
cp "$here"/Paigram*.swift Telegram-Mac/
cp "$here/Config.swift" packages/ApiCredentials/Sources/ApiCredentials/
if [[ ! -f core-xprojects/webrtc/build/webrtc/libmac_framework_objc_static.a ||
      ! -f core-xprojects/tde2e/build/tde2e/lib/libtde2e.a ||
      ! -f submodules/tgcalls/SharedHeaders/webrtc/api/candidate.h ]]; then
    caffeinate -i bash scripts/configure_frameworks.sh
fi
caffeinate -i xcodebuild -workspace Telegram-Mac.xcworkspace -scheme Release -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$HOME/Library/Developer/Xcode/DerivedData/Paigram" \
    -jobs 6 CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES SWIFT_OPTIMIZATION_LEVEL=-Onone \
    SWIFT_COMPILATION_MODE=incremental COMPILER_INDEX_STORE_ENABLE=NO DEBUG_INFORMATION_FORMAT=dwarf \
    GCC_OPTIMIZATION_LEVEL=0 ENABLE_USER_SCRIPT_SANDBOXING=NO build
"$here/package.sh"
