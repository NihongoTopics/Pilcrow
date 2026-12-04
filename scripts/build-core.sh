#!/bin/zsh
# Builds Pilcrow's copy of Anki's Rust core (vendor/anki, through bridge)
# and generates the Swift code that talks to it into IR's package:
#   bridge/target/release/libankibridge.a
#   App/Sources/AnkiCore/Generated/*.pb.swift      (protoc-gen-swift)
#   App/Sources/AnkiCore/Generated/BackendServices.swift  (bridge/codegen)
set -euo pipefail

ir=${0:A:h:h}
export PATH="/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:$PATH"

cd "$ir/bridge"
cargo build --release -p ankibridge -p codegen

generated="$ir/App/Sources/AnkiCore/Generated"
rm -rf "$generated"
mkdir -p "$generated"
# Not synced by iCloud, which would leave copies ("anki_stats.pb 2.swift") that break the build.
xattr -w 'com.apple.fileprovider.ignore#P' 1 "$generated"

protoc \
  --proto_path="$ir/vendor/anki/proto" \
  --swift_out="$generated" \
  --swift_opt=Visibility=Public \
  --swift_opt=FileNaming=PathToUnderscores \
  "$ir"/vendor/anki/proto/anki/*.proto

"$ir/bridge/target/release/codegen" \
  "$ir/bridge/target/anki_descriptors.bin" \
  "$generated/BackendServices.swift"

echo "core built; Swift sources in $generated"
