#!/bin/sh
# Takes pictures of the app with the memos of the sample. `mac` or `phone` first, then the folder of the build, then where the pictures go.
set -eu
export TZ=Asia/Seoul SIMCTL_CHILD_TZ=Asia/Seoul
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
    take mac-light light /app/p/release -size 1360x860
    take mac-dark dark /app/p/release -size 1360x860
    take mac-blocks light /app/p/blocks -size 1360x1240
    take mac-files light /app/p/garden -size 1360x1240
    take mac-study light /app/p/study -size 1360x1240
    take mac-study-dark dark /app/p/study -size 1360x1240
    take mac-quote light /app/p/run -size 1360x860 -insert articleQuote
    take mac-sum light /app/p/run -size 1360x860 -type ' 12 * 3 ='
    take mac-find light /app/p/blocks -size 1360x860 -find 무
    take mac-slash light /app/p/run -size 1360x860 -type ' /'
    take mac-history light "/app/p/trip?in=all&history=third" -size 1360x860
    take mac-authors light "/app/p/trip?in=all&history=third" -size 1360x860 -authors YES
    take mac-look light /app/p/book -size 1360x1000 -look YES
    take mac-paper dark /app/p/book -size 1360x1000
    take mac-icon light /app/p/book -size 1360x860 -dialog icon
    take mac-drawing light /app/p/run -size 1360x860 -insert drawing
    take mac-files-dark dark /app/p/garden -size 1360x1240
    take mac-narrow light /app/p/trip -size 900x700
    take mac-peek light /app/p/release -size 1360x860 -beside trip
    take mac-over light /app/p/release -size 1360x860 -over trip
    take mac-rail light /app/p/release -size 1360x860 -memo-sidebar YES
    take mac-search light /app/all -size 1360x860 -dialog search
    take mac-smart light /app/all -size 1360x860 -dialog smart
    take mac-quick light /app/all -size 1360x860 -dialog quick
    take mac-sheet light /app/p/blocks -sheet 1
    take mac-sheet-study dark /app/p/study -sheet 1
    take mac-start light /app/home -size 1360x860
    take mac-library light /app/library -size 1360x860
    take mac-attachments light "/app/p/garden?in=files&file=plan" -size 1360x860
    take mac-tags light "/app/tags?tag=주말" -size 1360x860
    take mac-settings light /app/settings/general -size 1360x860
    take mac-settings-dark dark /app/settings/writing -size 1360x860
    take mac-connect light /app/settings/connect -size 1360x1000
    for view in table board calendar timeline gallery list chart feed form dashboard; do
        take "mac-db-$view" light "/app/p/moving?view=view-$view" -size 1360x860
    done
    take mac-db-dark dark "/app/p/moving?view=view-board" -size 1360x860
    take mac-db-row light "/app/p/moving?view=view-table&row=row-books" -size 1500x860
    take mac-db-page light /app/p/row-books -size 1500x860
    take mac-db-memo light /app/p/move-memo -size 1360x1000
    take mac-tasks light /app/tasks -size 1360x860
    take mac-talk light "/app/p/release?thread=slow" -size 1500x960
    take mac-talk-dark dark "/app/p/release?thread=notice" -size 1360x960
    take mac-share light /app/p/release -size 1360x860 -dialog share
    take mac-publish light /app/p/release -size 1360x860 -dialog publish
    take mac-inbox light /app/inbox -size 1360x860
    take mac-shared light /app/shared -size 1360x860
else
    take "$4-home" light /app
    take "$4-list" light /app/all
    take "$4-memo" light /app/p/release
    take "$4-memo-dark" dark /app/p/release
    take "$4-blocks" light /app/p/blocks
    take "$4-files" light /app/p/garden
    take "$4-study" light /app/p/study
    take "$4-look" light /app/p/book
    take "$4-history" light "/app/p/trip?in=all&history="
    take "$4-version" light "/app/p/trip?in=all&history=third"
    take "$4-drawing" light /app/p/run -insert drawing
    take "$4-search" light /app/all -dialog search
    take "$4-settings" light /app/settings
    take "$4-general" light /app/settings/general
    take "$4-attachments" light /app/files
    take "$4-library" light /app/library
    take "$4-db-table" light /app/p/moving
    take "$4-db-board" light "/app/p/moving?view=view-board"
    take "$4-db-calendar" light "/app/p/moving?view=view-calendar"
    take "$4-db-form" light "/app/p/moving?view=view-form"
    take "$4-db-row" light /app/p/row-books
    take "$4-db-memo" light /app/p/move-memo
    take "$4-tasks" light /app/tasks
    take "$4-talk" light "/app/p/release?thread=slow"
    take "$4-inbox" light /app/inbox
    take "$4-share" light /app/p/release -dialog share
fi
