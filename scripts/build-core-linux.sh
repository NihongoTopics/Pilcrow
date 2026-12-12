#!/bin/bash
# Linux version of scripts/build-core.sh: builds Pilcrow's copy of Anki's Rust core
# (bridge/target/release/libankibridge.a) and generates the Swift code that talks
# to it into App/Sources/AnkiCore/Generated.
# Needs rustup (bridge/rust-toolchain.toml picks the Rust version), protoc, and
# protoc-gen-swift 1.38.1 (built from swift-protobuf's tag 1.38.1:
# "swift build -c release --product protoc-gen-swift"), given as the first argument
# or found on PATH.
# Usage: scripts/build-core-linux.sh [path/to/protoc-gen-swift]
set -euo pipefail

ir=$(cd "$(dirname "$0")/.." && pwd)
plugin=${1:-$(command -v protoc-gen-swift)}
# bridge/.cargo/config.toml names Homebrew's protoc, for the Mac.
export PROTOC=${PROTOC:-$(command -v protoc)}

(cd "$ir/bridge" && cargo build --release -p ankibridge -p codegen)

generated="$ir/App/Sources/AnkiCore/Generated"
rm -rf "$generated"
mkdir -p "$generated"
protoc --plugin=protoc-gen-swift="$plugin" \
  --proto_path="$ir/vendor/anki/proto" \
  --swift_out="$generated" \
  --swift_opt=Visibility=Public \
  --swift_opt=FileNaming=PathToUnderscores \
  "$ir"/vendor/anki/proto/anki/*.proto
"$ir/bridge/target/release/codegen" "$ir/bridge/target/anki_descriptors.bin" "$generated/BackendServices.swift"
echo "core built; Swift sources in $generated"
