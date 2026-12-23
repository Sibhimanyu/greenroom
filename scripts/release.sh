#!/bin/bash
# The whole release ritual in one command:
#   scripts/release.sh 0.3.1 "notes.md" [--critical <minimum-build>]
# --critical marks this release critical and sets Sparkle minimumAutoupdateVersion
# to the given CFBundleVersion (build number); it does not enforce a server minimum.
# - bumps MARKETING_VERSION / CURRENT_PROJECT_VERSION in project.yml
# - Release build, signature verify, ditto zip, round-trip verify
# - EdDSA-signs the zip and regenerates docs/appcast.xml (Sparkle),
#   so installed copies self-update
# - packages the drag-to-install DMG (scripts/make-dmg.sh)
# - commits the bump + appcast, publishes the GitHub release with the zip
#   and the DMG, and only then pushes main (the feed and the site)
#
# Requires: xcodegen, gh (authed), (create-dmg and Pillow only for a
# styled DMG, GREENROOM_DMG_STYLE=styled), the Sparkle EdDSA private key in the login Keychain
# (generate_keys created it), and Vendor/ZoomSDK in place.
set -euo pipefail

VERSION="${1:?usage: release.sh <version> <notes-file>}"
NOTES="${2:?usage: release.sh <version> <notes-file>}"
CRITICAL_MIN=""
if [ "${3:-}" = "--critical" ] && [ -n "${4:-}" ] && [ "$#" -eq 4 ]; then
  CRITICAL_MIN="$4"
  [[ "$CRITICAL_MIN" =~ ^[0-9]+([.][0-9]+)*$ ]] || { echo "Invalid minimum build number" >&2; exit 1; }
elif [ "$#" -ne 2 ]; then
  echo "usage: release.sh <version> <notes-file> [--critical <minimum-build>]" >&2; exit 1
fi
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TOOLS="$REPO_DIR/.sparkle-tools"
DIST="$REPO_DIR/dist"
cd "$REPO_DIR"

# Sparkle command-line tools (gitignored, fetched on first use)
if [ ! -x "$TOOLS/bin/generate_appcast" ]; then
  echo "Fetching Sparkle tools..."
  mkdir -p "$TOOLS"
  curl -sL "https://github.com/sparkle-project/Sparkle/releases/download/2.6.4/Sparkle-2.6.4.tar.xz" \
    | tar -xJ -C "$TOOLS"
fi

# Version bump (build number = monotonically increasing count of releases)
BUILD=$(( $(grep -o 'CURRENT_PROJECT_VERSION: "[0-9]*"' project.yml | grep -o '[0-9]*') + 1 ))
sed -i '' "s/MARKETING_VERSION: \"[^\"]*\"/MARKETING_VERSION: \"$VERSION\"/" project.yml
# The oldest version the server accepts (DEFAULT_MIN_MAC_VERSION in server/questions/appsail/mac-version.js) is raised by hand, only
# when the service stops working with older apps: raising it here would lock out the release before this one.
sed -i '' "s/CURRENT_PROJECT_VERSION: \"[0-9]*\"/CURRENT_PROJECT_VERSION: \"$BUILD\"/" project.yml

xcodegen generate
xcodebuild -project Greenroom.xcodeproj -scheme Greenroom -configuration Release build | grep -E "BUILD" | tail -1

# This project's own build folder, asked of Xcode. It was the first
# Greenroom-*/Release app in DerivedData, which is right only while this
# checkout's folder happens to sort first: every Conductor workspace and
# scratch worktree has its own, and any of them could have been packaged.
APP="$(xcodebuild -project Greenroom.xcodeproj -scheme Greenroom -configuration Release -showBuildSettings 2>/dev/null \
  | awk -F' = ' '/ BUILT_PRODUCTS_DIR/ {print $2; exit}')/Greenroom.app"
[ -d "$APP" ] || { echo "No Release build at $APP"; exit 1; }
codesign --verify --deep --strict "$APP"

rm -rf "$DIST" && mkdir -p "$DIST"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST/Greenroom-$VERSION.zip"
ditto -x -k "$DIST/Greenroom-$VERSION.zip" "$DIST/verify"
codesign --verify --deep --strict "$DIST/verify/Greenroom.app"

