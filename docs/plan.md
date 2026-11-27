# Carrel: macOS build plan

nov 27, 2026 · saad

## Summary

Build Carrel as a native Swift/SwiftUI app for macOS, reimplementing EleViewer's ideas rather than translating its code. Carrel is a free, offline-first study workspace: PDFs, Word, PowerPoint, Excel, CSV, Markdown and HTML in one window, notes beside them, a web view in a split pane, and read-aloud.

The reason to go native is that macOS already ships the parts that make up EleViewer's largest and most fragile modules: PDFKit (search, outline, highlights, notes), WebKit (the web panel and reading views) and AVSpeechSynthesizer (speech). In the original, web, PDF, PowerPoint, Word, Excel and speech code come to about 4,500 of roughly 18,400 lines of Python in the repo root (tests included). Office files are the exception: Quick Look mangles DOCX and PPTX, so Carrel parses and renders them itself, which makes them the largest piece of work.

Three decisions to lock in now:

1. **Native Swift, Mac-only for v1.** A website or other platforms come later and will be a separate codebase (see Later).
2. **Offline by default, including read-aloud.** The original's default voice sends the text it reads to Microsoft's online speech service, which contradicts its own privacy claim. Carrel does not.
3. **GPL-3.0, distributed outside the Mac App Store,** with a credit link to EleViewer in the README.

**Development setup (decided):** a MacBook Air M2 with 8 GB, Xcode, macOS 27.2.1, used for both building and testing. 8 GB is workable, but it sets a memory budget that shapes several design choices (see Architecture). Carrel targets macOS 27 first and keeps a floor of macOS 14 for older systems (see macOS versions).

## What EleViewer actually is

EleViewer 1.3.8 (released 2026-11-18) is a Windows-only study workspace under GPL-3.0, written in Python with PySide6 (Qt). It has 20 test files and one very large window class: `ui.py` is 3,080 lines and owns tabs, toolbars, split view, hotkeys, tray icon, printing and updates. I read the repo's source, docs, changelog, security notes and friction log, and the landing page. The table maps each feature to how the original does it and what Carrel should do instead.

| Feature | How EleViewer does it | Carrel approach |
| --- | --- | --- |
| PDF reading | Qt `QPdfView`, cached documents, in-document search, contents sidebar, fit modes | PDFKit `PDFView` with native Mac behaviour (trackpad zoom, Look Up, Dark Mode); outline for contents; `findString` for search |
| PDF annotations | Custom overlay (highlight, sticky note, pen); saved to a sidecar `<file>.eleviewer_annotations.json`; eraser clears everything | PDFKit annotations (highlight, underline, strikethrough, note, ink), removable one by one, written into the PDF on Save, with a hidden backup of the original |
| DOCX, PPTX, XLSX | mammoth, python-docx, python-pptx, openpyxl convert to HTML or tables; read-only; async load with cache | Own parsers and renderers, because Quick Look mangles Office files: DOCX to a reading view in WebKit, XLSX to a lazily drawn grid, PPTX to a slide canvas (see Office file engines) |
| CSV and TSV | Table widget with cell edits, row and column insert, delimiter handling | Same grid as XLSX, read-only in v1; editing later |
| Markdown and text notes | Editor with toolbar, line numbers, find and replace, sanitized preview, clipboard-aware paste, autosave every 5 s, draft snapshots every 60 s | `NSTextView` editor; reading view through the same pipeline as Word (swift-markdown to HTML in a script-free `WKWebView`); same paste behaviour, autosave and drafts |
| HTML and images | HTML viewer; image viewer with zoom and pan | Script-free `WKWebView` for local HTML; custom image view (pinch zoom, fit and actual size, ImageIO downsampling) |
| Vault | Linked folders in a sidebar; hidden files skipped; SQLite filename index refreshed incrementally; search dialog | Same model, plus content search later (SQLite FTS5) |
| Quick switcher | Fuzzy match over recent, pinned and open files (`Ctrl+Q`); omnibar on the welcome screen | Command-palette style switcher on `⌘K`; recents from the system, pins from Carrel |
| Web panel | QtWebEngine, persistent profile, ad blocker, cookie import and export, download bar, bookmarks bar, link interception from documents | `WKWebView` tabs, content rule list for blocking, `WKDownload`, unified bookmarks |
| Split views | Two tab panes for document pairs, plus a separate web dock | A layout tree of splits with 1 to 4 panes, draggable dividers, presets, drag a tab to a pane edge to split; any pane holds any tab type, document or web |
| Read aloud | edge-tts online voices by default; pyttsx3 offline; PowerShell speech as last resort; text cleaning; page and selection modes | `AVSpeechSynthesizer`, offline; rewrite the cleaning rules from their behaviour; highlight the spoken word |
| Quick Note | `Alt+E` system-wide hotkey, single-instance socket, tray icon | Global shortcut through the Carbon hotkey API (no Accessibility prompt); `⌥Space` by default, configurable; optional menu bar item |
| Session restore | JSON of open tabs with scroll, zoom, PDF page; atomic writes | Codable JSON, atomic writes, plus the layout tree and per-pane tabs |
| Bookmarks | Web pages and local files in one panel; import and export | One store; PDF bookmarks keep the page |
| Onboarding | Interactive `Playground.md` with a toast on first use of each feature | Same idea, own wording |
| Settings | Six-tab dialog, about 50 keys | One standard Settings window, about a dozen options |
| Updates and feedback | GitHub release poll with SHA-256 check and skip-version; opt-in crash reports posted to the author's server | Sparkle 2, opt-in; "Report a problem" opens a GitHub issue; no server |
| Packaging | Nuitka, Inno Setup, winget | Xcode archive, notarized `.dmg`, Homebrew cask |

