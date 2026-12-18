# Pilcrow for Windows: parity checklist

Linux (`App/Sources/PilcrowLinux`, with the shared `App/Sources/PilcrowDesktop`) is the specification. Every row is one
feature: the Linux file it comes from, how a person reaches it on Windows, and what they observe. A Windows
build is at parity when every row is true.

- **Check** `Auto`: the driver checks the row through the Windows interface or reports `NOT-COVERED` if it has no check.
  A menu row it does not drive is `ENTRY` when the menu entry and its shortcut exist, which is not a pass.
  `Manual`: follow the steps on the packaged app. The driver reports these rows as `MANUAL`, not as passed.
- Source paths are relative to `App/Sources/PilcrowDesktop` (Commands.swift, ContextMenu.swift, BrowserPage.swift,
  CardPage.swift, DocumentBook.swift, Pager.swift, Shared.swift, SharedDialogs.swift, StatisticsPage.swift) or
  `App/Sources/PilcrowLinux` (everything else).
- Menu labels are written as the Windows menu bar shows them: `&` marks the mnemonic, a shortcut follows a tab.
  Mnemonics: &File, &Edit, &View, F&ormat, &Go, &Study, &Window, &Help. The `Enabled` rules are from the `enabled:`
  closures in Commands.swift; "browser" means the browser window has the keyboard, "study" the study window.
- Texts in quotes are compared as written.
- `scripts/parity-windows.ps1` reads this file: every `Auto` row without an automated check is a FAIL, so rows cannot be
  silently dropped.

On an unlocked Windows desktop, run `powershell -STA -File scripts/parity-windows.ps1 -Archive build\windows\Pilcrow-0.6-windows-x64.zip`.
The driver uses a temporary collection and writes a report under `build/windows/parity`. A failure or uncovered automatic check exits with code 1.


## Application

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `APP-launch-import` | App.swift | Start Pilcrow.exe with a file path argument | The browser opens (title Browser) and the named file is imported as a document, as File > Import Document would | Auto |
| `APP-data-folder` | Platform.swift; App.swift | Start with PILCROW_DATA set; without it the folder is %APPDATA%\Pilcrow | collection.anki2 lives in <PILCROW_DATA>\Pilcrow | Auto |
| `APP-single-instance` | App.swift (GtkApplication is single instance) | Start Pilcrow.exe again (with another file) while it runs | The second process exits, the running one comes forward and imports the file | Auto |
| `APP-quit` | App.swift; Commands.swift | File > Quit (Ctrl+Q) | The collection is closed, every window goes and the process exits with code 0 | Auto |
| `APP-collection-persist` | App.swift | Quit after studying, then read the collection with SQLite | Notes for the imported paragraphs and one revlog row per answer are saved | Auto |
| `APP-close-browser-quits` | BrowserWindow.swift | Close the Browser window (X or Alt+F4) | Closing the browser quits like File > Quit | Manual |
| `APP-activate-reload` | BrowserWindow.swift; StudyWindow.swift | Switch from another window or app to the Browser or Study window | The collection follows the day (Today, due counts) and the browser reloads its lists | Manual |
| `APP-theme` | Theme.swift | Change Windows dark/light mode and the accent colour while Pilcrow runs | Title bars follow dark mode; selections and highlights in pages use the new accent (--pl-accent) at once | Manual |
| `APP-dpi` | Gtk.swift (layout) | Drag the Browser to a monitor with another scale | Layout, text and icons stay sharp and correctly sized (PerMonitorV2) | Manual |
| `APP-first-window-size` | BrowserWindow.swift; StudyWindow.swift | Launch | Browser opens about 1400x800 (sidebar 220 wide, preview 360 wide); Study opens 1000x700 | Manual |

## Menu bar (Commands.swift)