# Linkage gate: codesign passes on bundles missing frameworks entirely
# (it verifies what exists, not what the binary needs) - v0.3.0 shipped
# crashing exactly that way. Resolve every @rpath load command against
# the bundle and refuse to release if any is unresolvable.
BINARY="$DIST/verify/Greenroom.app/Contents/MacOS/Greenroom"
FRAMEWORKS="$DIST/verify/Greenroom.app/Contents/Frameworks"
MISSING=0
while read -r lib; do
  name="${lib#@rpath/}"; top="${name%%/*}"
  if [ ! -e "$FRAMEWORKS/$top" ]; then
    echo "LINKAGE ERROR: binary needs $lib but $top is not in Contents/Frameworks"
    MISSING=1
  fi
done < <(otool -L "$BINARY" | awk '/@rpath/ {print $1}')
[ "$MISSING" -eq 0 ] || exit 1

# Smoke launch: a bundle that dies at startup must never ship. Quit any
# running copy first (the dev build), launch the exact zip contents,
# require a live process after 5s.
pgrep -x Greenroom >/dev/null && osascript -e 'tell application "Greenroom" to quit' >/dev/null 2>&1 && sleep 2
open "$DIST/verify/Greenroom.app"
sleep 5
pgrep -x Greenroom >/dev/null || { echo "SMOKE TEST FAILED: app did not survive launch"; exit 1; }
osascript -e 'tell application "Greenroom" to quit' >/dev/null 2>&1 || true
sleep 2
rm -rf "$DIST/verify"

# Appcast: latest release only - Sparkle just needs a newer-than-current
# entry, and single-entry keeps enclosure URLs per-release-tag simple.
# The EdDSA key is read from a file: the Keychain copy is inaccessible
# to non-interactive shells (errSecUserCanceled -128). Export it with
#   .sparkle-tools/bin/generate_keys -x ~/.greenroom-sparkle-ed25519
KEY_FILE="$HOME/.greenroom-sparkle-ed25519"
[ -f "$KEY_FILE" ] || { echo "Missing $KEY_FILE - export it (see comment above)"; exit 1; }
"$TOOLS/bin/generate_appcast" \
  --ed-key-file "$KEY_FILE" \
  --download-url-prefix "https://github.com/Sibhimanyu/greenroom/releases/download/v$VERSION/" \
  --embed-release-notes \
  -o docs/appcast.xml "$DIST"

if [ -n "$CRITICAL_MIN" ]; then
  python3 "$REPO_DIR/scripts/mark-critical-appcast.py" docs/appcast.xml "$BUILD" "$CRITICAL_MIN"
fi

# Drag-to-install disk image. Built AFTER generate_appcast on purpose:
# generate_appcast scans $DIST and treats a .dmg as another update archive,
# so a DMG sitting there beforehand lands in the appcast as an enclosure.
# Sparkle updates ship as the zip; the DMG is only for manual installs.
#
# BEST-EFFORT: hdiutil (which create-dmg drives) is blocked by corporate
# endpoint security on some Macs - it fails "Resource busy" and never
# succeeds. The zip is the auto-update artifact and the primary
# download, so a missing DMG must not sink the whole release; it can be
# built on another machine and uploaded later. Only the zip is required.
if "$REPO_DIR/scripts/make-dmg.sh" "$APP" "$VERSION" "$DIST"; then
  DOWNLOAD_EXT=dmg
else
  echo "WARNING: DMG packaging failed (hdiutil blocked?) - releasing zip only."
  DOWNLOAD_EXT=zip
fi

