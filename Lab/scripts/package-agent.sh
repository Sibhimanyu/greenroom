#!/bin/bash
# Packages the Greenroom Lab tester-device agent for the one-line installer (docs/lab/install.sh).
#   1. grlab, release, universal (arm64 + x86_64, joined with lipo)
#   2. GreenroomLabHelper.app, Release build (xcodegen + xcodebuild, own derived data .build/LabHelperReleaseDerivedData)
#   3. .build/lab-agent/grlab-macos-<version>.tar.gz  (grlab + GreenroomLabHelper.app)  and  .sha256
# <version> comes from Lab/Agent/Cargo.toml. Uses tar and ditto only (hdiutil and create-dmg are blocked on this Mac).
#
# Signing: the helper is built with the project's own settings (automatic signing, team R5H6Z6H9Y7), which picks the
# "Apple Development" identity in the login keychain. A development signature keeps a stable designated requirement, so
# the privacy permissions testers grant (Screen Recording, Camera, ...) survive an upgrade. If that signing fails
# (no identity, no network for provisioning) the script falls back to an AD-HOC signature and says so; with ad-hoc
# the permissions must be granted again after every upgrade. Neither is notarised: the installer is fetched with curl,
# which adds no quarantine flag, so Gatekeeper does not assess it.
# grlab itself is signed ad-hoc (cargo/the linker does that on arm64).
set -euo pipefail
cd "$(dirname "$0")/../.."          # repo root
ROOT="$PWD"
AGENT="$ROOT/Lab/Agent"
OUT="$ROOT/.build/lab-agent"
DD="$ROOT/.build/LabHelperReleaseDerivedData"
LOG="$ROOT/.build/lab-package.log"
mkdir -p "$ROOT/.build" "$OUT"
fail() { echo "PACKAGE FAILED: $1" >&2; [ -f "$LOG" ] && tail -15 "$LOG" >&2; exit 1; }
# shellcheck disable=SC1091
source "$HOME/.cargo/env"
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"

VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' "$AGENT/Cargo.toml" | head -1)"
[ -n "$VERSION" ] || fail "no version in Lab/Agent/Cargo.toml"
NAME="grlab-macos-$VERSION"
echo "Packaging grlab $VERSION"

# 1. grlab, universal
for t in aarch64-apple-darwin x86_64-apple-darwin; do
  rustup target list --installed | grep -qx "$t" || rustup target add "$t"
  echo "  cargo build --release ($t)"
  ( cd "$AGENT" && cargo build --release -p labagent --features release-build --bin grlab --target "$t" --quiet ) >"$LOG" 2>&1 || fail "cargo build $t"
done
STAGE="$OUT/stage/$NAME"
rm -rf "$OUT/stage"; mkdir -p "$STAGE"
lipo -create "$AGENT/target/aarch64-apple-darwin/release/grlab" "$AGENT/target/x86_64-apple-darwin/release/grlab" -output "$STAGE/grlab"
chmod 755 "$STAGE/grlab"
codesign --force --sign - "$STAGE/grlab" >"$LOG" 2>&1 || fail "ad-hoc codesign of grlab"

# 2. the helper app
[ -f "$AGENT/target/universal/liblabpairing.a" ] || "$AGENT/pairing-ffi/build-universal.sh" >"$LOG" 2>&1 || fail "pairing-ffi build"
( cd "$AGENT/helper" && xcodegen generate --spec project.yml ) >"$LOG" 2>&1 || fail "xcodegen generate"
build_helper() {
  rm -rf "$DD"
  ( cd "$AGENT/helper" && xcodebuild build -project LabAgentHelper.xcodeproj -scheme grlab-helper -configuration Release \
      -destination 'generic/platform=macOS' -derivedDataPath "$DD" ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" "$@" ) >"$LOG" 2>&1
}
SIGNING="Apple Development (automatic signing)"
echo "  xcodebuild Release (GreenroomLabHelper.app)"
if ! build_helper; then
  echo "  automatic signing failed; building the helper with an ad-hoc signature instead"
  build_helper CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= || fail "helper Release build"
  SIGNING="ad-hoc (permissions must be re-granted after each upgrade)"
fi
APP="$DD/Build/Products/Release/GreenroomLabHelper.app"
[ -d "$APP" ] || fail "helper app missing at $APP"
ditto "$APP" "$STAGE/GreenroomLabHelper.app"
codesign --verify --deep --strict "$STAGE/GreenroomLabHelper.app" >"$LOG" 2>&1 || fail "helper signature does not verify"

# 3. tarball + checksum (ditto --norsrc/--noextattr keeps AppleDouble files out; COPYFILE_DISABLE for tar)
TARBALL="$OUT/$NAME.tar.gz"
rm -f "$TARBALL" "$TARBALL.sha256"
COPYFILE_DISABLE=1 tar -C "$OUT/stage/$NAME" -czf "$TARBALL" grlab GreenroomLabHelper.app
( cd "$OUT" && shasum -a 256 "$NAME.tar.gz" > "$NAME.tar.gz.sha256" )
rm -rf "$OUT/stage"

echo
tmp="$(mktemp -d)"; tar -xzf "$TARBALL" -C "$tmp"; echo "grlab archs: $(lipo -archs "$tmp/grlab")"; rm -rf "$tmp"
echo "helper signing: $SIGNING"
echo "tarball: $TARBALL ($(du -h "$TARBALL" | cut -f1))"
echo "sha256:  $(cut -d' ' -f1 "$TARBALL.sha256")"
echo "$VERSION" > "$OUT/VERSION"
