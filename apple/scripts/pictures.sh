#!/bin/sh
# Takes pictures of the app with the memos of the sample. `mac` or `phone` first, then the folder of the build, then where the pictures go.
set -eu
kind=$1 app=$2 out=$3
mkdir -p "$out"

take() {
    name=$1 theme=$2 address=$3
    shift 3
    if [ "$kind" = mac ]; then
        perl -e 'alarm 25; exec @ARGV' "$app/Contents/MacOS/Memo" -sample YES -open "$address" -memo-theme "$theme" -memo-locale ko -picture "$out/$name.png" "$@" || echo "no picture: $name"
    else
        xcrun simctl launch --terminate-running-process booted net.gumyo.memo -sample YES -open "$address" -memo-theme "$theme" -memo-locale ko "$@"
        sleep 4
        xcrun simctl io booted screenshot "$out/$name.png"
    fi
}

if [ "$kind" = mac ]; then
    take mac-light light /app/all/release -size 1360x860
    take mac-dark dark /app/all/release -size 1360x860
    take mac-narrow light /app/all/release -size 900x700
else
    take "$4-home" light /app
    take "$4-list" light /app/all
    take "$4-memo" light /app/all/release
    take "$4-memo-dark" dark /app/all/release
fi
