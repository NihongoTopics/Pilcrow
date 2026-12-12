#!/bin/sh
# Installs Pilcrow for the current user, without root:
#   the app in ~/.local/opt/pilcrow, the command "pilcrow" in ~/.local/bin,
#   and Pilcrow in the desktop's app list (desktop entry and icon in ~/.local/share).
# Run it again to replace an installed Pilcrow. "./install.sh --remove" takes it away
# (the app only: your collection in ~/.local/share/Pilcrow stays).
set -e
here=$(dirname "$(readlink -f "$0")")
opt="$HOME/.local/opt/pilcrow"
bin="$HOME/.local/bin"
share="${XDG_DATA_HOME:-$HOME/.local/share}"
desktop="$share/applications/io.github.nihongotopics.Pilcrow.desktop"
icon="$share/icons/hicolor/256x256/apps/io.github.nihongotopics.Pilcrow.png"

if [ "$1" = "--remove" ]; then
  rm -rf "$opt"; rm -f "$bin/pilcrow" "$desktop" "$icon"
  echo "Pilcrow removed. Your collection is still in $share/Pilcrow."
  exit 0
fi

rm -rf "$opt"
mkdir -p "$opt" "$bin" "$(dirname "$desktop")" "$(dirname "$icon")"
cp -R "$here/lib" "$here/pilcrow" "$opt/"
ln -sf "$opt/pilcrow" "$bin/pilcrow"
sed "s|^Exec=pilcrow|Exec=$opt/pilcrow|" "$here/share/applications/io.github.nihongotopics.Pilcrow.desktop" > "$desktop"
cp "$here/share/icons/hicolor/256x256/apps/io.github.nihongotopics.Pilcrow.png" "$icon"
command -v update-desktop-database >/dev/null && update-desktop-database "$share/applications" 2>/dev/null || true
echo "Pilcrow installed in $opt. Start it from the app list or with: $bin/pilcrow"