Every item of `Commands.menuBar`, in menu order. Auto rows check that the item exists with its label, shortcut (when Windows exposes it) and enabled state in the stated windows (browser idle, study question, study answer).

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `MENU-bar` | Commands.swift | Look at the menu bar of the Browser, Study, Statistics, and Document windows | Top-level menus in order: &File, &Edit, &View, F&ormat, &Go, &Study, &Window, &Help (Windows mnemonics), same bar in each window. Help has its own navigation toolbar | Auto |
| `MENU-mnemonics` | Commands.swift | Press Alt+F, Alt+E, Alt+V, Alt+O, Alt+G, Alt+S, Alt+W, Alt+H | Each opens its menu (Format opens with Alt+O) | Auto |
| `MENU-file-new-dossier` | Commands.swift | File > New Dossier (Ctrl+N). Enabled: the browser has the keyboard and shows dossiers. | A new dossier is made and named (inline in the sidebar or the Rename Dossier box) | Auto |
| `MENU-file-new-dossier-from-selection` | Commands.swift | File > New Dossier from Selection (Ctrl+Shift+N). Enabled: documents are selected and the browser shows dossiers. | A dossier holding the selected documents is made and named | Auto |
| `MENU-file-add-to-dossier` | Commands.swift | File > Add to Dossier. Enabled: documents are selected and at least one dossier can take them. | Submenu lists every dossier that can take the selection by name; choosing one adds the documents | Auto |
| `MENU-file-rename-dossier` | Commands.swift | File > Rename Dossier. Enabled: a dossier that is not a Smart Dossier is the list shown. | The dossier's name becomes editable | Auto |
| `MENU-file-delete-dossier` | Commands.swift | File > Delete Dossier. Enabled: a dossier is the list shown. | Asks for confirmation, then deletes the dossier; its documents stay | Auto |
| `MENU-file-import-document` | Commands.swift | File > Import Document…. Enabled: the collection is open. | Brings the browser forward and opens the file chooser for HTML, plain text or Markdown | Auto |
| `MENU-file-import-url` | Commands.swift | File > Import from URL…. Enabled: the collection is open. | Brings the browser forward and asks for a web address | Auto |
| `MENU-file-export-citations` | Commands.swift | File > Export Citations…. Enabled: the selected documents have citations to export. | Opens a save dialog for Citations.bib | Auto |
| `MENU-file-copy-from-anki` | Commands.swift | File > Copy PBIR Decks from Anki…. Enabled: collection open, not studying, nothing importing. | Asks to confirm copying Anki's PBIR decks into Pilcrow | Auto |
| `MENU-file-copy-to-anki` | Commands.swift | File > Copy PBIR Decks to Anki…. Enabled: collection open, not studying, nothing importing. | Asks to confirm copying Pilcrow's decks into Anki | Auto |
| `MENU-file-open-document` | Commands.swift | File > Open Document. Enabled: a document's page is shown, or a card is being studied. | Submenu Source, Original, Current, PDF; choosing one opens that copy. The items share the one `open-document` action, so they are enabled together, as on Linux (a GAction has one enabled state) | Auto |
| `MENU-file-show-statistics` | Commands.swift | File > Show Statistics. Enabled: a document's page is shown and the collection is open. | Opens "<title> Statistics" | Auto |
| `MENU-file-show-list-statistics` | Commands.swift | File > Show List Statistics. Enabled: the list shown has statistics. | Opens "<list name> Statistics" | Auto |
| `MENU-file-toggle-favorite` | Commands.swift | File > Add to Favorites. Enabled: the shown page can be a favorite. Also reads: File > Remove from Favorites. | Adds the page to (or removes it from) Favorites; label flips | Auto |
| `MENU-file-save-smart-dossier` | Commands.swift | File > Save as a Smart Dossier. Enabled: a search's page is shown. | Saves the search as a Smart Dossier in the sidebar | Auto |
| `MENU-file-get-info` | Commands.swift | File > Get Info. Enabled: a card is studied, or the browser has info to show. | Opens Get Info for the document, documents or search | Auto |
| `MENU-file-make-missing-cards` | Commands.swift | File > Make Missing Paragraph Cards. Enabled: the shown document lacks paragraph cards. | Makes the missing paragraph cards | Auto |
| `MENU-file-change-tier` | Commands.swift | File > Change Tier. Enabled: documents selected that can move, or a card is studied. | Submenu Tier 1 to Tier 8 with the current one marked; choosing moves the documents (or the card's document) | Auto |
| `MENU-file-study-next` | Commands.swift | File > Study Next. Enabled: selected documents can be studied next. | Moves the documents' new cards to be studied next | Auto |
| `MENU-file-set-reminder` | Commands.swift | File > Set Reminder…. Enabled: selected documents can have a reminder. | Opens the Set Reminder form | Auto |
| `MENU-file-postpone` | Commands.swift | File > Postpone Document. Enabled: selected documents can be postponed. Also reads: File > Postpone Documents. | Asks to confirm, then postpones; label plural for several | Auto |
| `MENU-file-unbury` | Commands.swift | File > Unbury Cards. Enabled: selected documents have buried cards. | Unburies their cards | Auto |
| `MENU-file-mark-as-read` | Commands.swift | File > Mark as Read. Enabled: selected documents are completely new. | Marks the documents read | Auto |
| `MENU-file-remove-from-dossier` | Commands.swift | File > Remove from Dossier. Enabled: selected documents are in the listed dossier. | Removes them from the dossier | Auto |
| `MENU-file-delete-documents` | Commands.swift | File > Delete from Collection. Enabled: selected documents can be deleted. | Asks to confirm, then deletes the documents | Auto |
| `MENU-file-close-window` | Commands.swift | File > Close Window (Ctrl+W). Enabled: a window is active. | Closes the active window | Auto |
| `MENU-file-settings` | Commands.swift | File > Settings (Ctrl+,). Enabled: always. | Opens Settings | Auto |
| `MENU-file-quit` | Commands.swift | File > Quit (Ctrl+Q). Enabled: always. | Closes the collection and every window | Auto |
| `MENU-edit-deselect-all` | Commands.swift | Edit > Deselect All (Ctrl+Shift+A). Enabled: cards or paragraph cards are selected in the browser. | Clears the browser's selection | Auto |
| `MENU-edit-extract` | Commands.swift | Edit > Extract. Enabled: the card's front is shown in the study window. | Extracts the selection as its own paragraph | Auto |
| `MENU-edit-merge-previous` | Commands.swift | Edit > Merge Previous. Enabled: the studied paragraph has one before it. | Merges the paragraph into the previous one | Auto |
| `MENU-edit-merge-next` | Commands.swift | Edit > Merge Next. Enabled: the studied paragraph has one after it. | Merges the paragraph into the next one | Auto |
| `MENU-view-as-cards` | Commands.swift | View > as Cards (Ctrl+1). Enabled: the browser shows a list that can switch view. | Switches the list to cards; the current view is marked | Auto |
| `MENU-view-as-paragraphs` | Commands.swift | View > as Paragraphs (Ctrl+2). Enabled: the browser shows a list that can switch view. | Switches the list to paragraphs; the current view is marked | Auto |
| `MENU-view-as-documents` | Commands.swift | View > as Documents (Ctrl+3). Enabled: the browser shows a list that can switch view. | Switches the list to documents; the current view is marked | Auto |
| `MENU-view-as-authors` | Commands.swift | View > as Authors (Ctrl+4). Enabled: the browser shows a list that can switch view. | Switches the list to authors; the current view is marked | Auto |
| `MENU-view-as-subjects` | Commands.swift | View > as Subjects (Ctrl+5). Enabled: the browser shows a list that can switch view. | Switches the list to subjects; the current view is marked | Auto |
| `MENU-view-as-classifications` | Commands.swift | View > as Classifications (Ctrl+6). Enabled: the browser shows a list that can switch view. | Switches the list to classifications; the current view is marked | Auto |
| `MENU-view-as-websites` | Commands.swift | View > as Websites (Ctrl+7). Enabled: the browser shows a list that can switch view. | Switches the list to websites; the current view is marked | Auto |
| `MENU-view-as-types` | Commands.swift | View > as Types (Ctrl+8). Enabled: the browser shows a list that can switch view. | Switches the list to types; the current view is marked | Auto |
| `MENU-view-toggle-preview` | Commands.swift | View > Hide Preview (Ctrl+Shift+P). Enabled: the browser has the keyboard. Also reads: View > Show Preview. | Hides or shows the preview column; label flips | Auto |
| `MENU-view-source-text` | Commands.swift | View > Source Text. Enabled: the studied card can show its source text. | Toggles between the card and its source text; marked while on | Auto |
| `MENU-format-bold` | Commands.swift | Format > Bold (Ctrl+B). Enabled: the card's front is shown in the study window. | Applies bold to the selection; marked when the selection has it | Auto |
| `MENU-format-italic` | Commands.swift | Format > Italic (Ctrl+I). Enabled: the card's front is shown in the study window. | Applies italic to the selection; marked when the selection has it | Auto |
| `MENU-format-underline` | Commands.swift | Format > Underline (Ctrl+U). Enabled: the card's front is shown in the study window. | Applies underline to the selection; marked when the selection has it | Auto |
| `MENU-format-highlight` | Commands.swift | Format > Highlight. Enabled: the card's front is shown in the study window. | Applies highlight to the selection; marked when the selection has it | Auto |
| `MENU-format-superscript` | Commands.swift | Format > Superscript. Enabled: the card's front is shown in the study window. | Applies superscript to the selection; marked when the selection has it | Auto |
| `MENU-format-subscript` | Commands.swift | Format > Subscript. Enabled: the card's front is shown in the study window. | Applies subscript to the selection; marked when the selection has it | Auto |
| `MENU-go-back` | Commands.swift | Go > Back (Ctrl+[). Enabled: there is a place to go back to (studied card, or the preview's document page); Alt+Left also. | Goes back | Auto |
| `MENU-go-forward` | Commands.swift | Go > Forward (Ctrl+]). Enabled: there is a place to go forward to; Alt+Right also. | Goes forward | Auto |
| `MENU-study-study-list` | Commands.swift | Study > Study List. Enabled: the browser shows a list or document that can be studied. Also reads: Study > Study Document. | Submenu All, New, Review; choosing starts studying | Auto |
| `MENU-study-study-paragraph` | Commands.swift | Study > Study Paragraph. Enabled: exactly one studiable card or paragraph card is selected. Also reads: Study > Study Card. | Studies that card in the study window | Auto |
| `MENU-study-infinite-review` | Commands.swift | Study > Infinite Review. Enabled: always. | Toggles Infinite Review; marked while on | Auto |
| `MENU-study-flip` | Commands.swift | Study > Flip (Ctrl+Enter). Enabled: the card's question is shown. | Shows the answer | Auto |
| `MENU-study-answer-1` | Commands.swift | Study > Not Yet (1). Enabled: the card's answer is shown. | Answers the card as Not Yet | Auto |
| `MENU-study-answer-2` | Commands.swift | Study > Hard (2). Enabled: the card's answer is shown. | Answers the card as Hard | Auto |
| `MENU-study-answer-3` | Commands.swift | Study > Good (3). Enabled: the card's answer is shown. | Answers the card as Good | Auto |
| `MENU-study-answer-4` | Commands.swift | Study > Easy (4). Enabled: the card's answer is shown. | Answers the card as Easy | Auto |
| `MENU-study-answer-5` | Commands.swift | Study > Discard (5). Enabled: the card's answer is shown. | Answers the card as Discard | Auto |
| `MENU-study-create-cloze` | Commands.swift | Study > Create > Cloze. Enabled: the card's answer (back) is shown. | Creates a Cloze card from the selection | Auto |
| `MENU-study-create-basic` | Commands.swift | Study > Create > Basic. Enabled: the card's answer (back) is shown. | Creates a Basic card from the selection | Auto |
| `MENU-study-create-true-or-false` | Commands.swift | Study > Create > True or False. Enabled: the card's answer (back) is shown. | Creates a True or False card from the selection | Auto |
| `MENU-study-create-multiple-choice` | Commands.swift | Study > Create > Multiple Choice. Enabled: the card's answer (back) is shown. | Creates a Multiple Choice card from the selection | Auto |
| `MENU-study-create-enumeration` | Commands.swift | Study > Create > Enumeration. Enabled: the card's answer (back) is shown. | Creates an Enumeration card from the selection | Auto |
| `MENU-study-bookmark` | Commands.swift | Study > Bookmark Card (Ctrl+D). Enabled: a card is studied, or cards are selected in the browser. Also reads: Study > Remove Bookmark, Study > Bookmark Cards, Study > Remove Bookmarks. | Bookmarks or unbookmarks; label flips | Auto |
| `MENU-window-browser` | Commands.swift | Window > Browser. Enabled: always. | Brings the browser forward | Auto |
| `MENU-window-study` | Commands.swift | Window > Study. Enabled: only listed while a study session is open. | Brings the study window forward | Auto |
| `MENU-help-help` | Commands.swift | Help > Pilcrow Help (F1). Enabled: always. | Opens Pilcrow Help | Auto |
| `MENU-help-about` | Commands.swift | Help > About Pilcrow. Enabled: always. | Opens the About box | Auto |
| `MENU-file-open-document-items` | Commands.swift; ReviewModel.swift | File > Open Document | Items Source, Original, Current, PDF | Auto |
| `MENU-file-change-tier-items` | Commands.swift; IRDecks.swift | File > Change Tier | Items Tier 1 .. Tier 8 | Auto |
| `MENU-study-list-items` | Commands.swift; BrowserModel.swift | Study > Study List | Items All, New, Review | Auto |
| `MENU-file-add-to-dossier-items` | Commands.swift | File > Add to Dossier with a dossier present and documents selected | Submenu lists each dossier by name | Auto |
| `MENU-edit-search-shortcut` | Commands.swift | Ctrl+F (no menu item) | The browser's search field takes the keyboard | Auto |
| `MENU-state-marks` | Actions.swift; Commands.swift | Open View, Format, Study and File > Change Tier while their state is on | View shows the current view marked (radio); Source Text, Infinite Review, Format items and Cloze are checked when on; Change Tier marks the current tier | Manual |
| `MENU-shortcuts-while-editing` | Commands.swift; StudyWindow.swift | Click inside the card's editable paragraph in the study window and press Space and 1-5 | The keys type; they do not flip or answer. Ctrl+Enter still flips | Manual |
| `MENU-popup-enabled-state` | Actions.swift | Open any menu with nothing selected, then with documents selected | Items gray out and enable per the Enabled rule of each row, refreshed every time a menu opens | Manual |

## Browser header bar

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `HDR-title` | BrowserWindow.swift | Look at the window title | Browser window is titled "Browser" | Auto |
| `HDR-import-document-button` | BrowserWindow.swift | Header button Import Document… (tooltip) | Runs File > Import Document…: file chooser opens | Auto |
| `HDR-import-url-button` | BrowserWindow.swift | Header button Import from URL… | Runs File > Import from URL…: address box opens | Auto |
| `HDR-get-info-button` | BrowserWindow.swift | Header button Get Info | Runs File > Get Info | Auto |
| `HDR-more-button` | BrowserWindow.swift | Header button More | Menu of the shown document's commands, or the list's commands (see CTX rows) | Auto |
| `HDR-preview-button` | BrowserWindow.swift | Header button Show or Hide Preview | Preview column hides and shows; File menu label follows | Auto |
| `HDR-search-field` | BrowserWindow.swift | Look at the right of the header bar | A 220 px search field with placeholder "Search"; disabled on pages that cannot be searched (Tiers); shows the model's query | Auto |
| `HDR-search-ctrl-f` | BrowserWindow.swift; Commands.swift | Ctrl+F | Browser comes forward, search field has the keyboard | Auto |
| `HDR-search-results` | BrowserWindow.swift; BrowserPage.swift | Type text that matches nothing into the search field | A search page opens; "No Results Found / Try a different search." is shown | Auto |
| `HDR-search-escape` | BrowserWindow.swift | Press Esc in the search field | The field empties and the browser returns to the page it searched | Auto |
| `HDR-type-to-search` | BrowserWindow.swift | Focus the browser list and just start typing | The characters go into the search field | Manual |

## Browser sidebar

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `SIDE-rows` | BrowserWindow.swift; BrowserItems.swift | Look at the sidebar | Rows Today, Recently Studied, Bookmarks, Reminders, Collection, Tiers, each with its icon, except those hidden in Settings | Auto |
| `SIDE-select` | BrowserWindow.swift | Click a sidebar row | The row is selected (one is always selected) and the middle column shows that list with the keyboard in it | Auto |
| `SIDE-importing-row` | BrowserWindow.swift | Import a document | A "Importing…" row with a spinner shows while an import runs | Manual |
| `SIDE-favorites-section` | BrowserWindow.swift | Add a page to favorites | A Favorites section appears with its rows; hidden in Settings > Sidebar it disappears | Auto |
| `SIDE-dossiers-section` | BrowserWindow.swift | Look below the fixed rows | A Dossiers section with a row per dossier; Smart Dossiers use the saved-search icon | Auto |
| `SIDE-new-dossier-button` | BrowserWindow.swift | Click + on the Dossiers heading | A new dossier is made in the sidebar with its name editable | Auto |
| `SIDE-collapse` | BrowserWindow.swift | Click a section heading (Favorites or Dossiers) | Its rows hide or show; an arrow shows the state; kept in the collection | Auto |
| `SIDE-inline-rename` | BrowserWindow.swift; ContextMenu.swift | Rename Dossier from the sidebar | The name edits in place; Enter keeps, Esc cancels | Manual |
| `SIDE-context-row` | BrowserWindow.swift | Right-click a row | A list menu (see CTX-list) or, on a document row, the document menu | Auto |
| `SIDE-context-empty` | BrowserWindow.swift | Right-click empty sidebar space | Menu with New Dossier when the sidebar shows dossiers | Auto |
| `SIDE-hidden-items` | BrowserWindow.swift; SettingsDialog.swift | Untick a row in Settings > Sidebar | The row leaves the sidebar immediately, and returns when ticked | Auto |
| `SIDE-keep-selected` | BrowserWindow.swift | Delete the selected dossier or hide the selected row | Another row is selected; the sidebar is never without a selection | Manual |
| `SIDE-width` | BrowserWindow.swift | Drag the divider between sidebar and middle column | Sidebar resizes, not below 180 DIPs | Manual |

## Browser middle column (BrowserPage)

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `PAGE-view-documents` | Commands.swift; BrowserPage.swift | View > as Documents (Ctrl+3) | Title table with Progress, Comprehension, Health columns | Auto |
| `PAGE-view-cards` | BrowserPage.swift | View > as Cards (Ctrl+1) | Cards table: bookmark, ¶, Text, Kind, Due Date | Auto |
| `PAGE-view-paragraphs` | BrowserPage.swift | View > as Paragraphs (Ctrl+2) | Paragraph cards table: bookmark, ¶, Text (no Kind) | Auto |
| `PAGE-view-info` | BrowserPage.swift | View > as Authors, Subjects, Classifications, Websites, Types | A one-column Name table of the values of those documents | Auto |
| `PAGE-sort` | BrowserPage.swift | Click a column heading, then again | Rows sort by it; heading shows ▴ then ▾; the sort is kept per page | Auto |
| `PAGE-columns-chooser` | BrowserPage.swift; BrowserPageHTML.swift | Right-click a column heading | A checklist of optional columns; (un)ticking shows/hides them and is remembered | Auto |
| `PAGE-column-resize` | BrowserPageHTML.swift | Drag the edge of a column heading | Column width changes | Manual |
| `PAGE-header` | BrowserPage.swift | Open a list or a document's page | Header shows the title and subtitle (unit or subject · classification) | Auto |
| `PAGE-header-leech` | BrowserPage.swift; BrowserPageHTML.swift | Open the page of a document with leech cards | A warning mark before the title, with "N leeches" as its tooltip | Manual |
| `PAGE-study-button` | BrowserPage.swift; BrowserPageHTML.swift | Click the Study button and its drop-down arrow in the header | Button studies the current choice; the arrow lists All, New, Review with unavailable ones disabled | Auto |
| `PAGE-open-document` | BrowserPage.swift | Double-click (or Return on) a document row | The document's page opens in the middle column; a Back button appears | Auto |
| `PAGE-back` | BrowserPage.swift | Click the Back button in the header (or Go > Back) | Returns to the previous page; clicking the title clears the card selection | Auto |
| `PAGE-open-info` | BrowserPage.swift | Double-click an author, subject, etc. | The list of that author's documents opens | Auto |
| `PAGE-study-card` | BrowserPage.swift | Double-click a card or paragraph card row | Studies that card in the study window | Manual |
| `PAGE-multi-select` | BrowserPage.swift | Shift/Ctrl-click rows | Several rows select; the preview says how many | Auto |
| `PAGE-tiers` | BrowserPage.swift | Open Tiers | Sections Tier 1..8 with "N new cards a day", columns Title, New Cards, Starts, Finishes; a 91-day chart with hover line | Auto |
| `PAGE-loading-error` | BrowserPage.swift | Open a list while it loads / when reading fails | A spinner while loading; "Couldn’t Read the Documents" with the reason on failure | Manual |
| `PAGE-leeches-dim` | BrowserPage.swift; BrowserPageHTML.swift | Look at rows of leech and buried cards | Leech cards show ⚠; buried rows are dimmed | Manual |
| `PAGE-bookmark-marks` | BrowserPage.swift; BrowserPageHTML.swift | Bookmark a card, look at the ¶ table | A bookmark icon on the card, a half one on its document | Manual |
| `PAGE-menu-keyboard` | BrowserPage.swift | Press Shift+F10 or the Menu key on a selected row | Context menu opens at the row | Manual |

## Preview pane

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `PRV-document-book` | PreviewPane.swift | Open a document's page | Right pane shows the document as a book at the chosen paragraph | Auto |
| `PRV-several-documents` | PreviewPane.swift | Select two documents | Right pane says "2 Documents Selected" | Auto |
| `PRV-several-cards` | PreviewPane.swift | Select two cards (or paragraph cards) | Right pane says "2 Cards Selected" ("2 Paragraph Cards Selected") | Auto |
| `PRV-card` | PreviewPane.swift | As Cards, select one card | Right pane shows the card front with a Flip button | Auto |
| `PRV-flip` | PreviewPane.swift | Click Flip | The card shows its back; each newly selected card shows its front | Manual |
| `PRV-pager` | PreviewPane.swift; Pager.swift | Open a list of documents with none selected | The documents appear side by side as pages; scrolling to one selects it | Manual |
| `PRV-no-documents` | PreviewPane.swift | Open an empty list | Right pane says "No Documents" | Manual |
| `PRV-toggle` | BrowserWindow.swift; Commands.swift | View > Hide Preview (Ctrl+Shift+P) | Preview column hides and the label becomes Show Preview | Auto |
| `PRV-go-back-forward` | PreviewPane.swift; Commands.swift | Follow a link inside a document in the preview, then Go > Back / Alt+Left | The preview history moves; Back/Forward are enabled only within the document | Manual |
| `PRV-width` | PreviewPane.swift; BrowserWindow.swift | Drag the divider left of the preview | Preview resizes, not below 280 DIPs | Manual |

## Study window

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `STU-open` | Commands.swift; StudyWindow.swift | Study > Study List > All (or the Study button) | Window "Study" opens with the card; Study > Study (Window menu) appears | Auto |
| `STU-title-size` | StudyWindow.swift | Open the study window | Title "Study", about 1000x700; closing it hides rather than destroys it | Manual |
| `STU-flip-button` | StudyWindow.swift | Bottom bar button Flip (tooltip Space) | Shows the answer | Auto |
| `STU-answer-buttons` | StudyWindow.swift | After Flip, look at the bottom bar | Five equal buttons Not Yet, Hard, Good, Easy, Discard, tooltips Key 1-5 | Auto |
| `STU-space-key` | StudyWindow.swift | Press Space on the question | The answer shows (not while editing or in a dialog) | Auto |
| `STU-number-keys` | StudyWindow.swift | Press 1-5 on the answer | Card answered; next card's question shows | Auto |
| `STU-infinite-toggle` | StudyWindow.swift | Bottom bar toggle ∞ (Infinite Review) | Toggles Infinite Review, in step with Study > Infinite Review | Auto |
| `STU-timer` | StudyWindow.swift | Study with an answer timer | Elapsed time label shows at the right of the bottom bar, updating twice a second | Manual |
| `STU-source-text-button` | StudyWindow.swift | Header button Source Text | Toggles source text, as View > Source Text | Auto |
| `STU-paragraph-buttons` | StudyWindow.swift | Header buttons Merge Previous, Merge Next, Extract | Same as Edit > the same names | Auto |
| `STU-format-buttons` | StudyWindow.swift | Header centre buttons Bold, Italic, Underline, Highlight, x², x₂ | Same as Format menu items | Auto |
| `STU-create-menu` | StudyWindow.swift | Header Create menu button | Menu Cloze, Basic, True or False, Multiple Choice, Enumeration | Auto |
| `STU-bookmark-button` | StudyWindow.swift | Header Bookmark button | Bookmarks the card; tooltip becomes Remove Bookmark and the icon takes the accent | Auto |
| `STU-states` | StudyWindow.swift | Study a document until no card is left | "All Done" with "You’ve gone through <title>." (or "All Done for Today") | Auto |
| `STU-error-states` | StudyWindow.swift | Open a study session while it loads / break the card page / break the collection | Spinner while loading; "Couldn’t Show Card"; "Couldn’t Open the Collection" with the error | Manual |
| `STU-bottom-bar-hidden` | StudyWindow.swift | Look at the study window while loading or finished | The bottom bar is hidden | Manual |
| `STU-close` | StudyWindow.swift | Close the Study window (Ctrl+W) | The session finishes; Window > Study disappears | Auto |
| `STU-info-dialog` | StudyWindow.swift | File > Get Info while studying | The Get Info form opens over the study window | Manual |
| `STU-alerts` | StudyWindow.swift | An error happens while studying | An alert shows over the study window | Manual |
| `STU-edit-card` | StudyWindow.swift | Click into the paragraph and edit it | Text edits in place and is saved on flip/answer | Manual |

## Context menus (ContextMenu.swift)

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `CTX-documents` | ContextMenu.swift | Right-click a document row | Add to Dossier (New Dossier + dossiers), Add to Favorites, Open Document, Show Statistics, Get Info, Change Tier, Study Next etc, Remove from Dossier, Delete from Collection (only those that apply) | Auto |
| `CTX-cards` | ContextMenu.swift | As Cards or Paragraphs, right-click a card row | Study (one studiable card), Bookmark Card, then the document menu | Auto |
| `CTX-list` | ContextMenu.swift | Right-click Collection in the sidebar | Import Document…, Import from URL…, Show List Statistics, Add to Favorites | Auto |
| `CTX-list-dossier` | ContextMenu.swift | Right-click a dossier in the sidebar | Rename Dossier (not for Smart Dossiers), Delete Dossier | Auto |
| `CTX-info` | ContextMenu.swift | As Authors, right-click an author | Add to Favorites (Remove from Favorites if already) | Auto |
| `CTX-more` | BrowserWindow.swift | Click More | For a document page its document menu, else the list menu | Auto |
| `CTX-action-add-to-dossier` | ContextMenu.swift | Document menu > Add to Dossier > New Dossier / a dossier | Documents join a new or existing dossier | Manual |
| `CTX-action-favorites` | ContextMenu.swift | Add to Favorites / Remove from Favorites | Favorites section gains or loses the page | Auto |
| `CTX-action-open-document` | ContextMenu.swift | Open Document > Original, Current, PDF, Source | Opens a document window / web page | Manual |
| `CTX-action-statistics` | ContextMenu.swift | Show Statistics / Show List Statistics | A statistics window opens | Auto |
| `CTX-action-get-info` | ContextMenu.swift | Get Info | Get Info form (one) or confirmation (several) | Auto |
| `CTX-action-tier` | ContextMenu.swift | Change Tier > Tier n | Documents move; the current tier is marked | Manual |
| `CTX-action-schedule` | ContextMenu.swift | Study Next, Set Reminder…, Postpone, Unbury Cards, Mark as Read | Same as the File menu items for the selected documents | Manual |
| `CTX-action-remove-delete` | ContextMenu.swift | Remove from Dossier, Delete from Collection | Same as File menu | Manual |
| `CTX-action-study-card` | ContextMenu.swift | Cards: Study | Studies that card | Manual |
| `CTX-action-bookmark-cards` | ContextMenu.swift | Cards: Bookmark Card(s) | Cards bookmarked/unbookmarked; label Remove Bookmark(s) when all are | Manual |
| `CTX-action-dossier-rename-delete` | ContextMenu.swift | Dossier row: Rename Dossier / Delete Dossier | Name editable / delete confirmation | Auto |
| `CTX-action-new-dossier-sidebar` | ContextMenu.swift; BrowserWindow.swift | Empty sidebar: New Dossier | A dossier is made in the sidebar with its name editable | Manual |

## Document, Statistics and Help windows

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `DOC-original` | DocumentWindow.swift | File > Open Document > Original | Window "<title> – Original" shows the original file as a book | Auto |
| `DOC-current` | DocumentWindow.swift | File > Open Document > Current | Window "<title> – Current" shows the current copy | Auto |
| `DOC-reuse` | DocumentWindow.swift | Choose the same Open Document item again | The existing window comes forward; no second window | Auto |
| `DOC-headings` | DocumentWindow.swift | Open a document with headings | A sidebar (160+ DIPs) lists headings, nested ones indented; choosing one scrolls there | Manual |
| `DOC-pdf` | DocumentWindow.swift | Get Info > Add PDF…, then File > Open Document > PDF | Window "<title> – PDF" shows the PDF; it reloads when the file changes | Manual |
| `DOC-missing` | DocumentWindow.swift | Open a copy whose file was removed, then bring the window forward | "No Document" / "No PDF" with "“title” no longer has this file." | Manual |
| `DOC-menubar-size` | DocumentWindow.swift | Open any document window | Same menu bar; about 900x760; header shows title with the copy as subtitle | Manual |
| `DOC-links` | DocumentBook.swift | Click links in the document | Same-document links are followed; web addresses open in the default browser | Manual |
| `STAT-collection` | StatisticsWindow.swift | Sidebar Collection selected, File > Show List Statistics | Window "Collection Statistics" opens with the charts | Auto |
| `STAT-document` | StatisticsWindow.swift; Commands.swift | Open a document's page, File > Show Statistics | Window "<title> Statistics" opens | Auto |
| `STAT-reuse` | StatisticsWindow.swift | Choose the command again for the same subject | The existing window comes forward and re-reads; no second window | Auto |
| `STAT-size-refresh` | StatisticsWindow.swift | Reactivate the window or wait for midnight | About 640x780; statistics re-read on activation and at each new day | Manual |
| `HELP-window` | HelpWindow.swift; Commands.swift | Help > Pilcrow Help (F1) | Window "Pilcrow Help" opens (about 760x820) with the help book from Help\Pilcrow.help beside the exe | Auto |
| `HELP-buttons` | HelpWindow.swift | Header: Back, Forward, Pilcrow Help (home) | Back/Forward enabled only when history allows; home shows the title page | Auto |
| `HELP-note` | HelpWindow.swift | Read the top of a help page | A note says ⌘ is Ctrl and ⌥ is Alt, Settings (Ctrl+,) and Quit are in the File menu, About is in the Help menu | Manual |
| `HELP-navigation` | HelpWindow.swift | Click a help link / a web link | Help links navigate in the window; http, https and mailto links open the default app and do not navigate | Manual |
| `HELP-missing` | HelpWindow.swift | Run without the Help folder | Page "Pilcrow Help isn’t installed — Its pages go in the Help folder beside the app." | Manual |
| `WIN-menu` | Commands.swift | Open the Window menu | Browser always; Study only while a study session is open; choosing brings that window forward | Auto |

## Settings

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `SET-window` | SettingsDialog.swift; Commands.swift | File > Settings (Ctrl+,) | Settings opens over the active window with three tabs General, Sidebar, Citations; reopening shows the same one | Auto |
| `SET-general-multiplier` | SettingsDialog.swift | Settings > General | Group "Study limit multiplier": Base multiplier (α) 0-100 step 0.05, Health exponent (β) 0-99, Today’s multiplier shows "α × H^β = …" live | Auto |
| `SET-general-today` | SettingsDialog.swift | Settings > General | Group "Cards to study today" ("New and review cards left today, in each Tier."): All Tiers and Tier 1..8 with "N new" and "N review" counts and "Up to X cards, up to Y new" | Auto |
| `SET-general-postpone` | SettingsDialog.swift | Settings > General | Group "Postpone documents": "With Health below" 1-100 %, "With at least" 1-999 leeches, each with a checkbox that enables its number | Auto |
| `SET-general-live` | SettingsDialog.swift | Change Base multiplier or Health exponent | Today’s multiplier and the limits update at once and are saved | Manual |
| `SET-sidebar` | SettingsDialog.swift | Settings > Sidebar | Groups "Show these items in the sidebar" (Today..Tiers) and "Show these sections" (Favorites, Dossiers) with checkboxes | Auto |
| `SET-sidebar-live` | SettingsDialog.swift | Untick/tick Recently Studied | The browser's sidebar row hides/shows at once | Auto |
| `SET-citations` | SettingsDialog.swift | Settings > Citations | Group "Type names" with explanation, one text row per BibTeX entry type, and Restore Defaults | Auto |
| `SET-citations-live` | SettingsDialog.swift | Edit a type name; click Restore Defaults | Saved on every change; Restore Defaults refills every row | Manual |

## About

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `ABOUT-box` | App.swift | Help > About Pilcrow | Box "Pilcrow", version 0.6, "A document manager with SRS, on Anki’s core. Windows port.", link https://github.com/NihongoTopics/Pilcrow, AGPL-3.0 | Auto |

## Dialogs (Dialogs.swift)

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `DLG-file-import` | Dialogs.swift | File > Import Document… | Open dialog "Choose articles to read: HTML, plain text or Markdown", button Import, multiple selection, filter by DocumentImport.fileTypes; chosen files are imported | Auto |
| `DLG-file-save` | Dialogs.swift | File > Export Citations… | Save dialog "Export Citations" suggesting Citations.bib; writes the text, failure shows "Couldn’t export the citations" | Manual |
| `DLG-import-url` | Dialogs.swift | File > Import from URL… | Box "Import from URL": "Enter the address of a web page, or of a text or Markdown file.", entry placeholder https://, Cancel and default Import | Auto |
| `DLG-import-url-invalid` | Dialogs.swift | Enter "foo" and press Import | Alert "Couldn’t import “foo”": "A web address starts with http:// or https://." | Auto |
| `DLG-alerts` | Dialogs.swift; SharedDialogs.swift | Any model alert | Shown one at a time over the browser, OK dismisses and shows the next | Auto |
| `DLG-copy-confirm` | Dialogs.swift | File > Copy PBIR Decks from Anki… | "Copy the PBIR decks from Anki to Pilcrow?" with the replace/backup/quit-Anki explanation; Cancel and Copy | Auto |
| `DLG-copy-profile` | Dialogs.swift | With two or more Anki profiles | An "Anki profile:" drop-down above the buttons; the choice is remembered | Manual |
| `DLG-copy-result` | Dialogs.swift | Confirm Copy | Alert "Copied the PBIR decks from X to Y" with counts and backup folder, or "Couldn’t copy…" with the error | Manual |
| `DLG-delete-documents` | Dialogs.swift | File > Delete from Collection | "Are you sure you want to delete “title” from your collection?" (or "these N documents") with its explanation; Cancel and a destructive Delete Document(s) | Auto |
| `DLG-postpone` | Dialogs.swift | File > Postpone Document | "Are you sure you want to postpone “title”?" with explanation; Cancel and destructive Postpone Document(s) | Auto |
| `DLG-delete-dossier` | Dialogs.swift | File > Delete Dossier | "Are you sure you want to delete the dossier “name”?" (Smart Dossier for searches) "Its documents stay in your collection."; Cancel and Delete | Auto |
| `DLG-rename-dossier` | Dialogs.swift | Rename Dossier / New Dossier when not named in the sidebar | Box "Rename Dossier" with the name selected; Cancel and Rename | Auto |
| `DLG-several-confirm` | Dialogs.swift | Get Info with several documents selected | "Are you sure you want to edit information for multiple documents?" Cancel and Edit Documents | Auto |
| `DLG-info-fields` | Dialogs.swift | File > Get Info on one document | Form "Get Info" (Cancel, Save): Title, Authors, Date Published (YYYY-MM-DD or YYYY), Subject, Classification, Source, Type and a Comments box | Auto |
| `DLG-info-date` | Dialogs.swift | Type "bad" into the date | The field is marked as an error and Save is disabled until valid | Auto |
| `DLG-info-save` | Dialogs.swift; Commands.swift | Change Authors and Subject and Save | The document keeps them (Get Info shows them again; Authors and Subjects views list them) | Auto |
| `DLG-info-pdf-chooser` | Dialogs.swift | Get Info > Attachments > Add PDF… | Open dialog "Choose a PDF for the document", button Add, filter PDF; then Open and Remove buttons for the PDF | Auto |
| `DLG-info-citation-chooser` | Dialogs.swift | Get Info > Attachments > Add Citation File… | Open dialog "Choose a BibTeX file with the document’s reference", button Add, filter BibTeX (bib, bibtex, txt) | Auto |
| `DLG-info-citation-flow` | Dialogs.swift | Add a citation file; Remove; a bad file | Fields fill in (Type via the saved type names), a "Filled in from the citation" group of switches (Title, Authors, Date Published, Type) puts old values back; Remove undoes; bad file alerts "Pilcrow can’t add “file”" with the reason | Manual |
| `DLG-info-pdf-flow` | Dialogs.swift | Add PDF…, Open, Remove | PDF is attached (name as subtitle), Open shows a PDF document window, Remove detaches it | Manual |
| `DLG-info-several` | Dialogs.swift | Confirm Edit Documents | Form "Get Info" with group "N Documents": Authors, Date Published, Subject, Classification, Type, with "(Mixed)" in the title when they differ; Save writes to all | Auto |
| `DLG-reminder` | Dialogs.swift | File > Set Reminder… | Form "Set Reminder" ("Set a reminder for “title”"): From and To date rows, "About N cards a day, over D days.", explanation of the unstudied cards; Cancel and Set Reminder | Auto |
| `DLG-reminder-dates` | Dialogs.swift | Pick dates in From and To | Dates cannot be before today (From) or before From (To); To follows From; per-day summary updates | Manual |
| `DLG-search-info` | Dialogs.swift | Search for text, then File > Get Info | Box "Get Info" with the search's name and a Query row with Copy button (or "Anki can’t search for what this page shows, so the search has no query."); only a close button | Auto |

## Keyboard shortcuts

| ID | Linux source | How a person reaches it | Observable result | Check |
|---|---|---|---|---|
| `SC-settings` | Commands.swift | Ctrl+, | Settings opens | Auto |
| `SC-help` | Commands.swift | F1 | Pilcrow Help opens | Auto |
| `SC-view-cards` | Commands.swift | Ctrl+1 .. Ctrl+8 | Switches to that view (Ctrl+1 Cards) | Auto |
| `SC-toggle-preview` | Commands.swift | Ctrl+Shift+P | Toggles the preview | Auto |
| `SC-close-window` | Commands.swift | Ctrl+W | Closes the active window | Auto |
| `SC-flip` | Commands.swift | Ctrl+Enter in the study window | Shows the answer | Auto |
| `SC-bookmark` | Commands.swift | Ctrl+D in the study window | Bookmarks the card | Auto |
| `SC-new-dossier` | Commands.swift | Ctrl+N in the browser | A dossier is made | Auto |
| `SC-back-forward` | Commands.swift | Alt+Left and Alt+Right, Ctrl+[ and Ctrl+] | Go > Back / Forward | Manual |
| `SC-format` | Commands.swift | Ctrl+B, Ctrl+I, Ctrl+U while editing a card | Bold, italic, underline | Manual |
| `SC-deselect-all` | Commands.swift | Ctrl+Shift+A in the browser | Selection clears | Manual |
| `SC-quit` | Commands.swift | Ctrl+Q | Quits | Manual |
