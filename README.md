# Pilcrow

Pilcrow helps you store, organize, cite your documents, including papers, blog posts, books, and more, and helps you read and study these documents with the power of Anki. 

Pilcrow's study mode uses the same technique as the PBIR add-on of Anki (https://ankiweb.net/shared/info/947343023?cb=1797508259211), created by the same author. Its core idea comes from Dr. Woźniak's incremental reading, a learning technique to read multiple documents in parallel while editing, extracting, and creating flash cards out of them. 

Pilcrow reimagines incremental reading by treating paragraphs as the basic unit of reading. Instead of having the user manually extract paragraphs from a long document, Pilcrow detects paragraphs and create one card for each paragraph, allowing the user edit, merge, and further extract subparts from them while studying. Each card shows its paragraph in the context, with the surrounding paragraphs dimmed, so that the user stays focused and never loses track of the reading materials. By automating paragraph extraction, it aims to make reading and studying streamlined and comfortable, while facilitating comprehension. 

## Development

It is a Mac-first app built on Anki's Rust core, with a SwiftUI front end, and it reads and writes the documents and notes
of the Anki add-on Paragraph-Based Incremental Reading (PBIR), so the two can share a collection. The Linux version has the same core and the app's logic and a GTK, libadwaita and WebKitGTK front end; building and
packaging it is in `linux/README.md`, and installing it in `linux/INSTALL.md`. 

What Pilcrow does is described in its help (`Help/Pilcrow.help`, Help ▸ Pilcrow Help in the app); how the code works
is in its comments. This file is for building and working on Pilcrow. 

The repository owner uses Claude Code and may use other AI models for maintaining the repository. 

## Requirements

- macOS 26 or later, and Xcode with Swift 6.2 or later.
- Homebrew's `rustup`, `protobuf` (`protoc`, expected at `/opt/homebrew/bin/protoc`) and `swift-protobuf`
  (`protoc-gen-swift`, in step with the swift-protobuf version in `App/Package.swift`, 1.38.1).
- A network connection for the first build, which downloads the Rust and Swift dependencies.

## Building

```
scripts/build-core.sh        # build Pilcrow's Rust core (vendor/anki) and generate the Swift code
scripts/build-app.sh         # make build/Pilcrow.app and install it in ~/Applications
open ~/Applications/Pilcrow.app
```

Run the copy in `~/Applications`, not the one in `build/`: Help can't show a help book registered from
`~/Documents`. The script builds the release configuration and also zips the app into `build/`, for a release's
download; `scripts/build-app.sh debug` builds the debug configuration instead, without the zip.

The checks run without the UI, in a new collection:

```
swift build --package-path App --product ircheck
App/.build/debug/ircheck
```

Pilcrow's collection is `~/Library/Application Support/Pilcrow/collection.anki2`.

## Layout

- `App/Sources/Pilcrow`: the app.
- `App/Sources/PilcrowLinux`: the Linux app's GTK and WebKitGTK front end; it builds with the logic files of
  `App/Sources/Pilcrow` that `App/Package.swift` names.
- `App/Sources/AnkiCore`: Anki's core through the Rust bridge, and the documents and notes.
- `App/Sources/ircheck`: the checks.
- `App/Sources/deckcopy`: File ▸ Copy PBIR Decks from Anki… and to Anki… from the command line.
- `App/AppIcon.icon`: the app icon.
- `Help/Pilcrow.help`: the help book.
- `bridge`: the Rust library that gives the Swift code Anki's core, and the generator of its Swift methods.
- `linux`: the Linux build's start script, installer, desktop entry, notes and Docker files.
- `vendor/anki`: the parts of Anki 26.09.2 (commit bb0dd6d1310afe290dea5e5a440400f851789936) that Pilcrow builds from.
- `vendor/Readability`: Mozilla Readability, which import runs.
- `vendor/PBIR/import.js`: the add-on's `ir2/import.js`, which makes an article an IR2 document; the two files are
  the same. The card page uses its constants and helpers too.

## Anki

Pilcrow's copy of Anki (`vendor/anki`) is the part of Anki 26.09.2 that Pilcrow builds from, unchanged: its core
(`rslib`), the protobuf messages (`proto`), the translations (`ftl`), and the other crates its Cargo workspace lists.
Anki's desktop app, web front end, Python library and documentation are left out.

What Pilcrow does differently from Anki, it does in Swift: its statistics (`App/Sources/AnkiCore/IRStatistics.swift`),
for one, count a card as mature from an interval of 61 days, not 21.

## License

Pilcrow is free software under the GNU Affero General Public License, version 3 or later (`LICENSE`). It includes
Anki (`vendor/anki`), under the same license with the exceptions listed in `vendor/anki/LICENSE`, and Mozilla
Readability (`vendor/Readability`), under the Apache License 2.0.
