#!/bin/bash
# The last part of a release, safe to run again: scripts/publish-release.sh <version> <notes-file>
# Expects release.sh's work: dist/Greenroom-<version>.zip (and .dmg) and the "Version <version>" commit, not yet pushed.
set -euo pipefail
VERSION="${1:?usage: publish-release.sh <version> <notes-file>}"
NOTES="${2:?usage: publish-release.sh <version> <notes-file>}"
cd "$(dirname "$0")/.."
DIST=dist
[ -f "$DIST/Greenroom-$VERSION.zip" ] || { echo "No $DIST/Greenroom-$VERSION.zip: run release.sh" >&2; exit 1; }

# The files go up BEFORE the feed: 1.17.1 pushed the appcast first, the upload then failed, and the update and the
# Download buttons pointed at missing files for a quarter of an hour. So: the tag, a draft release, its files (retried,
# checked by size and sha256), publish, wait until GitHub serves them, and only then main (which the site is built from).
# A failure before the last push leaves the feed and the site on the release before.
REPO="Sibhimanyu/greenroom"
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null || git tag "v$VERSION"
git push origin "v$VERSION"
release_id() { gh api "repos/$REPO/releases?per_page=100" --jq "[.[]|select(.tag_name==\"v$VERSION\")][0].id // empty"; }
RELEASE_ID="$(release_id)"
if [ -z "$RELEASE_ID" ]; then
  gh release create "v$VERSION" --repo "$REPO" --draft --verify-tag --title "Greenroom $VERSION" --notes-file "$NOTES"
  # GitHub lists a new draft a moment after it is made.
  for n in $(seq 1 20); do RELEASE_ID="$(release_id)"; [ -n "$RELEASE_ID" ] && break; sleep 3; done
fi
[ -n "$RELEASE_ID" ] || { echo "The draft release was not found" >&2; exit 1; }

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
if [ -f "$DIST/Greenroom-$VERSION.dmg" ]; then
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
