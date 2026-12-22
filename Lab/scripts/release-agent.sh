#!/bin/bash
# Builds the Greenroom Lab agent release assets (Lab/scripts/package-agent.sh) and PRINTS the command that publishes
# them. It never publishes anything itself: read the command, then run it yourself.
# Separate from scripts/release.sh, which releases Greenroom (the app) only. Tags here are lab-agent-v<version>,
# so the installer (docs/lab/install.sh) can find "the newest lab-agent-v* release" without touching Greenroom's.
set -euo pipefail
cd "$(dirname "$0")/../.."
"$PWD/Lab/scripts/package-agent.sh"
VERSION="$(cat .build/lab-agent/VERSION)"
TAG="lab-agent-v$VERSION"
DIR="$PWD/.build/lab-agent"
cat <<MSG

Not published. To publish (prerelease), run:

  gh release create $TAG \\
    "$DIR/grlab-macos-$VERSION.tar.gz" \\
    "$DIR/grlab-macos-$VERSION.tar.gz.sha256" \\
    --repo Sibhimanyu/greenroom --prerelease \\
    --title "Greenroom Lab agent $VERSION" \\
    --notes "grlab $VERSION: the tester-device agent for Greenroom Lab. Install: curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh"

Then write the version into docs/lab/latest (the installer reads it, no GitHub API) and push it with docs/lab/install.sh to main.
(until then testers can use GRLAB_VERSION=$VERSION or GRLAB_TARBALL=<file> with a local copy of the script).
MSG
