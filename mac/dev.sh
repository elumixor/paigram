#!/bin/bash
# Test the production SwiftUI views without starting Telegram or interacting with the desktop.
set -euo pipefail
cd "$(dirname "$0")"
if [[ "${1:-}" == native ]]; then
    shift
    exec bash Tools/native.sh "$@"
fi
if [[ "${1:-}" == switcher ]]; then
    shift
    exec python3 Tools/switcher.py "$@"
fi
work=$(mktemp -d)
trap 'unlink "$work/check" 2>/dev/null || true; rmdir "$work"' EXIT
swiftc -D PAIGRAM_DEV -target arm64-apple-macos13 -parse-as-library \
    PaigramService.swift PaigramViews.swift Tools/Check.swift -o "$work/check"
"$work/check" "$@"
