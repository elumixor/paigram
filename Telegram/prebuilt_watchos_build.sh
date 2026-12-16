#!/usr/bin/env bash
# Worker for the apple_prebuilt_watchos_application Bazel rule.
#
# Builds the tgwatch watch app via xcodebuild (device, Release, UNSIGNED), then
# — if a provisioning profile is supplied — codesigns the app and its nested
# frameworks with the watchkitapp provisioning profile and a matching identity,
# and finally zips the .app into the rule's output archive.
#
# The host ios_application embeds this archive under Watch/ and re-seals the host;
# it does NOT re-sign the watch app, so the watch signing must happen here.
#
# Args:
#   $1 source_path  Execroot-relative path to the committed in-repo snapshot
#                   (Telegram/WatchApp), which contains tgwatch.xcodeproj.
#   $2 output_zip   Path (declared by Bazel) to write the .app archive to
#   $3 api_id       TG_API_ID build setting
#   $4 api_hash     TG_API_HASH build setting
#   $5 identity     Codesigning identity (SHA1 hash); empty => derived from $6's cert
#   $6 profile      Path to the watchkitapp .mobileprovision; empty => unsigned build
#   $7 infoplist    Path (declared by Bazel) to copy the built Info.plist to
#   $8 versions_json versions.json (key 'app' => CFBundleShortVersionString)
#   $9 build_number CFBundleVersion
#   $10 watch_bundle_id  PRODUCT_BUNDLE_IDENTIFIER for xcodebuild (the watch app id,
#                   "<host>.watchkitapp"); empty => keep the project default. xcodebuild
#                   bakes it into CFBundleIdentifier (and signs with it); the Info.plist
#                   derives WKCompanionAppBundleIdentifier from it via
#                   $(PRODUCT_BUNDLE_IDENTIFIER:base), so no post-build plist patching.
#   $11 display_name CFBundleDisplayName to show on the watch; empty => keep the project's.
#   $12 app_icon     1024x1024 PNG replacing the snapshot's AppIcon; empty => keep the project's.
#   $13 glance_dir   Directory holding the PaiGlance sources (submodules/PaiGlance/Sources); the model,
#                   live source, store and the device key's format and checks are copied into PaiShared/,
#                   shared by the app and its PaiComplications widget extension. Empty => the snapshot must
#                   already carry them.
#
# The complications extension (PlugIns/PaiComplications.appex, "<watch id>.widget") is signed with
# WatchWidget.mobileprovision from the watch profile's directory; without it the extension is dropped.
# Both bundles get the keychain group "<team>.<watch id>" as their only (default) group: the app
# stores the glance there and the complications read it.
set -euo pipefail

SRC="$1"; OUT_ZIP="$2"; API_ID="$3"; API_HASH="$4"; IDENTITY="${5:-}"; PROFILE="${6:-}"; INFOPLIST_OUT="${7:-}"; VERSIONS_JSON="${8:-}"; BUILD_NUMBER="${9:-1}"; WATCH_BUNDLE_ID="${10:-}"; DISPLAY_NAME="${11:-}"; APP_ICON="${12:-}"; GLANCE_DIR="${13:-}"

if [ ! -e "$SRC/tgwatch.xcodeproj" ]; then
  echo "error: no tgwatch.xcodeproj at $SRC (re-sync the Telegram/WatchApp snapshot via tgwatch/tools/export-sources.sh)" >&2
  exit 1
fi

# Match the host app's version (rules_apple requires the embedded watch app's
# CFBundleShortVersionString/CFBundleVersion to equal the parent's).
MARKETING_VERSION="0.1"
if [ -n "$VERSIONS_JSON" ]; then
  MARKETING_VERSION="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['app'])" "$VERSIONS_JSON")"
fi

DD="$(mktemp -d)"
trap 'rm -rf "$DD"' EXIT

