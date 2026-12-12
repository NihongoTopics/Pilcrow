#!/bin/bash
# Builds Pilcrow for 64-bit ARM Linux (aarch64) on an x86_64 machine, inside the image
# that linux/cross/Dockerfile makes:
#   docker build -t pilcrow-cross linux/cross
#   docker run --rm -v "$PWD":/src -v ~/.cargo:/root/.cargo -v ~/.rustup:/root/.rustup \
#     pilcrow-cross /src/linux/cross/build-aarch64.sh
# (the folders ~/.cargo and ~/.rustup give it the host's rustup, with the Rust target
# added once: rustup target add aarch64-unknown-linux-gnu).
# Run scripts/build-core-linux.sh on the host first: the generated Swift code is the same
# for both architectures. Makes App/.build-aarch64/release/PilcrowLinux.
set -euo pipefail
src=${SRC:-/src}

# Anki's core for aarch64.
export PATH=/root/.cargo/bin:$PATH
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc
export CC_aarch64_unknown_linux_gnu=aarch64-linux-gnu-gcc AR_aarch64_unknown_linux_gnu=aarch64-linux-gnu-ar
# Build scripts run on the host, compiled with clang (the image has no gcc for x86_64).
export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=clang CC_x86_64_unknown_linux_gnu=clang CXX_x86_64_unknown_linux_gnu=clang++ HOST_CC=clang
export PKG_CONFIG_ALLOW_CROSS=1 PKG_CONFIG_PATH=/usr/lib/aarch64-linux-gnu/pkgconfig PKG_CONFIG_LIBDIR=/usr/lib/aarch64-linux-gnu/pkgconfig
export PROTOC=/usr/bin/protoc
(cd "$src/bridge" && cargo build --release -p ankibridge --target aarch64-unknown-linux-gnu)

# The app, with the aarch64 Swift runtime the image copied to /opt/swift-aarch64
# (linux/cross/pilcrow-aarch64.artifactbundle describes it to SwiftPM).
mkdir -p /opt/swift-aarch64/usr/lib/clang
ln -sfn /usr/lib/clang/17 /opt/swift-aarch64/usr/lib/clang/17
ln -sfn /opt/swift-aarch64/usr/lib/swift/linux/aarch64 /usr/lib/swift/linux/aarch64
ln -sfn /opt/swift-aarch64/usr/lib/swift_static/linux/aarch64 /usr/lib/swift_static/linux/aarch64
unset PKG_CONFIG_LIBDIR
export PKG_CONFIG_PATH=/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig
# Foundation built in (--static-swift-stdlib) links libcurl and libxml2 by name. The image has
# their ARM libraries without the -dev packages (which clash with the x86_64 ones), so the names
# the linker looks for are links to them.
for lib in curl:libcurl.so.4 xml2:libxml2.so.2; do
  [ -e /usr/lib/aarch64-linux-gnu/lib${lib%%:*}.so ] || ln -s "${lib#*:}" /usr/lib/aarch64-linux-gnu/lib${lib%%:*}.so
done
export PILCROW_BRIDGE_DIR="$src/bridge/target/aarch64-unknown-linux-gnu/release"
swift sdk remove aarch64-noble >/dev/null 2>&1 || true
swift sdk install "$src/linux/cross/pilcrow-aarch64.artifactbundle"
cd "$src/App"
swift build --swift-sdk aarch64-noble --scratch-path .build-aarch64 -c release \
  --static-swift-stdlib --product PilcrowLinux
