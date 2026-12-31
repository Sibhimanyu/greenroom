#!/bin/sh
# Makes the media, builds, runs one case per line of arguments, and removes the media and the browser profile.
#   ./run.sh "--seconds 40" "--loss 1 --seconds 40" "--case wrongfp"
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/rtc-trial.XXXXXX")
trap 'rm -rf "$work"' EXIT
python3 -I "$here/gen_media.py" "$work/media"
export CARGO_PROFILE_DEV_DEBUG=0 CARGO_INCREMENTAL=0
"$HOME/.cargo/bin/cargo" build --release --quiet --manifest-path "$here/Cargo.toml"
n=0
for case in "$@"; do
  n=$((n + 1))
  # shellcheck disable=SC2086
  "$here/target/release/rtc-trial" --media "$work/media" --profile "$work/profile$n" $case
done
