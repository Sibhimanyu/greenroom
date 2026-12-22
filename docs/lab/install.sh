#!/bin/sh
# Greenroom Lab: installs grlab (the tester-device agent) and GreenroomLabHelper.app on this Mac.
#
#   curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh
#
# Read it first if you like: it is this file. It downloads grlab-macos-<version>.tar.gz from the GitHub release
# lab-agent-v<version> of Sibhimanyu/greenroom, checks its SHA-256, puts
#     /usr/local/bin/grlab
#     /usr/local/libexec/greenroomlab/GreenroomLabHelper.app
# in place, then runs `grlab install`, which writes and loads the two launch jobs (the agent listens on the normal
# network and announces itself with Bonjour; no interface setup). Running it again upgrades:
# the jobs are stopped, the files replaced, the jobs started. Remove everything with `sudo grlab uninstall`.
#
# Environment (all optional):
#   GRLAB_VERSION=0.1.0      install this version instead of the newest lab-agent-v* release
#   GRLAB_TARBALL=/path.tgz  install from a local tarball (offline labs, testing); a .sha256 beside it is checked if present
#   GRLAB_NAME="Lab Mac 1"   the name shown on the lab network (default: the Mac's name)
#   GRLAB_DRY_RUN=1          print every action instead of doing it; needs no root, changes nothing
set -eu

REPO="Sibhimanyu/greenroom"
TAG_PREFIX="lab-agent-v"
BIN_DIR="/usr/local/bin"
LIB_DIR="/usr/local/libexec/greenroomlab"
BIN="$BIN_DIR/grlab"
APP="$LIB_DIR/GreenroomLabHelper.app"
DAEMON_LABEL="com.sibhimanyu.greenroom.lab.agent"
HELPER_LABEL="com.sibhimanyu.greenroom.lab.helper"
DRY="${GRLAB_DRY_RUN:-}"

say() { printf '%s\n' "$*"; }
die() { printf 'grlab install: %s\n' "$*" >&2; exit 1; }
# Runs a command, or only prints it in dry-run mode.
act() {
  if [ -n "$DRY" ]; then printf '[dry-run] %s\n' "$*"; else "$@"; fi
}

[ "$(uname -s)" = "Darwin" ] || die "this installer is for macOS (Windows and Linux are not supported yet)"
if [ -z "$DRY" ] && [ "$(id -u)" -ne 0 ]; then
  die "needs root. Run:  curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh"
fi
[ -n "$DRY" ] && say "Dry run: nothing will be changed."

TMP="$(mktemp -d "${TMPDIR:-/tmp}/grlab-install.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT INT TERM

# --- 1. get the tarball -------------------------------------------------------------------------
if [ -n "${GRLAB_TARBALL:-}" ]; then
  [ -f "$GRLAB_TARBALL" ] || die "GRLAB_TARBALL=$GRLAB_TARBALL does not exist"
  TARBALL="$GRLAB_TARBALL"
  SUMFILE="$GRLAB_TARBALL.sha256"
  say "Using local tarball $TARBALL"
else
  VERSION="${GRLAB_VERSION:-}"
  if [ -z "$VERSION" ]; then
    say "Looking up the newest $TAG_PREFIX* release ..."
    # The site publishes the newest version as plain text (no GitHub API, so no rate limit on shared office networks).
    VERSION="$(curl -fsSL "https://sibhimanyu.github.io/greenroom/lab/latest" 2>/dev/null | tr -d ' \r\n' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$')" || true
  fi
  if [ -z "$VERSION" ]; then
    # /releases (not /releases/latest) so pre-releases count. Newest first; the first matching tag wins.
    VERSION="$(curl -fsSL "https://api.github.com/repos/$REPO/releases?per_page=30" \
      | grep -o "\"tag_name\": *\"$TAG_PREFIX[^\"]*\"" | head -1 | sed "s/.*\"$TAG_PREFIX\([^\"]*\)\"/\1/")" || true
    [ -n "$VERSION" ] || die "no $TAG_PREFIX* release found on github.com/$REPO (set GRLAB_VERSION=x.y.z or GRLAB_TARBALL=/path)"
  fi
  NAME="grlab-macos-$VERSION.tar.gz"
  URL="https://github.com/$REPO/releases/download/$TAG_PREFIX$VERSION/$NAME"
  say "Downloading grlab $VERSION"
  say "  $URL"
  curl -fSL --progress-bar -o "$TMP/$NAME" "$URL" || die "download failed: $URL"
  curl -fsSL -o "$TMP/$NAME.sha256" "$URL.sha256" || die "checksum download failed: $URL.sha256"
  TARBALL="$TMP/$NAME"
  SUMFILE="$TMP/$NAME.sha256"
