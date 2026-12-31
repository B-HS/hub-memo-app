#!/bin/sh
# Builds, runs and checks the app on this Mac. docs/local-start.md says what each of them is for.
#   local.sh core | mac | phone | test | test-phone | kit | pictures [name] | errors
# Whatever follows `mac` or `phone` goes to the app, such as: local.sh mac -sample YES
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build
what=${1:-help}
[ $# -eq 0 ] || shift
bundle=net.gumyo.memo

# Without a team nothing is signed, and the app has no widgets, no share sheet and no keychain.
sign=CODE_SIGNING_ALLOWED=NO
if grep -qs '^DEVELOPMENT_TEAM *= *[A-Z0-9]' apple/Local.xcconfig; then sign=-allowProvisioningUpdates; fi

xcode() {
    log=build/$1.log
    shift
    echo "xcodebuild, see $log"
    if ! xcodebuild "$@" -project apple/Memo.xcodeproj -scheme Memo -derivedDataPath build -skipPackagePluginValidation \
        -IDEBuildingContinueBuildingAfterErrors=YES > "$log" 2>&1; then
        grep -E 'error:|✘|Fatal' "$log" | sort -u | head -200
        echo "failed, everything is in $log"
        exit 1
    fi
    grep -E '✔ Test run' "$log" || true
}

simulator() {
    id=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
found = [d for name, ds in json.load(sys.stdin)['devices'].items() if 'iOS' in name for d in ds if d['name'].startswith('iPhone')]
found.sort(key=lambda d: (d['state'] == 'Booted', d['name']))
print(found[-1]['udid'] if found else '')")
    [ -n "$id" ] || { echo "There is no iPhone simulator. Xcode > Settings > Components has one."; exit 1; }
    xcrun simctl boot "$id" 2> /dev/null || true
    xcrun simctl bootstatus "$id" > /dev/null
    open -a Simulator
}

build_mac() { xcode mac build-for-testing -destination 'platform=macOS,arch=arm64' "$sign"; }
build_phone() { xcode phone build-for-testing -destination "id=$id"; }

case $what in
    core) apple/scripts/core-apple.sh ;;
    mac)
        build_mac
        open -n build/Build/Products/Debug/Memo.app --args "$@"
        ;;
    phone)
        simulator
        build_phone
        xcrun simctl install "$id" build/Build/Products/Debug-iphonesimulator/Memo.app
        xcrun simctl launch --terminate-running-process "$id" "$bundle" "$@"
        ;;
    test)
        build_mac
        xcode test-mac test-without-building -destination 'platform=macOS,arch=arm64'
        ;;
    test-phone)
        simulator
        build_phone
        xcode test-phone test-without-building -destination "id=$id"
        ;;
    # The part without screens has its own tests, which are quick.
    kit) cd apple/MemoKit && swift test ;;
    pictures)
        build_mac
        PICTURES=${1:-.} apple/scripts/pictures.sh mac build/Build/Products/Debug/Memo.app build/pictures
        open build/pictures
        ;;
    errors) grep -hE 'error:' build/*.log | sort -u ;;
    *) sed -n '2,4p' "$0" ;;
esac
