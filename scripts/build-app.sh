#!/bin/zsh
# Builds the Swift package and wraps it in Pilcrow.app, installed in
# ~/Applications in place of the one there, with build/Pilcrow.app a link to
# it, and zips it into build/Pilcrow-<version>-arm64.zip, the release's download.
# Release configuration, as the app in ~/Applications is the one people use: in
# debug, reading a collection takes three times as long. "debug" builds that
# instead, without the zip, for the debugger.
# Run scripts/build-core.sh first (and again whenever the Anki source changes).
#
# The app is in ~/Applications only, and build/ has a link to it, not a copy:
# the first launch of each version registers its help book from where the app
# is, and the help viewer, which is sandboxed, can't read the project folder
# (~/Documents). A copy in build/, with the same identifier and version, is one
# that Spotlight, Launchpad or a double-click can launch, and Help ▸ Pilcrow
# Help would then show a blank window, for every copy of that version.
set -euo pipefail

ir=${0:A:h:h}
config=${1:-release}
# The release's version, which names its download and its tag (v<release>).
release=0.5
installed=$HOME/Applications/Pilcrow.app

# Replacing the app while it runs leaves the help system registering the new
# help book without its own copy of it, and Help ▸ Pilcrow Help shows a blank window.
if ps -axo comm= | grep -Fqx -e "$installed/Contents/MacOS/Pilcrow" -e "$ir/build/Pilcrow.app/Contents/MacOS/Pilcrow"; then
  echo "Pilcrow is running: quit it, then build again." >&2
  exit 1
fi

# What the build makes isn't synced by iCloud, which would leave copies ("plugin 2.swift",
# "Pilcrow 2.app") that break the build: the folders are marked as Cargo marks its target folder.
for folder in "$ir/App/.build" "$ir/build"; do
  mkdir -p "$folder"
  xattr -w 'com.apple.fileprovider.ignore#P' 1 "$folder"
done

swift build --package-path "$ir/App" --configuration "$config"
binary="$(swift build --package-path "$ir/App" --configuration "$config" --show-bin-path)/Pilcrow"

# Assembled and signed outside the project: iCloud-synced folders add Finder
# attributes that codesign refuses.
staging=$(mktemp -d)
app="$staging/Pilcrow.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Pilcrow"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>Pilcrow</string>
  <key>CFBundleIdentifier</key><string>local.ankimac.ir</string>
  <key>CFBundleName</key><string>Pilcrow</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <!-- The app icon, compiled from App/AppIcon.icon below: these are the keys actool reports. -->
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <!-- Import from URL reads http:// pages too, as the add-on does. -->
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
  <!-- Help ▸ Pilcrow Help opens the help book (Apple Help Programming Guide: Help Book Registration). -->
  <key>CFBundleHelpBookFolder</key><string>Pilcrow.help</string>
  <key>CFBundleHelpBookName</key><string>local.ankimac.ir.help</string>
  <!-- A document's citation, a BibTeX file, as apps that read BibTeX, such as CotEditor, import it, for a Mac without them (UTType.bibtex). -->
  <key>UTImportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>org.tug.bibtex.bib</string>
      <key>UTTypeDescription</key><string>BibTeX Document</string>
      <key>UTTypeConformsTo</key><array><string>public.plain-text</string></array>
      <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>bib</string></array></dict>
    </dict>
  </array>
  <!-- What is dragged in the browser: the page a row opens, to Favorites or a dossier (PageDrag), and a
       dossier's among the dossiers (DossierDrag). -->
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>local.ankimac.ir.dossier</string>
      <key>UTTypeDescription</key><string>Pilcrow Dossier</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key><string>local.ankimac.ir.page</string>
      <key>UTTypeDescription</key><string>Pilcrow Page</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# The scripts the app reads from its Resources (BundledScript): Mozilla
# Readability and its test for a page that has an article, and the add-on's
# import.js, the same file as in the add-on.
cp "$ir/vendor/Readability/"*.js "$ir/vendor/PBIR/import.js" "$app/Contents/Resources/"

# The app icon: App/AppIcon.icon is an Icon Composer document,
# compiled as Xcode compiles one, into Assets.car (the
# icon with its dark, tinted and clear appearances) and AppIcon.icns.
xcrun actool --compile "$app/Contents/Resources" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 26.0 --target-device mac \
  --output-partial-info-plist "$staging/icon.plist" "$ir/App/AppIcon.icon" >/dev/null
rm "$staging/icon.plist"

# The help book (Help), with its search index made here (hiutil). ditto
# leaves out the iCloud folder's extended attributes, which codesign refuses.
help="$app/Contents/Resources/Pilcrow.help"
ditto --noextattr --norsrc "$ir/Help/Pilcrow.help" "$help"
# The help book's version changes with its content ("Version of the content
# of the help book", Apple Help Programming Guide): its last number is taken
# from a hash of the files, and stays the same while they don't change. The
# help system keeps its own copy of the book under the app's identifier and
# the app's version (HPDAppVersion in ~/Library/Caches/com.apple.helpd), and
# reads the book again only when that version changes, so Pilcrow's version
# ends with the same number: <release>.<number>.
content=$(cd "$ir/Help/Pilcrow.help" && find . -type f ! -name .DS_Store | LC_ALL=C sort | xargs shasum | shasum | cut -c1-7)
help_number=$((16#$content))
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.0.$help_number" -c "Set :CFBundleVersion 1.0.$help_number" \
  "$help/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $release.$help_number" "$app/Contents/Info.plist"
hiutil -I corespotlight -Caf "$help/Contents/Resources/en.lproj/Pilcrow.cshelpindex" "$help/Contents/Resources/en.lproj"

codesign --force --sign - "$app"
mkdir -p "${installed:h}"
rm -rf "$installed"
mv "$app" "$installed"
rmdir "$staging"
# A copy left there by an earlier build is forgotten by Launch Services first.
if [[ -d "$ir/build/Pilcrow.app" && ! -L "$ir/build/Pilcrow.app" ]]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -u "$ir/build/Pilcrow.app"
fi
rm -rf "$ir/build/Pilcrow.app"
ln -s "$installed" "$ir/build/Pilcrow.app"
echo "installed $installed, linked from $ir/build/Pilcrow.app"

if [[ $config == release ]]; then
  zip="$ir/build/Pilcrow-$release-arm64.zip"
  rm -f "$zip"
  ditto -c -k --norsrc --keepParent "$installed" "$zip"
  echo "zipped $zip"
fi