The landing page adds one framing worth keeping: the product is the connected workspace, not any single viewer. Reading, research and note-taking sit in one window, with session restore so a study session survives a crash or a closed laptop.

## What not to copy

The original has real design problems, most of them documented in its own `docs/` folder. Carrel should avoid them from the start.

- **Size.** Its own stack brief puts the full portable build at about 503 MB expanded, 196 MB zipped, 126 MB as an installer, mostly bundled Chromium from Qt WebEngine. WebKit ships with macOS, so Carrel carries no browser.
- **Privacy mismatch.** The README says local documents are not uploaded in ordinary use, but the default setting is `tts_engine: neural`, which uses edge-tts. That library sends the text it is reading to Microsoft's online speech service. Carrel defaults to on-device voices; any online voice is a separate, clearly labelled opt-in.
- **One giant window class.** `ui.py` mixes UI, hotkeys, tray, printing, updates and tab logic. Carrel should split these into small, testable pieces (see Architecture).
- **Annotations in sidecar files.** Highlights live in `<name>.pdf.eleviewer_annotations.json`: invisible to every other reader, clutter in the user's folders, and the eraser can only clear everything (friction log item 2). Carrel uses real PDF annotations.
- **Absolute image paths in notes.** Pasted images are saved outside the vault and linked by absolute path, so notes break when a folder moves (friction log item 5). Carrel saves images into the vault and links them relatively.
- **Split view that moves one tab** (friction log item 3), plus a separate web dock. Carrel treats a web page as just another tab type, so one split mechanism covers both.
- **Windows coupling.** Theme detection reads the registry; the global hotkey uses `RegisterHotKey` and `WM_HOTKEY`; audio plays through `winmm`; the last-resort voice shells out to PowerShell; data goes to `%APPDATA%`; fonts are hard-coded to Segoe UI and Consolas. None of this carries over, and none of it should be translated.
- **Setting sprawl.** About 50 keys, including toggles for WebGL, extensions and passwords. A study app needs about a dozen.

**Worth keeping, as ideas:**

- No account, no telemetry, offline-first.
- Session restore with scroll, zoom and PDF page.
- Atomic saves (write to a temp file, flush, replace) so a crash never leaves a zero-byte file.
- A 25 MB cap on text files so the UI never freezes on a huge file.
- Sanitize rendered Markdown and fail closed if sanitizing is unavailable; accept update metadata only over HTTPS from trusted hosts with a SHA-256 check; pass paths as argument arrays, never shell strings. These come from the original's own security audit.
- The interactive Playground onboarding, which teaches by doing instead of showing slides.
- Plain, direct copy aimed at a middle-school reading level.

## Stack decision

Use native Swift with SwiftUI, dropping to AppKit where SwiftUI falls short (text editor, spreadsheet grid, split layout). This is the one choice that is expensive to reverse, so the comparison is below.

