#!/bin/sh
# Builds and signs the app for a device, and gives it to the hub, from where it is installed.
#   release.sh ios|macos <build number> [--keep]
# --keep leaves the file in build/release and sends nothing. The keys come from the environment, see docs/release-app.md. Nothing here prints them.
set -eu
cd "$(dirname "$0")/../.."
platform=$1 build=$2 keep=${3:-}
hub=${MEMO_HUB:-https://api.gumyo.net/api/memo}
version=$(sed -n 's/.*MARKETING_VERSION = \([0-9.]*\);.*/\1/p' apple/Memo.xcodeproj/project.pbxproj | sort -u | tail -1)
work=$(mktemp -d)
out=build/release
mkdir -p "$out"

keychain=$work/memo.keychain-db
before=$(security list-keychains -d user | tr -d '"' | tr '\n' ' ')
clean() {
    # shellcheck disable=SC2086
    security list-keychains -d user -s $before > /dev/null 2>&1 || true
    security delete-keychain "$keychain" > /dev/null 2>&1 || true
    find "$work" -type f -delete
}
trap clean EXIT

key=$work/AuthKey_$ASC_KEY_ID.p8
printf '%s\n' "$ASC_KEY" > "$key"
sign="-allowProvisioningUpdates -authenticationKeyPath $key -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID"

case $platform in
    ios) destination='generic/platform=iOS' method=release-testing suffix=iOS inside=PlugIns ;;
    macos) destination='generic/platform=macOS' method=developer-id suffix=macOS inside=Contents/PlugIns ;;
    *) echo "ios or macos"; exit 1 ;;
esac

if [ "$platform" = macos ]; then
    # Apple gives a Developer ID certificate only to the owner of the account, so it comes along. Nobody needs the password of this keychain.
    pass=$(uuidgen)
    security create-keychain -p "$pass" "$keychain"
    security set-keychain-settings -lut 3600 "$keychain"
    security unlock-keychain -p "$pass" "$keychain"
    printf '%s' "$DEVELOPER_ID_P12" | base64 -D > "$work/memo.p12"
    security import "$work/memo.p12" -k "$keychain" -P "$DEVELOPER_ID_PASSWORD" -T /usr/bin/codesign > /dev/null
    security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$keychain" > /dev/null
    # shellcheck disable=SC2086
    security list-keychains -d user -s "$keychain" $before
fi

archive=build/Memo-$platform.xcarchive
echo "Building $version ($build) for $platform"
xcodebuild archive -project apple/Memo.xcodeproj -scheme Memo -configuration Release -derivedDataPath build -skipPackagePluginValidation \
    -destination "$destination" -archivePath "$archive" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$build" > "build/release-$platform.log" 2>&1 || {
    grep 'error:' "build/release-$platform.log" | sort -u | head -100
    exit 1
}

# The export reads from the signature what the app may do, so it gets one without a certificate first. A development certificate is not needed that way.
app=$archive/Products/Applications/Memo.app
for extension in "$app/$inside"/*.appex; do codesign -f -s - --entitlements "apple/Support/Extension-$suffix.entitlements" "$extension"; done
codesign -f -s - --options runtime --entitlements "apple/Support/Memo-$suffix.entitlements" "$app"

cat > "$work/options.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>$method</string>
    <key>destination</key><string>export</string>
    <key>signingStyle</key><string>automatic</string>
    <key>teamID</key><string>$APPLE_TEAM_ID</string>
</dict>
</plist>
PLIST
# shellcheck disable=SC2086
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$work/options.plist" -exportPath "build/export-$platform" $sign > "build/export-$platform.log" 2>&1 || {
    grep -E 'error|Error' "build/export-$platform.log" | sort -u | head -40
    exit 1
}

if [ "$platform" = ios ]; then
    file=$out/Memo.ipa
    cp "build/export-ios/Memo.ipa" "$file"
else
    # Apple looks through the app once, so that a Mac opens it without a warning.
    ditto -c -k --keepParent build/export-macos/Memo.app "$work/Memo.zip"
    xcrun notarytool submit "$work/Memo.zip" --key "$key" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait --timeout 20m
    xcrun stapler staple build/export-macos/Memo.app
    file=$out/Memo-$version.zip
    ditto -c -k --keepParent build/export-macos/Memo.app "$file"
fi
echo "$file is ready"
[ "$keep" != --keep ] || exit 0

size=$(stat -f %z "$file")
ask() { curl -sS --fail-with-body -X POST "$hub/app/builds$1" -H "Authorization: Bearer $MEMO_RELEASE_TOKEN" -H 'Content-Type: application/json' -d "$2"; }
url=$(ask "" "{\"platform\":\"$platform\",\"version\":\"$version\",\"build\":$build,\"size\":$size,\"fileName\":\"$(basename "$file")\"}" | jq -r .data.uploadUrl)
curl -sS --fail -T "$file" "$url" > /dev/null
ask "/$platform/$build/done" '{}' > /dev/null
echo "The hub has $version ($build) for $platform"