# The site's Download buttons follow the NEWEST DMG, not the newest release:
# a disk image is the friendlier first install and Sparkle updates a fresh
# install on first launch anyway. So the link moves only when this release
# produced a DMG; a zip-only release leaves the previous DMG link in place.
# If the DMG is uploaded by hand later, run the helper: site-download-link.sh
# $VERSION dmg. (docs/download-link.js also finds the newest DMG at view time.)
# The small version line under each Download button always names the newest
# release (a fresh DMG install updates itself to it on first launch).
# docs/download-link.js also reads it from the appcast at view time.
sed -i '' -E "s#(data-gr-version>)Version [0-9.]+#\\1Version $VERSION#g" docs/*.html

if [ "$DOWNLOAD_EXT" = "dmg" ]; then
  "$REPO_DIR/scripts/site-download-link.sh" "$VERSION" dmg
else
  echo "Download buttons left on the previous DMG (this release is zip-only)."
fi

git add project.yml server/questions/appsail/mac-version.js docs/appcast.xml docs/*.html docs/*/*.html
git commit -m "Version $VERSION"

# The files go up BEFORE the feed: 1.17.1 pushed the appcast first, the upload then failed, and the update and the
# Download buttons pointed at missing files for a quarter of an hour. So: the tag, a draft release, its files (retried,
# checked by size and sha256), publish, wait until GitHub serves them, and only then main (which the site is built from).
# A failure before the last push leaves the feed and the site on the release before.
REPO="Sibhimanyu/greenroom"
git tag "v$VERSION"
git push origin "v$VERSION"
gh release create "v$VERSION" --repo "$REPO" --draft --verify-tag --title "Greenroom $VERSION" --notes-file "$NOTES"
RELEASE_ID="$(gh api "repos/$REPO/releases" --jq "[.[]|select(.tag_name==\"v$VERSION\")][0].id")"
[ -n "$RELEASE_ID" ] || { echo "The draft release was not found"; exit 1; }

# upload <file> <label, URL-encoded> <content type>
upload() {
  local file="$1" name want have n
  name="$(basename "$file")"
  want="uploaded $(stat -f %z "$file") sha256:$(shasum -a 256 "$file" | cut -d' ' -f1)"
  for n in 1 2 3 4 5 6 7 8; do
    have="$(gh api "repos/$REPO/releases/$RELEASE_ID/assets" --jq ".[]|select(.name==\"$name\")|\"\(.state) \(.size) \(.digest)\"" || true)"
    [ "$have" = "$want" ] && { echo "$name is on GitHub"; return 0; }
    # Half an upload blocks the name.
    gh api "repos/$REPO/releases/$RELEASE_ID/assets" --jq ".[]|select(.name==\"$name\")|.id" \
      | while read -r id; do gh api -X DELETE "repos/$REPO/releases/assets/$id"; done || true
    echo "Uploading $name (try $n, $(date +%T))"
    # The token goes in on stdin, not on the command line where other processes can read it.
    printf 'header = "Authorization: Bearer %s"\n' "$(gh auth token)" | curl -sS --fail-with-body -K - \
      --speed-limit 2000 --speed-time 120 -o /dev/null -X POST -H "Content-Type: $3" --data-binary @"$file" \
      "https://uploads.github.com/repos/$REPO/releases/$RELEASE_ID/assets?name=$name&label=$2" || sleep 10
  done
  echo "$name could not be uploaded. Nothing points at it: the draft v$VERSION and the local commit are kept." >&2
  return 1
}
upload "$DIST/Greenroom-$VERSION.zip" "Greenroom%20$VERSION%20(macOS%20app%2C%20zip)" application/zip
FILES="zip"
if [ "$DOWNLOAD_EXT" = "dmg" ]; then
  upload "$DIST/Greenroom-$VERSION.dmg" "Greenroom%20$VERSION%20(macOS%20app%2C%20dmg)" application/x-apple-diskimage
  FILES="zip dmg"
fi
gh release edit "v$VERSION" --repo "$REPO" --draft=false --latest
for ext in $FILES; do
  URL="https://github.com/$REPO/releases/download/v$VERSION/Greenroom-$VERSION.$ext"
  for n in $(seq 1 40); do
    [ "$(curl -sIL -m 20 -o /dev/null -w '%{http_code}' "$URL")" = "200" ] && { echo "$ext is served"; continue 2; }
    sleep 10
  done
  echo "GitHub does not serve $URL yet. Push main by hand once it does." >&2
  exit 1
done

git push

echo "Released v$VERSION - installed copies will see it once GitHub Pages serves the new appcast."