# Build from a writable copy so xcodebuild/SwiftPM never write into the (possibly
# in-repo, read-only) source tree — e.g. SwiftPM's Package.resolved or the workspace.
# The tree is small (~12M); a plain cp on each (uncached) build is acceptable.
WORKSRC="$DD/src"
mkdir -p "$WORKSRC"
cp -R "$SRC/." "$WORKSRC/"
if [ -n "$APP_ICON" ]; then
  cp "$APP_ICON" "$WORKSRC/tgwatch Watch App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
fi
if [ -n "$GLANCE_DIR" ]; then
  for f in PaiGlance.swift PaiGlanceSource.swift PaiGlanceStore.swift Base64URL.swift PaiDeviceKey.swift PaiChangeCheck.swift PaiGrant.swift PaiGrantFormat.swift PaiIDN.swift PaiAmount.swift; do
    cp "$GLANCE_DIR/$f" "$WORKSRC/PaiShared/$f"
  done
fi

xcodebuild \
  -project "$WORKSRC/tgwatch.xcodeproj" \
  -scheme "tgwatch Watch App" \
  -configuration Release \
  -destination 'generic/platform=watchOS' \
  -derivedDataPath "$DD" \
  -quiet \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  TG_API_ID="$API_ID" TG_API_HASH="$API_HASH" \
  MARKETING_VERSION="$MARKETING_VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  ${WATCH_BUNDLE_ID:+PAI_WATCH_BUNDLE_ID="$WATCH_BUNDLE_ID"} \
  build 1>&2

APP="$(find "$DD/Build/Products" -maxdepth 2 -name 'tgwatch Watch App.app' -type d | head -1)"
if [ -z "$APP" ]; then
  echo "error: built watch .app not found under $DD/Build/Products" >&2
  exit 1
fi

