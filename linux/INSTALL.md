# Pilcrow for Linux: installing and trying it

This is a first build of Pilcrow for Linux. Please try it on a **copy** of your
collection, never on the one your Mac uses, until you trust it.

Version 0.4 for Linux is built from Pilcrow 0.4 for the Mac. Its windows follow
GNOME's style (libadwaita): light or dark as the desktop is set, and the lists,
statistics and help pages take the same accent color as the buttons.

There are two downloads; pick the one for your computer's processor:

- `pilcrow-0.4-linux-aarch64.tar.gz`: 64-bit ARM, for a Linux virtual machine on
  an Apple silicon Mac, or an ARM computer.
- `pilcrow-0.4-linux-x86_64.tar.gz`: Intel or AMD processors.

`uname -m` in a terminal tells which one you have (`aarch64` or `x86_64`).

## 1. What the computer needs

A Linux desktop with GTK 4, libadwaita and WebKitGTK 6.0. Use Ubuntu 26.04 or
Ubuntu 24.04. Both downloads were tested on a clean copy of each; the ARM download
was run in an emulator on an Intel computer, not yet on ARM hardware, so a
virtual machine on a Mac (UTM, for example) will be its first real run. The app
itself needs no Swift or Rust installed.

On Ubuntu, open a terminal and install the libraries and the book font (the same
line works on 26.04 and 24.04):

```
sudo apt install libgtk-4-1 libadwaita-1-0 libwebkitgtk-6.0-4 libcurl4t64 librsvg2-common fonts-texgyre fonts-dejavu-core
```

Most of these are already on an Ubuntu desktop; apt installs only what is missing.
`fonts-texgyre` gives the document pages their book typeface (TeX Gyre Pagella);
without it they use another serif font. `fonts-dejavu-core` has the small arrows
the lists use.

## 2. Unpack it

```
cd ~/Downloads
tar xzf pilcrow-0.4-linux-aarch64.tar.gz
cd pilcrow-0.4-linux-aarch64
```

(Use the x86_64 file name on an Intel or AMD computer.)

You can start Pilcrow from this folder with `./pilcrow`, or install it for your
user with `./install.sh`, which puts it in `~/.local/opt/pilcrow`, adds the
command `~/.local/bin/pilcrow` and adds Pilcrow to the desktop's app list.
`./install.sh --remove` takes it away again (your collection stays).

## 3. Try it on a copy of your collection

Pilcrow on Linux keeps its collection in `~/.local/share/Pilcrow`, as Pilcrow on
the Mac keeps it in `~/Library/Application Support/Pilcrow`. Both use the same
files, so a copy of the Mac's folder works on Linux.

To keep the test apart from everything else, use a test folder. When
`PILCROW_DATA` names a folder, Pilcrow keeps its collection, settings and cache
inside that folder only.

1. On the Mac, **quit Pilcrow** (and Anki, if it shares the collection), so the
   collection file holds all its changes.
2. Copy the folder `~/Library/Application Support/Pilcrow` from the Mac to the
   Linux computer, for example to `~/Downloads/Pilcrow`. A shared folder of the
   virtual machine, a USB stick or a zip file by mail all work. Copy, don't move.
3. On Linux, make the test folder and put the copy in it:

   ```
   mkdir -p ~/pilcrow-test/data
   cp -R ~/Downloads/Pilcrow ~/pilcrow-test/data/
   ```

   The collection is then `~/pilcrow-test/data/Pilcrow/collection.anki2`, with
   its documents in `~/pilcrow-test/data/Pilcrow/collection.media`.
4. Start Pilcrow on the test folder:

   ```
   PILCROW_DATA=~/pilcrow-test ./pilcrow
   ```

   (or `PILCROW_DATA=~/pilcrow-test ~/.local/bin/pilcrow` after `./install.sh`).

Started without `PILCROW_DATA`, Pilcrow uses `~/.local/share/Pilcrow`, and
creates an empty collection there if there is none.

### Copying decks from Anki on Linux

File ▸ Copy PBIR Decks from Anki… reads Anki's profiles from the `Anki2` folder
beside Pilcrow's folder: `~/.local/share/Anki2`, where Anki keeps them on Linux,
or `~/pilcrow-test/data/Anki2` when you use `PILCROW_DATA=~/pilcrow-test`. (Anki
installed as a Flatpak keeps its profiles in `~/.var/app/net.ankiweb.Anki/data/Anki2`
instead, which Pilcrow doesn't read: copy the profile folder from there.) To try
it on a copy, copy Anki's profile folder (for example `User 1`, with its
`collection.anki2` and `collection.media`) into `~/pilcrow-test/data/Anki2/`.
Quit Anki first: Pilcrow refuses a collection that has unsaved changes beside it
(a `-wal` file). Pilcrow backs up both collections in its `Backups` folder before
it copies.

## 4. Keyboard

The menus and shortcuts are the Mac's, with Ctrl in place of ⌘ and Alt in place
of ⌥. Settings (Ctrl+,) and Quit are in the File menu; About Pilcrow is in the
Help menu. The help (Help ▸ Pilcrow Help) is the Mac's help, so it still says ⌘.

To search a page's paragraph cards, start typing in the browser window or press
Ctrl+F; Esc clears the search and goes back to the page.

## 5. What is not there yet

- Pilcrow doesn't reopen the windows that were open when it quit.
- Documents can't be dragged into dossiers or into the window; use the context
  menu's Add to Dossier and File ▸ Import.
- The Edit menu has no Undo, Cut, Copy or Paste items; in text fields the usual
  keys (Ctrl+Z, Ctrl+X, Ctrl+C, Ctrl+V) work.
- Fields such as Authors in Get Info don't suggest earlier entries.

## If it doesn't start

Run it from a terminal (`./pilcrow`). If a library is missing it names it, and the
top of the `pilcrow` script lists the packages for Ubuntu. Anything
else it prints there is useful to send back.
