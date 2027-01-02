#!/bin/bash
# Releases the Lab Mac app (docs/specs/lab-web.md LW13), modelled on scripts/release.sh and sharing nothing with it:
#   Lab/scripts/release-app.sh <version> <notes-file>
# Steps: build, check the signature, zip, sign, release, feed (the files before the feed). Each one asks first and goes on only when "go" is typed,
# so nothing runs unattended.
#
# The key is Lab's own, never Greenroom's. It is made ONCE, with the owner present, with a copy kept offline:
#   .build/lab-sparkle-tools/bin/generate_keys --account greenroom-lab       (prints the public key: SUPublicEDKey in
#                                                                             Lab/App/Info.plist)
#   .build/lab-sparkle-tools/bin/generate_keys --account greenroom-lab -x ~/.greenroom-lab-sparkle-ed25519
# The private key is read from that file, because the Keychain copy cannot be read by a script.
set -euo pipefail

VERSION="${1:?usage: release-app.sh <version> <notes-file>}"
NOTES="${2:?usage: release-app.sh <version> <notes-file>}"
REPO_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
PLIST="$REPO_DIR/Lab/App/Info.plist"
KEY_FILE="$HOME/.greenroom-lab-sparkle-ed25519"
TOOLS="$REPO_DIR/.build/lab-sparkle-tools"   # not .sparkle-tools: that is Greenroom's
DIST="$REPO_DIR/.build/lab-dist"
DD="$REPO_DIR/.build/LabReleaseDerivedData"
FEED="docs/lab/appcast.xml"
TAG="lab-app-v$VERSION"
GITHUB="Sibhimanyu/greenroom"
cd "$REPO_DIR"

stop() { echo "NOT RELEASED: $1" >&2; exit 1; }
go() {
  local said=""
  printf '\n%s Type "go" to do it: ' "$1"
  read -r said || said=""
  [ "$said" = go ] || stop "stopped before: $1"
}
public_key() { awk '/<key>SUPublicEDKey<\/key>/ { getline; gsub(/.*<string>|<\/string>.*/, ""); if ($0 !~ /</) print; exit }' "$1"; }

# Everything that can be refused is refused before anything is built or changed.
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || stop "the version is three numbers, like 0.2.0"
[ -f "$NOTES" ] || stop "no notes file at $NOTES"
[ -s "$KEY_FILE" ] || stop "no key: $KEY_FILE is not there (see the top of this script)"
PUBLIC="$(public_key "$PLIST")"
[ -n "$PUBLIC" ] || stop "no key: SUPublicEDKey in Lab/App/Info.plist is empty"
[ "$PUBLIC" != "$(public_key App/Info.plist)" ] || stop "that is Greenroom's key; Lab has its own"
grep -q 'static let labOrigin = placeholderLabOrigin' Lab/App/LabService.swift && stop "a Release build has no server address yet (Lab/App/LabService.swift)"
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || stop "releases are made from main"
[ -z "$(git status --porcelain)" ] || stop "there are uncommitted changes"
# This script pushes main. Anything already waiting there, such as a Greenroom release that stopped part way, would go out with it.
git fetch -q origin main || stop "origin could not be reached"
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || stop "main is not the same as origin/main"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && stop "$TAG is already there"

go "BUILD Greenroom Lab $VERSION (changes the version in Lab/project.yml)."
BUILD=$(( $(grep -o 'CURRENT_PROJECT_VERSION: "[0-9]*"' Lab/project.yml | grep -o '[0-9]*') + 1 ))
sed -i '' "s/MARKETING_VERSION: \"[^\"]*\"/MARKETING_VERSION: \"$VERSION\"/; s/CURRENT_PROJECT_VERSION: \"[0-9]*\"/CURRENT_PROJECT_VERSION: \"$BUILD\"/" Lab/project.yml
Lab/Agent/pairing-ffi/build-universal.sh
Lab/scripts/build-this-mac.sh
(cd Lab && xcodegen generate)
xcodebuild build -project Lab/GreenroomLab.xcodeproj -scheme GreenroomLab -configuration Release -destination 'platform=macOS' \
  -derivedDataPath "$DD" | grep -E "BUILD" | tail -1
APP="$DD/Build/Products/Release/Greenroom Lab.app"
[ -d "$APP" ] || stop "no Release build"

go "CHECK the signature."
codesign --verify --deep --strict "$APP"
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" = com.sibhimanyu.greenroom.lab ] || stop "this is not the Lab app"
[ "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist")" = "$PUBLIC" ] || stop "the built app has another key"

go "ZIP the app."
rm -rf "$DIST" && mkdir -p "$DIST/verify"
ZIP="$DIST/GreenroomLab-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
ditto -x -k "$ZIP" "$DIST/verify"
codesign --verify --deep --strict "$DIST/verify/Greenroom Lab.app"
# codesign passes on a bundle with a framework missing altogether: every @rpath the binary needs must be in the zip.
while read -r lib; do
  name="${lib#@rpath/}"
  [ -e "$DIST/verify/Greenroom Lab.app/Contents/Frameworks/${name%%/*}" ] || stop "the binary needs $lib, which is not in the app"
done < <(otool -L "$DIST/verify/Greenroom Lab.app/Contents/MacOS/Greenroom Lab" | awk '/@rpath/ {print $1}')
rm -rf "$DIST/verify"

go "SIGN the zip with Lab's key."
if [ ! -x "$TOOLS/bin/generate_appcast" ]; then
  mkdir -p "$TOOLS"
  curl -sL "https://github.com/sparkle-project/Sparkle/releases/download/2.6.4/Sparkle-2.6.4.tar.xz" | tar -xJ -C "$TOOLS"
fi
# The notes beside the zip are what the card shows.
cp "$NOTES" "$DIST/GreenroomLab-$VERSION.txt"
"$TOOLS/bin/generate_appcast" --ed-key-file "$KEY_FILE" --download-url-prefix "https://github.com/$GITHUB/releases/download/$TAG/" \
  --embed-release-notes -o "$DIST/appcast.xml" "$DIST"
grep -q 'sparkle:edSignature' "$DIST/appcast.xml" || stop "the feed carries no signature"

# The files first, the feed last: a feed that points at missing files is worse than no update, and until the last step
# nothing on main names this release, so no other push can publish it. --latest=false keeps Greenroom's release the
# repository's latest.
go "RELEASE: commit the version, then publish $TAG with the zip on GitHub (main is not pushed)."
git add Lab/project.yml
git commit -m "Lab app $VERSION"
git tag "$TAG"
git push origin "$TAG"
gh release create "$TAG" "$ZIP" --repo "$GITHUB" --verify-tag --latest=false --title "Greenroom Lab $VERSION" --notes-file "$NOTES"

go "FEED: write $FEED, commit it and push main (the update goes live)."
cp "$DIST/appcast.xml" "$FEED"
git add "$FEED"
git commit -m "Lab app $VERSION: the update feed"
git push origin main
echo "Released $TAG. Installed copies see it once GitHub Pages serves $FEED."