if [ -n "$DISPLAY_NAME" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $DISPLAY_NAME" "$APP/Info.plist"
fi

# Expose the watch app's Info.plist (the host reads it to verify the companion
# bundle-id linkage). Codesigning does not alter Info.plist content, so capture it now.
if [ -n "$INFOPLIST_OUT" ]; then
  cp "$APP/Info.plist" "$INFOPLIST_OUT"
fi

if [ -n "$IDENTITY" ] && [ -z "$PROFILE" ]; then
  echo "error: a signing identity was given but no provisioning profile (set --watchProvisioningProfile=<abs path>)" >&2
  exit 1
fi

# Sign the watch app whenever a provisioning profile is available. When no explicit
# identity is supplied, derive it from the certificate embedded in that profile, so
# the watch app is signed with the same distribution/development identity as the host
# app (resolved from the shared codesigning material) — required for App Store, where
# every nested bundle must carry the Apple submission certificate. Without a profile
# the app is left unsigned (the host does not re-sign it).
xattr -cr "$APP"
if [ -n "$PROFILE" ]; then
  ENTDIR="$(mktemp -d)"
  trap 'rm -rf "$DD" "$ENTDIR"' EXIT

  # Entitlements for one bundle from its profile: what Xcode would sign with (identity, team,
  # get-task-allow) plus the keychain group the app shares with its complications (PaiVault), and for
  # the app alone, after it so the shared one stays its default, the device key's own group
  # (PaiDeviceKeyStore), which no extension holds. The profile also carries wildcard keychain groups
  # and beta-reports-active; App Store Connect refuses a bundle whose signature claims those
  # (ITMS-90034, blamed on the host app).
  entitlements() { # profile out
    security cms -D -i "$1" > "$2.profile.plist"
    python3 - "$2.profile.plist" "$2" <<'PY'
import plistlib, sys
profile = plistlib.load(open(sys.argv[1], "rb"))
ents = profile.get("Entitlements")
if ents is None:
    sys.exit("error: provisioning profile has no Entitlements key")
keep = {"application-identifier", "com.apple.developer.team-identifier", "get-task-allow"}
out = {k: v for k, v in ents.items() if k in keep}
team = ents["com.apple.developer.team-identifier"]
bundle_id = ents["application-identifier"].split(".", 1)[1]
watch_id = bundle_id.removesuffix(".widget")
groups = [f"{team}.{watch_id}"]
if bundle_id == watch_id:
    groups.append(f"{team}.{watch_id}.devicekey")
out["keychain-access-groups"] = groups
plistlib.dump(out, open(sys.argv[2], "wb"))
PY
  }

  cp "$PROFILE" "$APP/embedded.mobileprovision"
  entitlements "$PROFILE" "$ENTDIR/app.entitlements"

  if [ -z "$IDENTITY" ]; then
    # The identity is the SHA-1 of the profile's first embedded certificate, which is
    # exactly how codesign / the keychain reference it. The matching private key must
    # be in the keychain (it is: the same cert signs the host app).
    IDENTITY="$(python3 -c "import sys,plistlib,subprocess,hashlib; d=plistlib.loads(subprocess.run(['security','cms','-D','-i',sys.argv[1]],capture_output=True).stdout); print(hashlib.sha1(d['DeveloperCertificates'][0]).hexdigest().upper())" "$APP/embedded.mobileprovision")"
    if [ -z "$IDENTITY" ]; then
      echo "error: could not derive a signing identity from the provisioning profile (no DeveloperCertificates): $PROFILE" >&2
      exit 1
    fi
    echo "note: signing watch app with identity $IDENTITY derived from $(basename "$PROFILE")" >&2
  fi

  # No secure timestamp, as Xcode signs iOS and watchOS bundles: App Store Connect rejects an ipa
  # whose embedded watch framework carries one (ITMS-90034, blamed on the host app).
  TS_FLAG="--timestamp=none"

  # Sign inside-out: nested frameworks and extensions first, then the app bundle.
  if [ -d "$APP/Frameworks" ]; then
    for fw in "$APP/Frameworks/"*; do
      [ -e "$fw" ] || continue
      codesign --force "$TS_FLAG" --sign "$IDENTITY" "$fw" 1>&2
    done
  fi
  WIDGET_PROFILE="$(dirname "$PROFILE")/WatchWidget.mobileprovision"
  for appex in "$APP/PlugIns/"*.appex; do
    [ -e "$appex" ] || continue
    if [ -f "$WIDGET_PROFILE" ]; then
      cp "$WIDGET_PROFILE" "$appex/embedded.mobileprovision"
      entitlements "$WIDGET_PROFILE" "$ENTDIR/widget.entitlements"
      codesign --force "$TS_FLAG" --sign "$IDENTITY" --entitlements "$ENTDIR/widget.entitlements" "$appex" 1>&2
    else
      echo "warning: no WatchWidget.mobileprovision next to $PROFILE; dropping $(basename "$appex") (no watch complications)" >&2
      rm -rf "$appex"
    fi
  done
  rmdir "$APP/PlugIns" 2>/dev/null || true
  codesign --force "$TS_FLAG" --sign "$IDENTITY" --entitlements "$ENTDIR/app.entitlements" "$APP" 1>&2
  codesign --verify --deep --strict "$APP" 1>&2
else
  echo "warning: no watch provisioning profile supplied; the watch app will be UNSIGNED and will be rejected by the App Store. Pass --watchProvisioningProfile, or build with codesigning material that includes the watchkitapp profile." >&2
fi

# $OUT_ZIP is execroot-relative; the action's cwd is the execroot, so do NOT cd
# (that would resolve $OUT_ZIP against the DerivedData dir). --keepParent makes the
# archive root the .app itself even when $APP is an absolute path.
# Extended attributes (com.apple.provenance and the like) would travel as AppleDouble "._*"
# sidecars in the zip; the host unzips them into the sealed bundles as unsigned files, and
# App Store Connect then rejects the whole ipa (ITMS-90034, blamed on the host app).
xattr -cr "$APP"
rm -f "$OUT_ZIP"
/usr/bin/ditto -c -k --norsrc --noextattr --noqtn --keepParent "$APP" "$OUT_ZIP"
