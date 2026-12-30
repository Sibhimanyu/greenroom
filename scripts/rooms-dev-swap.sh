#!/bin/bash
# Borrows the everyday Catalyst DEVELOPMENT app to test the rooms web pages, then puts the old one back
# (plans/rooms/ONE-LINK-DEPLOY.md). Production is never touched: the CLI only deploys to Development.
#
#   scripts/rooms-dev-swap.sh put [ref]     deploy this branch; ref is what to put back later (default origin/main)
#   scripts/rooms-dev-swap.sh back [ref]    deploy exactly what `put` wrote down (or ref), from a clean export
#
# The record of what is up is .build/rooms-dev-swap.txt (not in git).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
RECORD="$ROOT/.build/rooms-dev-swap.txt"
ENV_FILE="${APPSAIL_DEV_ENV:-$ROOT/scripts/appsail-dev.env}"
RC="$ROOT/server/questions/.catalystrc"
DEV="https://greenroom-50047860247.development.catalystappsail.in"
SITE="server/short-link/site"

die() { echo "error: $*" >&2; exit 1; }
ask() {
  printf '\nType %s to go on: ' "$1"
  local answer=""
  read -r answer || true
  [ "$answer" = "$1" ] || die "Nothing was done."
}
ready() {
  [ -s "$ENV_FILE" ] || die "$ENV_FILE is missing. A deploy replaces the server's environment variables, so it is needed."
  # A deploy replaces the console's variables: what the file lacks would be gone, and `back` uses the same file.
  "$ROOT/scripts/appsail-env-check.sh" "$ENV_FILE" || die "$ENV_FILE lacks variables a deploy needs (listed above). Add them, then run this again. Nothing was deployed."
  [ -f "$RC" ] || die "server/questions/.catalystrc is missing, so the CLI does not know the project. Copy it from the checkout you deploy from."
}
commit_of() { git rev-parse --verify -q "$1^{commit}" || die "there is no commit called $1."; }

# A page as the service sends it while the web app is light only (light-only.js): its dark rules match nothing.
# Nothing for a commit that has no such file, so an older one is compared as it is written.
as_light() {
  git cat-file -e "$1:server/questions/appsail/light-only.js" 2>/dev/null || return 0
  git show "$1:$2" | node -e '
    const m = { exports: {} };
    new Function("module", require("child_process").execFileSync("git", ["show", process.argv[1] + ":server/questions/appsail/light-only.js"], { encoding: "utf8" }))(m);
    process.stdout.write(m.exports.text(require("fs").readFileSync(0, "utf8")));' "$1"
}

# A Rooms page's file as the service sends it once it names the files it uses by what is in them (named.js), from a whole
# copy of the commit in $3, since a name is made from other files. Nothing for a commit that has no such file.
as_named() {
  [ -f "$3/server/questions/appsail/named.js" ] || return 0
  node -e '
    const Named = require(process.argv[1] + "/server/questions/appsail/named.js");
    if (Named.rewritten(process.argv[2])) process.stdout.write(Named.sent(process.argv[1] + "/" + process.argv[3], process.argv[2], true).body);' "$3" "$2" "$SITE"
}

# Whether Development serves the pages of this commit: every script and style sheet of it, and no rooms page it lacks.
# Prints what differs. The server's own code cannot be read back, so only the pages are compared.
differs() {
  local commit="$1" path file got whole
  got="$(mktemp "$ROOT/.build/tmp/served.XXXXXX")"
  whole="$(mktemp -d "$ROOT/.build/tmp/whole.XXXXXX")"
  git archive "$commit" "$SITE" server/questions/appsail | tar -x -C "$whole"
  while IFS= read -r path; do
    case "$path" in *.js|*.css) ;; *) continue ;; esac
    file="${path#$SITE/}"
    if ! curl -fsS "$DEV/$file" -o "$got" || ! { git show "$commit:$path" | cmp -s - "$got" || as_light "$commit" "$path" | cmp -s - "$got" || as_named "$commit" "$file" "$whole" | cmp -s - "$got"; }; then printf ' %s' "$file"; fi
  done < <(git ls-tree -r --name-only "$commit" -- "$SITE")
  if [ -z "$(git ls-tree -r --name-only "$commit" -- "$SITE/room")" ]; then
    [ "$(curl -s -o /dev/null -w '%{http_code}' "$DEV/room/rules.js")" = "404" ] || printf ' room/(there-already)'
  fi
  rm -f "$got"; rm -rf "$whole"
}

# While ours is written down as up, Development must be serving what we put (or what we put back): anything else is
# somebody's newer deploy, which ours would silently replace.
as_recorded() {
  local put_commit back_commit
  put_commit="$(sed -n 's/^put=//p' "$RECORD")"
  back_commit="$(sed -n 's/^back=//p' "$RECORD")"
  [ -z "$(differs "$(commit_of "$put_commit")")" ] || [ -z "$(differs "$(commit_of "$back_commit")")" ] \
    || die "Development serves neither what was put ($(git log -1 --format='%h' "$put_commit")) nor what goes back ($(git log -1 --format='%h' "$back_commit")): someone has deployed since.
Nothing was deployed. Find out what is up and who put it there. Once you know, delete $RECORD and run:
  scripts/rooms-dev-swap.sh put <the commit that is up>"
}

