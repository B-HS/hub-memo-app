#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
apple/scripts/bindings.sh
cargo build --release --package memo-core
ffi=apple/MemoKit/Linux/MemoCoreFFI
mkdir -p "$ffi"
cp target/swift-bindings/memo_coreFFI.h "$ffi/"
cat > "$ffi/module.modulemap" <<'EOF'
module MemoCoreFFI {
    header "memo_coreFFI.h"
    link "memo_core"
    export *
}
EOF
