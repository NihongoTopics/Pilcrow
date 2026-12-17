#!/bin/bash
# Packs a built Pilcrow for Linux into build/linux/pilcrow-<version>-linux-<arch>.tar.gz:
# the start script (linux/pilcrow), an installer for one user, the desktop entry
# and icon, and in lib/pilcrow the app with what it reads beside itself
# (Readability's scripts and import.js for Import, Help/Pilcrow.help for Help).
# Build first, as linux/README.md says:
#   App/.build/release/PilcrowLinux, or for aarch64 on an x86_64 computer
#   App/.build-aarch64/release/PilcrowLinux (cross build, linux/cross)
# Usage: scripts/package-linux.sh [x86_64|aarch64]
set -euo pipefail

ir=$(cd "$(dirname "$0")/.." && pwd)
arch=${1:-$(uname -m)}
# The Mac release this Linux build follows: read from scripts/build-app.sh, and
# App.version (the About window) has to say the same.
release=$(sed -n 's/^release=//p' "$ir/scripts/build-app.sh")
grep -q "static let version = \"$release\"" "$ir/App/Sources/PilcrowLinux/App.swift" \
  || { echo "App.version in App/Sources/PilcrowLinux/App.swift is not $release." >&2; exit 1; }
if [ "$arch" = "$(uname -m)" ]; then
  binary="$ir/App/.build/release/PilcrowLinux" strip=strip
elif [ "$arch" = aarch64 ]; then
  binary="$ir/App/.build-aarch64/release/PilcrowLinux" strip=llvm-strip
else
  echo "Can't pack for $arch on this computer." >&2; exit 1
fi
[ -x "$binary" ] || { echo "No build at $binary: build it first (linux/README.md)." >&2; exit 1; }

name="pilcrow-$release-linux-$arch"
out="$ir/build/linux"
stage="$out/$name"
rm -rf "$stage"
mkdir -p "$stage/lib/pilcrow/Help" "$stage/share/applications" "$stage/share/icons/hicolor/256x256/apps"

cp "$binary" "$stage/lib/pilcrow/PilcrowLinux"
# A smaller download: the symbols are only for the debugger.
if command -v $strip >/dev/null; then $strip "$stage/lib/pilcrow/PilcrowLinux"; fi
cp "$ir/vendor/Readability/"*.js "$ir/vendor/PBIR/import.js" "$stage/lib/pilcrow/"
cp -R "$ir/Help/Pilcrow.help" "$stage/lib/pilcrow/Help/"
cp "$ir/linux/pilcrow" "$ir/linux/install.sh" "$stage/"
cp "$ir/linux/io.github.nihongotopics.Pilcrow.desktop" "$stage/share/applications/"
cp "$ir/linux/io.github.nihongotopics.Pilcrow.png" "$stage/share/icons/hicolor/256x256/apps/"
cp "$ir/linux/INSTALL.md" "$ir/LICENSE" "$stage/"
chmod +x "$stage/pilcrow" "$stage/install.sh"

tar -C "$out" -czf "$out/$name.tar.gz" "$name"
echo "$out/$name.tar.gz"