| Option | Strengths | Costs |
| --- | --- | --- |
| Native Swift, SwiftUI and AppKit | PDF, web, speech and file handling come from the OS; small app; real Mac behaviour (menus, shortcuts, Services, system voices); no bundled runtime | Mac-only; needs a Mac and Xcode; a website later means a second codebase |
| Tauri 2 (Rust core, web UI) | One UI codebase could later feed a website and Windows or Linux; develop on any machine | PDF annotation and speech become JavaScript-library work (pdf.js, Web Speech), which macOS gives for free; Office rendering is custom work in both stacks, but JavaScript has ready libraries (mammoth, SheetJS) that Swift lacks; uses the system web view, so Mac feel takes effort |
| Python and PySide6 (the original's stack) | Closest to the original; fastest first prototype | Same size problem (bundled Chromium); packaging for macOS is a recurring chore; feels non-native; startup and memory are unmeasured but a bundled Python and Chromium runtime is the heaviest of the three |

**Decided: native Swift, SwiftUI and AppKit,** with the M2 Air as development and test machine. The case: the feature list is dominated by things PDFKit, WebKit and AVFoundation do better than any cross-platform substitute, and you already know SwiftUI. One decision changed the cost: Quick Look mangles DOCX and PPTX, so Office files are custom work. That narrows native Swift's advantage on those formats, because a JavaScript stack could lean on mammoth and SheetJS. Native still wins on PDF behaviour, speech, memory use and Mac feel, which are your priorities.

**When to choose Tauri instead:** if the main development machine is not a Mac, or if a website and Windows or Linux builds matter as much as the Mac app. Then the shared web UI pays for itself, at the cost of rebuilding the PDF and Office pieces in JavaScript.

**Rule of thumb:** if you have a Mac you can develop on daily, go native. If your Mac is only a test device, go Tauri.

In either case, keep the data formats portable (see Later) so the choice is not a one-way door for users' notes and bookmarks.

## Architecture

The core idea: a **workspace** holds a **layout tree** of splits; each leaf is a **pane**; each pane holds **tabs**; a tab is a document, a note or a web page. Because a web page is just a tab type, "read on the left, research on the right" and "compare four documents" are the same feature. Below the viewers sit file **engines** that parse Office files and Markdown into plain models; Carrel renders those itself instead of using Quick Look.

*(diagram: four layers on macOS frameworks. see the module table above.)*

Arrows read as "builds on". The services layer holds no UI code, so it can be tested alone and reused if Carrel ever moves to another platform.

| Module | Responsibility |
| --- | --- |
| App shell | Windows, menus, Settings, file-open from Finder and drag-drop; macOS handles single-instance behaviour, so the original's socket lock is not needed |
| Layout engine | The split tree, panes, tab drag and drop, presets; built on nested `NSSplitView` |
| Workspace | Tabs, per-tab state (path, page, scroll, zoom, cursor), session save and restore including the layout |
| Viewers | One view per type behind a shared interface: open, current selection text, find, save state. Types: PDF (`PDFView`), Word and Markdown (shared reading view), Sheet (CSV, XLSX), Slides (PPTX), image, web |
| Engines | OOXML package reader (ZIP and XML), DOCX, XLSX and PPTX parsers, Markdown parsing. They turn files into plain models and import no UI frameworks |
| Vault | Linked folders kept with security-scoped bookmarks, folder scanner, SQLite index, search |
| Speech | Text cleaner (pure logic) and a speech controller with play, pause, stop, speed, word highlight |
| Quick Note | Global shortcut and a small floating note window that saves into the vault |
| Store | Bookmarks, pins, settings, drafts; Codable JSON written atomically |
| Updates | Sparkle 2, opt-in |

**Where data lives.**

- User content stays where the user put it: notes are plain `.md` files inside the vault, pasted images go to an `assets` folder in the vault and are linked by relative path.
- App data goes to `~/Library/Application Support/Carrel/`: `session.json`, `bookmarks.json`, `pins.json`, `drafts/`, and `vault-index.sqlite3` (rebuildable, so safe to delete).
- Settings use `UserDefaults`.

**Rules that keep it small:**

- Each viewer is a separate file under a few hundred lines; nothing like a 3,000-line window class.
- Engines, speech cleaning, fuzzy matching and the vault index have no UI imports, so they can be unit tested and ported later. Keep them as separate Swift packages so incremental builds stay fast on the Air.
- **Memory budget for 8 GB.** Only the visible tab in each pane is live; background tabs are suspended and restored from saved state. Images are decoded at display size, not full size. Spreadsheets are stream-parsed and drawn lazily. Very large files show a notice instead of loading everything. Check with Activity Monitor and Instruments, not by feel.
- Heavy loads (Office parsing, indexing) run off the main thread and can be cancelled.
- Files over 25 MB are refused as text, as in the original.

## Layout engine

Any grid you describe is a tree of splits, so dragging a divider only changes a ratio. That one model covers every layout you listed.

- **Model.** A node is either a pane (a tab group) or a split (an axis, ordered children, a ratio per child). Three columns is one horizontal split with three children. Two by two is a vertical split of two horizontal splits. Big left with two stacked on the right is a horizontal split whose second child is a vertical split.
- **Presets** in a Layout menu: one pane, two columns, two rows, three columns, three rows, two by two, one plus two, two plus one. Switching preset keeps every open tab; tabs from removed panes merge into the first pane.
- **Interactions.** Drag a divider to resize (each pane has a minimum size). Double-click a divider to even out its split. Drag a tab onto the edge of a pane to split there, or onto its centre to move it. Closing the last tab in a pane removes the pane and collapses its parent split.
- **Limit.** Four panes in v1, as you asked. It is a setting, so it can rise once memory is measured on the Air.
- **Implementation.** Nested AppKit `NSSplitView`, one per split node, with each pane hosting its SwiftUI tab group in an `NSHostingView`. As far as I know SwiftUI's own `HSplitView` and `VSplitView` give no reliable control over divider positions, which presets and session restore both need.
- **Persistence.** The layout tree with ratios, each pane's tabs and its active tab, stored in `session.json`.
- **Web pages are tabs,** so a web view can sit in any pane next to any document.

## PDF annotations and saving

Decision: keep one visible PDF and a hidden backup of the original. This gives the safety of two copies without the clutter.

| Option | Strengths | Costs |
| --- | --- | --- |
| One file, edited in place (Preview's model) | No clutter; annotations show in every reader | The original is overwritten; no way back after a save |
| Two visible copies (original and annotated) | Original stays untouched | Two files per PDF in the folder; vault search lists both; unclear which to open; the annotated copy drifts if the original is replaced, for example when a lecturer posts a corrected PDF; twice the storage |
| Hybrid: one visible file plus a hidden original (recommended) | One file to open and share; original recoverable; annotations visible everywhere | A hidden backup per annotated PDF, so the UI must say so and offer to reveal or clear it |

How it works:

1. **First save.** Carrel copies the untouched PDF to `~/Library/Application Support/Carrel/originals/`, keyed by a content hash, then writes annotations into the file.
2. **Every save** writes the PDF to a temporary file and atomically replaces the original, so a crash never leaves a half-written PDF. The live file is never rewritten in place.
3. **Between saves,** annotation drafts are autosaved to Carrel's own folder, so a crash or a forced quit loses no strokes. On close, Carrel asks about unsaved changes.
4. **File menu:** Revert to Original (restores the backup) and Save a Copy.
5. **Annotation types in v1:** highlight, underline, strikethrough, sticky note, ink. Each can be deleted individually, and undo and redo work. The original could only clear everything.

Caveats to handle:

- Any edit invalidates a digital signature, so for signed PDFs Carrel warns and defaults to Save a Copy. The same applies to files in read-only locations.
- Rewriting a PDF can change its internal structure. Test with scanned PDFs, large textbooks and forms before trusting it, and keep the backup rule non-optional until you have.
- Safe-save inside the sandbox needs checking with loose files opened outside a vault folder. Verify it in phase 2.

## Office file engines

Quick Look is out because it mangles DOCX and PPTX, so Carrel reads Office files itself. This is the largest build item. Scope it as a reading view that shows the content faithfully, not a clone of Word's page layout.

**Shared design**

- DOCX, PPTX and XLSX are ZIP archives of XML. One small package reader opens the ZIP (ZIPFoundation, MIT, or a minimal reader of your own) and streams entries in memory, and Foundation's `XMLParser` reads the XML with external entities disabled.
- Hostile files are a real risk: cap entry size, total uncompressed size and entry count, reject paths containing `..`, and never extract to disk. The original used `defusedxml` for the same reason.
- Each format has a parser that produces a plain value-type model, then a renderer. The model also feeds search and read-aloud, so text extraction is not a separate code path.
- Anything unsupported appears as a labelled placeholder ("Chart not shown"), with a count in a banner and an Open in Default App button. Password-protected files and the old binary formats (`.doc`, `.ppt`, `.xls`) are not supported.
- Keep JavaScript off inside the reading web view. Native-to-web calls such as `evaluateJavaScript` should still work for scrolling and word highlight; confirm that in the first spike.

| Format | Renderer | v1 supports | Not in v1 |
| --- | --- | --- | --- |
| DOCX | HTML and CSS in a script-free `WKWebView`, shared with Markdown: continuous selection, find, real tables, Dark Mode | Title and Heading 1 to 9 styles; bold, italic, underline, strikethrough, sub and superscript; colour and highlight; nested bullet and numbered lists; tables with merged cells; inline PNG, JPEG and GIF; hyperlinks; footnotes | Headers and footers, page layout, text boxes, charts, SmartArt, equations, EMF and WMF images; tracked changes show the final text |
| XLSX and CSV | Custom AppKit grid view that draws only the visible cells inside an `NSScrollView` | Sheet tabs, cached formula results, number and date formats (1900 and 1904 date systems), bold, fills, alignment, merged cells, column widths, frozen rows and columns, selection, copy, find | Formula calculation, charts, conditional formatting, pivot tables, images, editing |
| PPTX | Per-slide canvas drawn natively and scaled to fit, with a thumbnail rail | Text boxes with paragraph and run formatting, pictures, basic shapes with fills and lines, tables, groups, backgrounds, layout and master inheritance, speaker notes | Charts, SmartArt, audio and video, animations, transitions, WordArt effects |

**Why three renderers.** Word is flowing text, which WebKit selects, finds and lays out well. A sheet can hold hundreds of thousands of cells, and a view per cell would exhaust 8 GB. A slide is a fixed layout of positioned shapes, so it is drawn at absolute positions and scaled.

**Markdown** uses the same reading view as Word: swift-markdown builds the tree, which becomes HTML with the shared stylesheet, so typography is consistent. Editing is a separate `NSTextView`.

**Test corpus.** Collect real files from several authoring tools: Word, Google Docs export, LibreOffice, Pages export, PowerPoint, Keynote export, Excel, Numbers export. Give each parser fixtures and snapshot tests. Most bugs will be tool-specific quirks, not spec violations.

**Effort.** Word, Sheets and Slides are each L (three to four weeks or more of part-time work), and Slides is the riskiest because layout inheritance and text fitting are fiddly. Put it last among the three if decks matter least.

## Shortcuts

| Action | Shortcut | Notes |
| --- | --- | --- |
| Quick switcher | `⌘K` | As requested. It collides with "insert link" in many editors, so Carrel's Markdown editor uses `⇧⌘K` for links |
| New note (inside Carrel) | `⌘N` | Carrel creates nothing but notes, so New means New Note. Works when Carrel is the frontmost app |
| Quick Note from any app | `⌥Space` by default, configurable | One modifier plus one key, reachable with one hand. `⌘N` cannot be global; see below |
| Split pane | `⌘\` | Same idea as the original's `Ctrl+\` |
| Read aloud | `⌥⌘R` | The original's `F9` needs the Fn key on most Macs |

**Why `⌘N` is in-app only.** As a global hotkey it would take New away from every other app. Inside Carrel it is the standard New command, and since a note is the only thing Carrel creates, `⌘N` is the right shortcut for it. It replaces my earlier `⇧⌘N`.

**Why `⌥Space` for the global one.** You asked for one hand and no more than two keys, which means one modifier plus one key. Every `⌘` letter is claimed by apps, `⌥` plus a letter types a special character (`⌥E` types an accent), and `⌃` plus a letter is a text-editing binding in Cocoa text fields. `⌥Space` is the least contested: macOS leaves it alone, though launchers such as Raycast often take it. Settings should detect conflicts and let you record another combination.

**What a new note does.** `⌘N` and the global shortcut both create the note file immediately in the active vault's `Notes` folder, named by date and time, then rename it from the first line after a pause, so there is never a filename prompt. The global shortcut opens a small floating panel that closes on Escape. With no vault yet, Carrel asks once for a folder.

The hotkey uses the Carbon `RegisterEventHotKey` API, for example through the KeyboardShortcuts package (MIT). It does not need the Accessibility permission.

## macOS versions

macOS 27 is the primary target: it is what you two run, and what gets developed and tested daily. The project keeps a floor of macOS 14 so users on older versions can still run it.

| Tier | Versions | What to expect |
| --- | --- | --- |
| Primary | macOS 27 | Developed and tested daily; every feature and the newest polish |
| Supported | macOS 14 to 26 | Builds and runs with the same features; engines and services tested in CI; interface smoke-tested only on versions someone has actually run |
| Unsupported | Below macOS 14 | Not built |

**How the floor is enforced**

- Set the Xcode deployment target to macOS 14 and build with the newest SDK. The compiler then rejects any newer API used without an availability check, so a macOS-27-only call cannot slip into core code by accident.
- Keep every macOS 27 enhancement behind one small `Capabilities` seam: a protocol with a baseline implementation and a macOS 27 implementation, chosen once at launch with `#available`. Views never contain version checks.
- No core feature (reading, annotating, notes, Office files, vault, layouts, read-aloud) may need macOS 27. Version 27 adds polish only, so nothing is withheld from older users in v1.
- Use system colours, materials and controls for custom chrome such as the tab bar and dividers, instead of hard-coded styling. As far as I know, Apple's newest design language is applied by the system to standard controls when the app is built with the current SDK, and older versions fall back to the previous look, so a native look comes for free on both.
- Why 14 and not lower: it gives you the `@Observable` model and a mature SwiftUI, both of which cost real boilerplate to do without. Do not go lower unless someone needs it.

**What goes in the macOS 27 tier.** I have not verified what macOS 27's SDK adds, because it is newer than my reliable knowledge. Read its release notes during Spike A and list candidates in SwiftUI, TextKit, PDFKit, speech voices and WebKit. Adopt one only if it clearly improves a core flow and has a baseline fallback.

**Testing, honestly.** You have one Mac on macOS 27. Running older versions in a virtual machine on an 8 GB machine is heavy. So: run build and unit tests on older macOS versions in CI (GitHub-hosted macOS runners cover several; check which are current), and list in the README only the versions where someone has actually run the app. Treat the floor as "builds, engines tested" until a person on an older Mac has tried the interface.

## Build phases

Eleven phases, ordered so Carrel is useful early: PDFs, annotations, notes and layouts first, then the Office engines, which are now the biggest items. Sizes are rough guesses for part-time work: S is a weekend, M is one to two weeks, L is three to four weeks or more. Treat them as relative, not as a schedule.

*(roadmap: 11 phases, 3 gates: v0.1, v0.5, v1.0.)*

Each diamond is a release gate; the table below gives the exit test for every phase.

| # | Phase | Size | What ships | Done when |
| --- | --- | --- | --- | --- |
| 0 | Foundations | S | Xcode project, GPL-3.0 `LICENSE`, README with credit, sandbox and hardened runtime on, deployment target macOS 14, CI build on a macOS runner | App launches, opens a file by double-click and drag-drop; CI builds on a clean runner |
| 1 | Reader core and layouts | L | Layout engine (split tree, panes, tabs, drag to split, presets), PDF viewer (search, contents, zoom), image and text viewers, recents, session restore including layout | Four panes with draggable dividers; quit and reopen restores layout, tabs, PDF page and scroll; four PDFs open stay within the memory budget on the Air |
| 2 | PDF annotations | M | Highlight, underline, strikethrough, note, ink; delete individually; undo; `⌘S` save with hidden original backup, Revert to Original, Save a Copy; draft autosave | Annotations show in Preview after saving; revert restores the untouched original; a forced quit loses no strokes |
| 3 | Markdown and notes | M | `NSTextView` editor, reading view, toolbar, find and replace, paste handling, autosave and drafts, Quick Note shortcut | Type, force-quit, relaunch: no text lost; Quick Note opens from other apps |
| 4 | Word (DOCX) | L | Shared OOXML package reader, DOCX parser, reading view | Files from Word, Google Docs export, LibreOffice and Pages export read well; unsupported content shows as labelled placeholders |
| 5 | Sheets (XLSX, CSV) | L | Streaming sheet parser, lazily drawn grid, sheet tabs, CSV and TSV | A large workbook scrolls smoothly within the memory budget |
| 6 | Slides (PPTX) | L | Slide parser, layout and master inheritance, slide canvas, thumbnails, notes | Real course decks show text, pictures, shapes and tables in the right places |
| 7 | Vault and switcher | M | Add folders, sidebar tree, SQLite filename index, search, `⌘K` switcher, pins | A folder of several thousand files searches as you type |
| 8 | Read aloud | S to M | Text cleaner, speech controller, page and selection modes, speed, word highlight | Reads a PDF page and a selection; Stop is immediate |
| 9 | Web tabs | M | Web tab type, link interception, content blocking, downloads, bookmarks | Click a link in a PDF or note and it opens in another pane |
| 10 | Polish and release | M to L | Playground onboarding, Settings, icon, accessibility, signing, notarization, `.dmg`, Sparkle | Installs and runs on a second Mac with no warnings |

Phases 4 to 6 are independent of each other, and phases 7 to 9 are independent after phase 1, so reorder them to match what you two open most. Phase 6 (Slides) carries the most risk.

## v1 scope

v1 is a reader-first workspace. Editing is limited to notes and PDF annotations.

**In v1**

- Open PDF, DOCX, PPTX, XLSX, CSV, TSV, Markdown, plain text, HTML and common image formats, with Office files shown in Carrel's own reading views
- Flexible layouts: one to four panes, draggable dividers, presets, drag a tab to split; layout restored on relaunch
- Web tabs in any pane, session restore
- Vault folders with filename search, `⌘K` quick switcher, pins, bookmarks
- Markdown notes with autosave, paste handling, a global Quick Note shortcut
- Offline read-aloud
- PDF highlight, underline, strikethrough, note and ink annotations, saved into the PDF with a hidden backup of the original
- Light and dark mode following the system
- Print and export to PDF through the standard Mac print panel

**Deferred (after v1)**

- Content search across the vault (SQLite FTS5)
- CSV cell editing; any XLSX, DOCX or PPTX editing
- Office features outside the supported subset: charts, SmartArt, equations, headers and footers, formula calculation, animations
- More than four panes; tearing a tab off into its own window
- Online voices, as a separate opt-in
- Shortcuts and AppleScript actions, Services menu
- iCloud sync of bookmarks and session

**Out, on purpose**

- Accounts, telemetry, any server of ours
- Browser extras: extensions, password manager, WebGL toggles, cookie import and export
- Windows and Linux builds (until after v1; see Later)
- Mac App Store (see Licensing)

## Licensing, attribution and clean-room rules

This is practical guidance, not legal advice.

- **License Carrel as GPL-3.0-only** and put `SPDX-License-Identifier: GPL-3.0-only` at the top of each source file. EleViewer is GPL-3.0; matching it exactly means that if a fragment of its logic ever slips into Carrel by accident, the licenses are compatible and the only obligation left is keeping its notice.
- **Ideas and features are not copyrightable; code, text and assets are.** A Swift file written by translating a Python file line by line is a derivative work. "Inspired by" therefore means: work from the behaviour described in this plan, not with the original's source open next to yours.
- **Do not reuse** its code, comments, UI strings, README or guide text, screenshots, logo, or the name EleViewer. Write your own copy, including the Playground document.
- **Small utility logic** such as the speech-cleaning rules is easy to rewrite from the behaviour (strip Markdown markers, bare URLs, standalone page numbers, "Page X of Y" lines, LaTeX command names). If you ever do copy something, keep the original copyright notice and list it in a `NOTICE` file.
- **Credit it in the README**: "Inspired by EleViewer by karefined-eng (GPL-3.0): https://github.com/karefined-eng/eleviewer". This is courtesy, not a legal requirement, since you are not copying code.
- **Permission is not needed.** The GPL grants the right to study, modify and redistribute. If you still want to let the author know, the repo's README links Issues and Discussions, which are open channels.
- **Dependencies:** MIT, BSD and Apache-2.0 libraries are compatible with GPL-3.0 (Sparkle, swift-markdown and the KeyboardShortcuts package fall in these families; confirm each license when you add it). Avoid GPL-2.0-only code.
- **Icons:** SF Symbols are fine for a Mac-only app, but Apple's license limits them to Apple platforms. If you expect a website or other platforms, use an open set such as Lucide (ISC) instead.
- **Mac App Store:** GPL and the App Store's terms conflict, so distribute outside it. That matches the free-for-everyone goal anyway.

## Distribution on macOS

- **For the two of you:** your M2 Air builds and runs Carrel directly from Xcode, with no signing needed. For her Mac, either install Xcode there and build from source, or give her a signed and notarized build (below).
- **For anyone else:** signing and notarization need a Developer ID certificate from the Apple Developer Program (a paid yearly membership). Without it, recipients must approve the app manually in System Settings, under Privacy & Security, using "Open Anyway". This corrects my earlier right-click tip: on recent macOS versions that shortcut no longer works.
- **Sandbox on from day one.** The vault model (the user picks a folder) fits it. You need the user-selected-folder entitlement, the network-client entitlement for web tabs, and security-scoped bookmarks to remember vault folders. Retrofitting a sandbox later is painful.
- **Release flow:** archive in Xcode, sign with hardened runtime, notarize with `notarytool`, staple, package as a `.dmg`, publish on GitHub Releases from a macOS CI runner, and publish the SHA-256.
- **Updates:** Sparkle 2 with an EdDSA-signed appcast hosted on GitHub Pages. Ask on first launch whether to check for updates, so the no-telemetry promise stays true.
- **Later:** a Homebrew cask once releases are stable.
- **Requirement to settle:** deployment target is macOS 14 as the floor, with macOS 27 as the primary version (see macOS versions).

## Later: website and other platforms

A website is a companion, not a port. Browsers cannot reach a user's local folders the way a Mac app can (the File System Access API is limited to some browsers and needs per-folder permission each session), so a web version would suit sharing and reading, not the vault workflow. Windows already has EleViewer; Linux has no equivalent. Carrel on either platform would most likely mean a Tauri rewrite.

Keep these portable now so the later choice stays open:

- **Notes are plain Markdown files** in folders the user owns, with relative image links.
- **Session, bookmarks and pins are documented JSON** with a `version` field, so another client can read them.
- **The vault index is disposable.** It can be rebuilt from the folder, so it never needs migrating.
- **Pure-logic modules** (speech cleaner, Markdown handling, fuzzy matching, index queries) import no UI frameworks.
- **Prefer open icon and font choices** if a website is likely.

## Open decisions and first steps

**Decided**

- Native Swift, SwiftUI and AppKit; MacBook Air M2, 8 GB, Xcode, macOS 27.2.1 as the only development and test machine
- macOS 27 is the primary target; the project floor is macOS 14, behind a `Capabilities` seam
- Office files get custom parsers and renderers; Quick Look is not used
- PDF annotations are written into the PDF on Save, with a hidden backup of the original
- `⌘K` is the quick switcher; `⌘N` is New Note inside Carrel
- Flexible layouts, up to four panes in v1

**Still to decide before phase 1**

1. **Global Quick Note shortcut.** My pick is `⌥Space`. Do you use Raycast, Alfred or another launcher that already owns it? If so, choose another one-modifier combination.
2. **Link shortcut in the Markdown editor.** `⌘K` is taken by the switcher, so my pick is `⇧⌘K`.
3. **Where new notes go.** My pick: a `Notes` folder in the active vault, named by date and time, renamed from the first line.
4. **Pane limit.** Four in v1, raised only after measuring memory on the 8 GB Air.
5. **Sandbox from day one:** my pick is yes.
6. **Phase order.** Slides (phase 6) is the riskiest. If decks matter least, build it last.

**First three steps**

- [ ] **Repo:** create `carrel` with the GPL-3.0 `LICENSE`, the SPDX header convention, the README credit line and a `.gitignore`.
- [ ] **Xcode project:** a macOS app with the SwiftUI lifecycle, deployment target macOS 14.0, App Sandbox and Hardened Runtime on, with the user-selected-folder (read and write) and network-client entitlements.
- [ ] **Packages:** local Swift packages `CarrelEngines` (OOXML package reader first) and `CarrelServices`, each with a test target and no UI imports.
- [ ] **Spike A (one weekend):** a nested `NSSplitView` layout tree with a PDF in `PDFView` per pane. It proves the layout engine and the native PDF feel. While there, read the macOS 27 SDK notes and list candidate enhancements.
- [ ] **Spike B (one weekend):** open a real `.docx`, unzip it, parse `document.xml` into paragraphs, headings and tables, and render them as HTML in a script-free `WKWebView`. Try five real course files from different authoring tools, and confirm `evaluateJavaScript` still works with page scripts off.
- [ ] **Memory check:** open four panes (two PDFs, a document, a sheet) and watch Activity Monitor on the Air.
- [ ] Write one page on what you two actually do in a study session, then cut or reorder the phases to fit it.

### Sources

- [EleViewer repository](https://github.com/karefined-eng/eleviewer): README, `DEVELOPER_ONBOARDING.md`, `CHANGELOG.md`, `PRODUCT.md`, `docs/desktop-stack-prototype.md`, `docs/friction-log.md`, `docs/handoff/security-audit-2026-11-14.md`, and source files (`ui.py`, `tts_engine.py`, `instance_lock.py`, `file_handler.py`, `vault_index.py`, `paths.py`, `settings.py`, `session_manager.py`, `web_panel.py`, `pdf_viewer.py`, `theme.py`), read at the default branch as of 2026-11-27
- [EleViewer landing page](https://eleviewer.vercel.app)