fi

# --- 2. check it ----------------------------------------------------------------------------------
ACTUAL="$(shasum -a 256 "$TARBALL" | cut -d' ' -f1)"
if [ -f "$SUMFILE" ]; then
  EXPECTED="$(cut -d' ' -f1 "$SUMFILE")"
  [ "$ACTUAL" = "$EXPECTED" ] || die "SHA-256 mismatch (expected $EXPECTED, got $ACTUAL). Nothing was installed."
  say "SHA-256 ok  $ACTUAL"
else
  say "No .sha256 beside the local tarball, so it was not checked. SHA-256 is $ACTUAL"
fi
mkdir "$TMP/pkg"
tar -xzf "$TARBALL" -C "$TMP/pkg"
[ -x "$TMP/pkg/grlab" ] && [ -d "$TMP/pkg/GreenroomLabHelper.app" ] || die "the tarball does not hold grlab and GreenroomLabHelper.app"
"$TMP/pkg/grlab" --version >/dev/null 2>&1 || die "the downloaded grlab does not run on this Mac"
say "Package: $("$TMP/pkg/grlab" --version)"

# --- 3. stop what is running (an upgrade), place the files ---------------------------------------
CONSOLE_UID="$(stat -f %u /dev/console 2>/dev/null || echo 501)"
act launchctl bootout "gui/$CONSOLE_UID/$HELPER_LABEL" 2>/dev/null || true
act launchctl bootout "system/$DAEMON_LABEL" 2>/dev/null || true

act mkdir -p "$BIN_DIR" "$LIB_DIR"
# Copy beside, then rename, so a running binary is never overwritten in place.
act cp "$TMP/pkg/grlab" "$BIN.new"
act chmod 755 "$BIN.new"
act mv -f "$BIN.new" "$BIN"
act rm -rf "$APP"
act ditto "$TMP/pkg/GreenroomLabHelper.app" "$APP"
# A tarball saved from a browser carries a quarantine flag; one fetched by curl does not. Clear it either way.
act xattr -dr com.apple.quarantine "$BIN" "$APP" 2>/dev/null || true

# --- 4. write and load the launch jobs ------------------------------------------------------------
set -- install
[ -n "${GRLAB_NAME:-}" ] && set -- "$@" --name "$GRLAB_NAME"
if [ -n "$DRY" ]; then
  say "[dry-run] $BIN $* (shown below with the packaged binary, which prints the plan and changes nothing)"
  "$TMP/pkg/grlab" "$@" --dry-run || say "(the plan could not be printed here: see the message above)"
else
  if ! "$BIN" "$@"; then
    say ""
    say "The files are in place but the service was not started. Try again with:  sudo grlab install"
    exit 1
  fi
fi

cat <<'DONE'

Greenroom Lab agent is installed.

Next, on this Mac:
  1. In System Settings > Privacy & Security, allow "Greenroom Lab Helper" for
     Screen & System Audio Recording, Camera, Microphone, Input Monitoring and Accessibility.
     (Screen Recording and Accessibility are switched on by hand; the others prompt on first use.)
     If a pane does not list it yet, log out and in once, or run:  launchctl kickstart -k gui/$(id -u)/com.sibhimanyu.greenroom.lab.helper
  2. Pair it with the control room: open Greenroom Lab > Devices on the control-room Mac and click Pair next to this
     Mac. A 6-digit code appears on this screen; type it into Greenroom Lab. (No screen yet? Run  sudo grlab pair  here
     and type that code instead.)
  3. Check it any time:  sudo grlab status

Upgrade: run the same install command again.
Remove:  sudo grlab uninstall   (add --purge to forget the control room's key too)
DONE
