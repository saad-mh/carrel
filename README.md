# carrel

a quiet study workspace for macos. pdfs, word, powerpoint, excel, markdown, notes and web pages, side by side in one window. free, offline, open source.

## status
reading works: pdfs, word documents, spreadsheets, presentations, images, text and web pages in up to four panes, with tabs and session restore. pdfs can be highlighted in five colors, underlined, struck through, noted and drawn on, and their highlights and notes exported to a markdown note for revision. markdown and plain text can be edited, and markdown opens formatted, with ⇧⌘E to switch to its source. built to [this plan](docs/plan.md).

saving writes annotations into the pdf. carrel keeps a hidden copy of the original, which the file menu can restore, show or delete.

word documents open in carrel's own reading view, which shows content rather than page layout. what it can't draw, such as charts and equations, is marked where it was. headers and footers are left out.

xlsx, csv and tsv open as a read-only grid with sheet tabs, frozen panes, copy and find. formulas show the result the file last saved. charts and conditional formatting are left out.

pptx slides are drawn one at a time beside thumbnails and speaker notes, with find and copy. charts, smartart, video and animations are left out. office fonts that macos lacks are substituted, so lines may break differently.

## windows
⇧⌘N opens another window with its own panes and tabs, and tabs drag between them. ⌘Q brings every window back next time. close them one by one and the last one is what returns; closing it leaves carrel running, unless settings have that quit instead.

⇧⌘T reopens a closed window, and history lists them. the last ten are kept for up to 30 days, full web addresses included, and not at all with history off.

## folders
add folders to the sidebar to browse them as trees. ⌘K finds a file by a few letters of its name or path, and anything can be pinned from its tab or sidebar row. carrel keeps only an index of file names, and rescans when you come back to it. removing a folder leaves its files alone.

## web
links in pdfs, word documents and markdown open in a web tab beside them. ⌘T opens a blank one, and words typed as an address are searched with duckduckgo. downloads are saved where you choose, and pages can be bookmarked to the sidebar. known ad and tracker hosts are blocked, which settings can turn off.

## history
⌘Y lists the files and pages opened in carrel, filtered by kind or a few letters. it stays on your mac. query strings are left out of addresses unless settings say otherwise, which can also turn history off or have it forget after 30 or 90 days.

## notes
⌘N starts a note, and ⌥space starts one from any app while carrel is running. both go in a `Notes` folder inside a folder you choose, or else the first one in the sidebar, named after their first line. notes save as you type. pasted images go to `assets` beside them.

## read aloud
⌥⌘R reads the selection, or else the pdf page, slide or document in view, and stops it again. it uses the voices on your mac, so nothing leaves it. words are marked as they are read, except on slides. spreadsheets and scanned pages are not read.

## getting started
the first launch opens a playground page to practise on, also under the help menu. ⇧⌘] and ⇧⌘[ move between tabs, ⌥⌘] between panes, and ⌃⌘] sends a tab to the next pane.

## install
download the `.dmg` from the [latest release](https://github.com/saad-mh/carrel/releases/latest) and drag carrel to applications. it isn't notarized yet, so the first time, macos blocks it: allow it under system settings, privacy & security, "open anyway".

## requirements
macos 27 first. macos 14 and later supported.

## build
open `Carrel/Carrel.xcodeproj` in xcode 27 and run. xcode fetches [swift-markdown](https://github.com/swiftlang/swift-markdown) (apache-2.0) and [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (mit) and [Sparkle](https://github.com/sparkle-project/Sparkle) (mit) on first build.

each build raises the version by 0.0.1 from 1.0, counted locally in `Carrel/.build-number`. updates compare that count, so it must not go backwards.

```sh
swift test --package-path Packages/CarrelServices
swift test --package-path Packages/CarrelEngines
```

## release
`scripts/release.sh` builds a `.dmg`, its sha-256 and the update feed in `build/release`, then prints the command that publishes them. with a Developer ID certificate it also notarizes.

## credit
inspired by [eleviewer](https://github.com/karefined-eng/eleviewer) by karefined-eng. carrel is a fresh implementation from its described behavior, not a port of its code.

## license
gpl-3.0-only. see [license](LICENSE).