put() {
  local ref="${1:-origin/main}"
  [ -z "$(git status --porcelain)" ] || die "there are changes that are not committed. Commit them first, so what goes up is known."
  local back
  back="$(commit_of "$ref")"
  # Ours already up: what to put back is what was there before the first put.
  if [ -f "$RECORD" ]; then back="$(sed -n 's/^back=//p' "$RECORD")"; ref="$back"; fi
  git merge-base --is-ancestor "$back" HEAD || die "this branch does not contain $ref. Bring it in first, or what it added disappears from Development while ours is up."
  ready
  mkdir -p "$ROOT/.build/tmp"
  # Before the first put, what is up must be what `back` will deploy, or `back` would not put the old one back.
  if [ -f "$RECORD" ]; then
    as_recorded
  else
    echo "Checking that Development serves $(git log -1 --format='%h' "$back")..."
    local wrong
    wrong="$(differs "$back")"
    [ -z "$wrong" ] || die "Development does not serve $(git log -1 --format='%h %s' "$back"). Differs:$wrong
Nothing was deployed. Find the commit that is up (ask who deployed last; git log --oneline origin/main) and name it:
  scripts/rooms-dev-swap.sh put <commit>"
  fi
  (cd server/questions && npm test) || die "the server tests fail, so nothing was deployed."
  cat <<TEXT

This puts THIS BRANCH ($(git rev-parse --short HEAD)) on the everyday DEVELOPMENT app.
Every Debug build, of any branch, uses it until you run: scripts/rooms-dev-swap.sh back
What goes back then: $(git log -1 --format='%h %s' "$back")

WHILE OURS IS UP, DO NOT PROMOTE DEVELOPMENT TO PRODUCTION. NOBODY.
TEXT
  ask put
  mkdir -p "$ROOT/.build"
  # Written before the deploy, so one that is cut off can still be put back. One that fails is not left written
  # down: the record would be trusted by the next put.
  local before=""
  [ ! -f "$RECORD" ] || before="$(cat "$RECORD")"
  { echo "when=$(date '+%Y-%m-%d %H:%M')"; echo "put=$(git rev-parse HEAD)"; echo "back=$back"; } > "$RECORD"
  # Said too, so the record is not only in this folder.
  echo "Written down (keep a copy): $(tr '\n' ' ' < "$RECORD")"
  echo "To put the old one back from any checkout: scripts/rooms-dev-swap.sh back $back"
  if ! APPSAIL_DEV_ENV="$ENV_FILE" "$ROOT/scripts/appsail-deploy-dev.sh" --from-rooms-swap; then
    if [ -n "$before" ]; then printf '%s\n' "$before" > "$RECORD"; else rm -f "$RECORD"; fi
    die "the deploy failed, so nothing is written down as new. If Development changed all the same, put it back with: scripts/rooms-dev-swap.sh back $back"
  fi
  echo
  echo "Ours is up. DO NOT PROMOTE DEVELOPMENT TO PRODUCTION until you have run: scripts/rooms-dev-swap.sh back"
}

back() {
  local ref="${1:-}"
  if [ -z "$ref" ]; then
    [ -f "$RECORD" ] || die "nothing is written down as up. Name the commit to deploy: scripts/rooms-dev-swap.sh back <commit>"
    ref="$(sed -n 's/^back=//p' "$RECORD")"
  fi
  local commit
  commit="$(commit_of "$ref")"
  ready
  mkdir -p "$ROOT/.build/tmp"
  [ ! -f "$RECORD" ] || as_recorded
  cat <<TEXT

This puts $(git log -1 --format='%h %s' "$commit")
back on the everyday DEVELOPMENT app, from a clean copy of that commit. Your files here are not changed.
TEXT
  ask back
  local out="$ROOT/.build/tmp/rooms-back"
  rm -rf "$out"
  mkdir -p "$out"
  # The whole commit: the old deploy script's tests read files all over it.
  git archive "$commit" | tar -x -C "$out"
  cp "$RC" "$out/server/questions/.catalystrc"
  (cd "$out/server/questions/appsail" && npm ci)
  APPSAIL_DEV_ENV="$ENV_FILE" "$out/scripts/appsail-deploy-dev.sh" --from-rooms-swap

  echo "Checking what Development now serves..."
  local wrong
  wrong="$(differs "$commit")"
  [ -z "$wrong" ] || die "deployed, but Development does not match yet:$wrong. Wait a minute and run back again."
  rm -f "$RECORD"
  echo "Back. Development serves $(git log -1 --format='%h' "$commit"). Promoting to Production is safe again."
}

case "${1:-}" in
  put) put "${2:-}" ;;
  back) back "${2:-}" ;;
  *) die "say put or back." ;;
esac
