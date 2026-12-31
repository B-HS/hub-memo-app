#!/bin/sh
# Builds the core for the Apple platforms. Names of Rust targets as arguments build only those.
set -eu
cd "$(dirname "$0")/../.."
apple/scripts/bindings.sh
[ $# -gt 0 ] || set -- aarch64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim
export MACOSX_DEPLOYMENT_TARGET=15.0 IPHONEOS_DEPLOYMENT_TARGET=18.0
headers=target/swift-headers
mkdir -p "$headers"
cp target/swift-bindings/memo_coreFFI.h "$headers/"
cat > "$headers/module.modulemap" <<'EOF'
module MemoCoreFFI {
    header "memo_coreFFI.h"
    export *
}
EOF
targets=$#
for target in "$@"; do
    cargo rustc --release --package memo-core --target "$target" --crate-type staticlib
    set -- "$@" -library "target/$target/release/libmemo_core.a" -headers "$headers"
done
shift "$targets"
framework=apple/MemoKit/MemoCoreFFI.xcframework
rm -rf "$framework"
xcodebuild -create-xcframework "$@" -output "$framework"
