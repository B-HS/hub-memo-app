#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
made=target/swift-bindings
swift=apple/MemoKit/Sources/MemoCore/memo_core.swift
mkdir -p "$made" "$(dirname "$swift")"
cargo build --package memo-core --features bindgen
library=target/debug/libmemo_core.so
[ -f "$library" ] || library=target/debug/libmemo_core.dylib
target/debug/uniffi-bindgen generate --library "$library" --language swift --out-dir "$made"
sed 's/canImport(memo_coreFFI)/canImport(MemoCoreFFI)/; s/^\( *\)import memo_coreFFI/\1import MemoCoreFFI/' "$made/memo_core.swift" > "$swift"
