#!/bin/bash
# The joint test: the Mac app's own session code against the real server (in memory), the real agent and the real helper
# with synthetic devices, and one browser crew member. No window, no real screen, camera or microphone, nothing leaves this
# computer. Needs Node, Google Chrome and cargo. Not part of any normal run.
set -euo pipefail
cd "$(dirname "$0")/.."
LAB="$PWD"
export PATH="$HOME/.cargo/bin:$PATH"
[ -e ../server/lab/appsail/node_modules ] || npm ci --prefix ../server/lab/appsail --no-audit --no-fund
bash ../server/lab/build.sh >/dev/null
(cd Agent && cargo build -q -p labagent)
(cd Agent/helper && xcodegen generate -q --spec project.yml && xcodebuild build -quiet -project LabAgentHelper.xcodeproj -scheme grlab-helper \
  -configuration Debug -destination 'platform=macOS' -derivedDataPath "$LAB/../.build/LabHelperDerivedData") > /tmp/lab-joint-helper.log 2>&1 \
  || { grep -E "error:" /tmp/lab-joint-helper.log | head -20; exit 1; }
xcodegen generate -q
export TEST_RUNNER_LAB_JOINT=1
export TEST_RUNNER_LAB_NODE="$(command -v node)"
export TEST_RUNNER_LAB_NEWEST="$(sed -n 's/^version = "\(.*\)"/\1/p' Agent/Cargo.toml | head -1)"
export TEST_RUNNER_GRLAB_BIN="$LAB/Agent/target/debug/grlab"
export TEST_RUNNER_LABHELPER_BIN="$LAB/../.build/LabHelperDerivedData/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper"
for action in build test; do
  xcodebuild "$action" -project GreenroomLab.xcodeproj -scheme "$([ $action = build ] && echo GreenroomLab || echo GreenroomLabTests)" \
    -destination 'platform=macOS' -derivedDataPath "$LAB/../.build/LabDerivedData" \
    $([ $action = test ] && echo -only-testing:GreenroomLabTests/LabJointSessionTests) > /tmp/lab-joint-$action.log 2>&1 \
    || { grep -E "error:|BUILD|TEST" /tmp/lab-joint-$action.log | head -30; exit 1; }
done
grep -E "^joint:|error:|Executed [0-9]+ test|skipped|TEST" /tmp/lab-joint-test.log
