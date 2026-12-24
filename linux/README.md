# Pilcrow for Linux: how it is built

Pilcrow for Linux keeps the Mac app's code below its windows: Anki's Rust core
(bridge/), AnkiCore, and the logic files in App/Sources/Pilcrow (BrowserModel,
BrowserItems, BrowserList, CollectionModel, ReviewModel, IRPage, IRPageScript,
MenuItems, Text, DocumentImport, DocumentInfoDraft). App/Package.swift compiles
them on Linux into the product PilcrowLinux, together with
App/Sources/PilcrowLinux, which draws the windows with GTK 4 and libadwaita and
the pages (lists, cards, documents, statistics) with WebKitGTK 6.0.
App/Sources/CGtk is the C module that gives Swift those libraries.

The Mac's files are written for the Mac alone, with no condition for Linux in
them. What they use and Linux doesn't have, Linux gives them under the same name:
App/Sources/AnkiCoreLinux is part of AnkiCore on Linux and TextDecoding.swift part
of the app, each in place of the Mac's file of that name; App/Sources/StandIns has
modules called SwiftUI, WebKit and CryptoKit, for the shared files' imports; and
Platform.swift, WebView.swift and PilcrowDesktop have the types those files use.
A new Mac file needs nothing here, unless the shared ones use it: App/Package.swift
names those it shares, under the Mac's part. swift-crypto is a dependency on Linux
and Windows only, at one version, so building there adds it to Package.resolved.
Leave that change out of a commit.

Installing and trying a built package: see INSTALL.md.

## A release's downloads

.github/workflows/linux.yml builds both on GitHub, each on its own processor, runs
the checks, and tries each package on a clean Ubuntu 24.04 and 26.04: it opens
Pilcrow, imports a document and takes a picture of the window. Publishing a release
runs it on the release's tag; once every try passes, it attaches the two .tar.gz
files and adds a "Download for Linux" section with their checksums to the notes.
If a build or try fails, nothing is attached and that section points to the latest
earlier release that has Linux downloads. .github/workflows/windows.yml does the
same for Windows. Leave those sections out of the notes you write.

To build and try a commit without a release, run it by hand; the files are the
run's artifacts:

```
gh workflow run linux.yml
```

## Build on Linux (x86_64)

Tested on Ubuntu 24.04 with Swift 6.2 (the `swift:6.2-noble` image), Rust from
rustup (bridge/rust-toolchain.toml picks the version) and Ubuntu's protoc.
linux/docker/Dockerfile is that build system as an image, with Xvfb and the
tools used to test the app without a screen.

1. Libraries and tools:

   ```
   sudo apt install libgtk-4-dev libadwaita-1-dev libwebkitgtk-6.0-dev libssl-dev \
     libsqlite3-dev libgdk-pixbuf-2.0-dev protobuf-compiler pkg-config build-essential
   ```

2. protoc-gen-swift 1.38.1, the version the Mac build uses:

   ```
   git clone --branch 1.38.1 --depth 1 https://github.com/apple/swift-protobuf
   (cd swift-protobuf && swift build -c release --product protoc-gen-swift)
   ```

3. Anki's core and the generated Swift code:

   ```
   scripts/build-core-linux.sh swift-protobuf/.build/release/protoc-gen-swift
   ```

4. The app, with the Swift runtime built in, so the computers that run it need
   no Swift:

   ```
   swift build --package-path App -c release --static-swift-stdlib --product PilcrowLinux
   ```

   The checks: `swift build --package-path App --product ircheck` and run
   `App/.build/debug/ircheck`.

5. The package, in build/linux:

   ```
   scripts/package-linux.sh
   ```

## Build for 64-bit ARM (aarch64) on an x86_64 computer

linux/cross/Dockerfile makes an image with Ubuntu 24.04's ARM libraries and the
ARM Swift runtime; linux/cross/build-aarch64.sh builds Anki's core and the app
for ARM in it (its first lines say how to run it). Run step 3 above first. Then
`scripts/package-linux.sh aarch64`.

On an ARM Linux computer itself, the steps for x86_64 above apply unchanged.

## Where Linux differs from the Mac

- Folders: the collection is in $XDG_DATA_HOME/Pilcrow (~/.local/share/Pilcrow)
  and Anki's profiles in $XDG_DATA_HOME/Anki2, where Anki keeps them on Linux.
  Settings are in $XDG_CONFIG_HOME (~/.config/PilcrowLinux.plist).
- Pictures (ImageIO on the Mac) go through gdk-pixbuf (AnkiCoreLinux/IRPicture.swift).
- PDFs show in WebKit's own PDF viewer.
- Statistics are drawn in a page instead of with Swift Charts.
- Help ▸ Pilcrow Help shows Help/Pilcrow.help in a window of its own.
- Import reads Readability's scripts and import.js from beside the app, where
  scripts/package-linux.sh puts them.
