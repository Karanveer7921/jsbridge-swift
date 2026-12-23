#!/bin/bash
# Builds and runs the iOS test suites on a simulator, exactly as CI does.
#
#   Scripts/test-ios.sh "iPhone 16 Pro" 18.6
#   Scripts/test-ios.sh "iPhone 16 Pro" 18.6 --xcode-26-packages
#
# --xcode-26-packages makes Xcode 27 prepare the package targets the way Xcode 26 does, to find link errors that only
# occur there. It uses an undocumented Xcode default, and still compiles with the selected Xcode.
set -euo pipefail

if [[ $# -lt 2 ]]; then
    echo "usage: $0 <simulator name> <iOS version> [--xcode-26-packages]" >&2
    exit 64
fi
name=$1
os=$2
options=()
case "${3:-}" in
"") ;;
--xcode-26-packages) options+=(-IDEEnableNewPackagePIFBuilder=NO) ;;
*)
    echo "unknown option: $3" >&2
    exit 64
    ;;
esac

cd "$(dirname "$0")/.."

udid=$(
    xcrun simctl list devices available --json |
        jq -r --arg name "$name" --arg runtime "iOS-${os//./-}" \
            '[.devices | to_entries[] | select(.key | endswith("." + $runtime)) | .value[] | select(.name == $name)][0].udid // empty'
)
if [[ -z "$udid" ]]; then
    echo "error: no available simulator named '$name' with iOS $os" >&2
    xcrun simctl list devices available >&2
    exit 1
fi

# Boot before building: a simulator is busy for minutes after its first boot, and tests started right away stall.
echo "Booting $name (iOS $os, $udid)"
xcrun simctl boot "$udid" 2>/dev/null || true # already booted

arguments=(-scheme JSBridge-iOS-Tests -destination "platform=iOS Simulator,id=$udid" ${options[@]+"${options[@]}"})
xcodebuild build-for-testing "${arguments[@]}"
xcrun simctl bootstatus "$udid" -b

# The first web views on a new simulator can take minutes or lose a page load while WebKit starts for the first time.
# CI simulators are always new, so run a few web view tests once and ignore the result. Every test runs for real below.
echo "Warming up WebKit"
if xcodebuild test-without-building "${arguments[@]}" \
    -only-testing:JSBridgeWebKitTests/WebViewSuites/Acceptance >/dev/null 2>&1; then
    echo "Warm-up finished"
else
    echo "Warm-up finished with failures (ignored: the same tests run again now)"
fi

xcodebuild test-without-building "${arguments[@]}"
