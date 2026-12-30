#!/bin/bash
# Builds what Greenroom Lab bundles for "This Mac" (spec R54), for this Mac's own processor:
#   .build/this-mac/grlab                      the agent (release)
#   .build/this-mac/GreenroomLabHelper.app     the session helper (Release), its bundle id the installed one + .thismac,
#                                              so it never shares permissions with an installed agent's helper
# The Lab app's build copies both into Contents/Helpers. They must be copied as they are: signing them again (or
# `codesign --deep` on Lab) would drop the helper's entitlements.
# Signed with the identity Xcode is signing Lab with, else the first "Apple Development" one (so the permissions
# survive rebuilds), else ad hoc (grant them again after every rebuild).
# Does nothing when nothing it builds from has changed. Its derived data is removed after the copy; cargo's is kept.
set -euo pipefail
cd "$(dirname "$0")/../.."          # repo root
ROOT="$PWD"
AGENT="$ROOT/Lab/Agent"
OUT="$ROOT/.build/this-mac"
DD="$ROOT/.build/this-mac-derived"
LOG="$ROOT/.build/this-mac.log"
mkdir -p "$OUT"
fail() { echo "THIS MAC BUILD FAILED: $1" >&2; [ -f "$LOG" ] && { grep -E "error(\[|:)" "$LOG" | head -20; tail -15 "$LOG"; } >&2; exit 1; }

if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then ARCH=arm64 TRIPLE=aarch64-apple-darwin; else ARCH=x86_64 TRIPLE=x86_64-apple-darwin; fi
INSTALLED_ID="$(sed -n 's/^ *PRODUCT_BUNDLE_IDENTIFIER: *\([^ ]*\.helper\) *$/\1/p' "$AGENT/helper/project.yml" | head -1)"
[ -n "$INSTALLED_ID" ] || fail "no helper bundle id in helper/project.yml"
BUNDLE_ID="$INSTALLED_ID.thismac"

IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ] || [ "$IDENTITY" = "-" ]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ { print $2; exit }')"
fi
IDENTITY="${IDENTITY:--}"

# Everything the two are built from: the agent, the helper, and the files helper/project.yml compiles from elsewhere.
stamp() {
  {
    echo "$ARCH $BUNDLE_ID $IDENTITY"
    {
      find "$AGENT/Cargo.toml" "$AGENT/Cargo.lock" "$AGENT/src" "$AGENT/web" "$AGENT/helper/project.yml" \
           "$AGENT/helper/Sources" "$AGENT/helper/Resources" "$AGENT/helper/Support" "$ROOT/Lab/scripts/build-this-mac.sh" -type f
      sed -n 's/^ *- path: *\(\.\.\/[^ #]*\).*/\1/p' "$AGENT/helper/project.yml" | while read -r p; do
        [ -f "$AGENT/helper/$p" ] && echo "$AGENT/helper/$p"
      done
    } | LC_ALL=C sort -u | tr '\n' '\0' | xargs -0 shasum
  } | shasum | cut -d' ' -f1
}
NOW="$(stamp)"
if [ "$(cat "$OUT/stamp" 2>/dev/null || true)" = "$NOW" ] && [ -x "$OUT/grlab" ] && [ -d "$OUT/GreenroomLabHelper.app" ]; then
  echo "This Mac: up to date"
  exit 0
fi
rm -f "$OUT/stamp"

# An Xcode build phase calls this: its build settings must not reach cargo or the inner xcodebuild.
# shellcheck disable=SC1091
[ -f "$HOME/.cargo/env" ] && source "$HOME/.cargo/env"
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
clean() {
  env -i HOME="$HOME" USER="${USER:-$(id -un)}" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" MACOSX_DEPLOYMENT_TARGET=14.0 \
    ${DEVELOPER_DIR:+DEVELOPER_DIR="$DEVELOPER_DIR"} "$@"
}

echo "This Mac: building grlab ($ARCH)"
( cd "$AGENT" && clean cargo build --release -p labagent --bin grlab --target "$TRIPLE" ) >"$LOG" 2>&1 || fail "cargo build"

echo "This Mac: building the helper ($ARCH)"
( cd "$AGENT/helper" && clean xcodegen generate --spec project.yml ) >"$LOG" 2>&1 || fail "xcodegen generate"
trap 'rm -rf "$DD"' EXIT
clean xcodebuild build -project "$AGENT/helper/LabAgentHelper.xcodeproj" -scheme grlab-helper -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$DD" ARCHS="$ARCH" ONLY_ACTIVE_ARCH=NO \
  PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" CODE_SIGNING_ALLOWED=NO >"$LOG" 2>&1 || fail "helper Release build"
APP="$DD/Build/Products/Release/GreenroomLabHelper.app"
[ -d "$APP" ] || fail "helper app missing at $APP"

rm -rf "$OUT/grlab" "$OUT/GreenroomLabHelper.app"
ditto "$APP" "$OUT/GreenroomLabHelper.app"
cp "$AGENT/target/$TRIPLE/release/grlab" "$OUT/grlab"
chmod 755 "$OUT/grlab"
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$OUT/GreenroomLabHelper.app/Contents/Info.plist")" = "$BUNDLE_ID" ] \
  || fail "the helper's bundle id is not $BUNDLE_ID"

codesign --force --timestamp=none --options runtime --sign "$IDENTITY" "$OUT/grlab" >"$LOG" 2>&1 || fail "signing grlab"
codesign --force --timestamp=none --options runtime --entitlements "$AGENT/helper/Support/helper.entitlements" \
  --sign "$IDENTITY" "$OUT/GreenroomLabHelper.app" >"$LOG" 2>&1 || fail "signing the helper"
codesign --verify --strict "$OUT/GreenroomLabHelper.app" >"$LOG" 2>&1 || fail "the helper's signature does not verify"

echo "$NOW" > "$OUT/stamp"
if [ "$IDENTITY" = "-" ]; then echo "This Mac: signed ad hoc (permissions must be granted again after a rebuild)"; fi
echo "This Mac: built in $OUT"
