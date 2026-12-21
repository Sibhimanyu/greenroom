#!/bin/bash
# Builds liblabpairing.a for arm64 and x86_64 and joins them with lipo.
#   output: Lab/Agent/target/universal/liblabpairing.a   header: Lab/Agent/pairing-ffi/include/labpairing.h
# Needs: rustup target add aarch64-apple-darwin x86_64-apple-darwin (user-level, no root).
# Also builds the agent-side test oracle (pairing-ffi/examples/agent_oracle.rs) for this Mac's architecture
# at Lab/Agent/target/oracle/agent_oracle, which the Swift tests use.
set -euo pipefail
source "$HOME/.cargo/env"
cd "$(dirname "$0")/.."            # Lab/Agent
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"
for t in aarch64-apple-darwin x86_64-apple-darwin; do
  rustup target list --installed | grep -qx "$t" || rustup target add "$t"
  cargo build --release -p labpairing --target "$t" --quiet
done
mkdir -p target/universal target/oracle
# The static library path differs between cargo layouts; find what each target produced.
arm=$(find target -path "*aarch64-apple-darwin/release*" -name liblabpairing.a | head -1)
x86=$(find target -path "*x86_64-apple-darwin/release*" -name liblabpairing.a | head -1)
[ -n "$arm" ] && [ -n "$x86" ] || { echo "liblabpairing.a not found for both targets" >&2; exit 1; }
lipo -create "$arm" "$x86" -output target/universal/liblabpairing.a
cargo build --release -p labpairing --example agent_oracle --quiet
oracle=$(find target -path "*release*" -name agent_oracle -type f -perm -u+x | grep -v "\.d$" | grep -v apple-darwin | head -1)
[ -n "$oracle" ] && cp "$oracle" target/oracle/agent_oracle
lipo -info target/universal/liblabpairing.a
