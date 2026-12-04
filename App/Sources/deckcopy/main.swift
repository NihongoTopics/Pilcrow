// DeckCopy from the command line, to check it on copies of the collections:
// the Tier decks of <from>'s parent deck replace those of <to>'s, after both
// are backed up into <backups> (File ▸ Copy PBIR Decks from Anki… does the same).
//
// Usage: deckcopy <from collection.anki2> <parent> <to collection.anki2> <parent> <backups folder>

import AnkiCore
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 6 else {
    print("usage: deckcopy <from collection.anki2> <parent> <to collection.anki2> <parent> <backups folder>")
    exit(2)
}
let from = DeckCopy.Place(name: "From", collection: URL(fileURLWithPath: arguments[1]), root: arguments[2])
let to = DeckCopy.Place(name: "To", collection: URL(fileURLWithPath: arguments[3]), root: arguments[4])
do {
    let summary = try DeckCopy.run(from: from, to: to, backups: URL(fileURLWithPath: arguments[5]))
    print("copied: \(summary.copied.joined(separator: ", "))")
    print("emptied: \(summary.emptied.joined(separator: ", "))")
    print("cards in the Tier decks: \(summary.cards)")
    print("document files copied: \(summary.documentFiles)")
    print("backup: \(summary.backup.path)")
} catch {
    print(error.localizedDescription)
    exit(1)
}
