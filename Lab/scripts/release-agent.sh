#!/bin/bash
# Builds the Greenroom Lab agent release assets (Lab/scripts/package-agent.sh), signs them (docs/specs/lab-admin.md
# LA16) and PRINTS the command that publishes them. It never publishes anything itself: read the command, then run it.
# Separate from scripts/release.sh, which releases Greenroom (the app) only. Tags here are lab-agent-v<version>,
# so the installer (docs/lab/install.sh) can find "the newest lab-agent-v* release" without touching Greenroom's.
#
#   release-agent.sh                          the Mac package: build, sign, check the signature
#   release-agent.sh sign-windows <zip>...    Windows zips built by CI (each beside its .sha256): check, then sign
#
# THE RELEASE KEY. Its private half is a generic password in this Mac's Keychain (service greenroom-lab-release-key),
# with a copy the owner keeps offline. It is never in the repo, on GitHub, in CI, on the server or in a log. Making it
# (once, with the owner present):
#   cd Lab/Agent && cargo run --example lab_sign -- new <a file on the owner's own drive>
# then add the file's one line in Keychain Access as that item, keep the file offline, and put the printed public half
# into RELEASE_KEY in Lab/Agent/src/release_sig.rs. Without both, this script stops and a release build does not compile.
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT="$PWD"
AGENT="$ROOT/Lab/Agent"
KEY_SERVICE="greenroom-lab-release-key"
fail() { echo "RELEASE FAILED: $1" >&2; exit 1; }
key() { security find-generic-password -s "$KEY_SERVICE" -w 2>/dev/null; }
[ -z "$(sed -n 's/^pub const RELEASE_KEY: &str = "\(.*\)";/\1/p' "$AGENT/src/release_sig.rs")" ] \
  && fail "RELEASE_KEY in Lab/Agent/src/release_sig.rs is empty"
key >/dev/null || fail "no release key in the Keychain (service $KEY_SERVICE)"
# shellcheck disable=SC1091
source "$HOME/.cargo/env"
unset CARGO_TARGET_DIR
( cd "$AGENT" && cargo build --quiet --release --example lab_sign )
SIGN="$AGENT/target/release/examples/lab_sign"
# Signs, then checks its own signature with the public keys built into the agent. The key goes by a pipe only.
sign() { key | "$SIGN" sign "$1" || fail "could not sign $(basename "$1")"; }

if [ "${1:-}" = "sign-windows" ]; then
  shift
  [ $# -gt 0 ] || fail "name the zip files"
  for zip in "$@"; do
    [ -f "$zip.sha256" ] || fail "no $zip.sha256 beside it"
    ( cd "$(dirname "$zip")" && shasum -a 256 -c "$(basename "$zip").sha256" ) || fail "$zip does not match its checksum"
    sign "$zip"
  done
  echo "Upload each .sig beside its zip, to the same release."
  exit 0
fi
[ $# -eq 0 ] || fail "unknown argument $1"

"$ROOT/Lab/scripts/package-agent.sh"
VERSION="$(cat .build/lab-agent/VERSION)"
TAG="lab-agent-v$VERSION"
DIR="$ROOT/.build/lab-agent"
sign "$DIR/grlab-macos-$VERSION.tar.gz"
cat <<MSG

Not published. To publish (prerelease), run:

  gh release create $TAG \\
    "$DIR/grlab-macos-$VERSION.tar.gz" \\
    "$DIR/grlab-macos-$VERSION.tar.gz.sha256" \\
    "$DIR/grlab-macos-$VERSION.tar.gz.sig" \\
    --repo Sibhimanyu/greenroom --prerelease \\
    --title "Greenroom Lab agent $VERSION" \\
    --notes "grlab $VERSION: the tester-device agent for Greenroom Lab. Install: curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh"

Windows zips come from CI, run by hand with "release" ticked (a push builds grlab-dev-* zips, which are not releases): download them with their .sha256, run "Lab/scripts/release-agent.sh sign-windows <zip>...",
and upload the .sig files to the same release. Without its .sig no installed agent takes a package.

Then write the version into docs/lab/latest (the installer reads it, no GitHub API) and push it with docs/lab/install.sh to main.
(until then testers can use GRLAB_VERSION=$VERSION or GRLAB_TARBALL=<file> with a local copy of the script).
MSG
