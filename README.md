# carrel

![release](https://img.shields.io/github/v/release/saad-mh/carrel?style=flat-square&color=blue)
![platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey?style=flat-square)
![downloads](https://img.shields.io/github/downloads/saad-mh/carrel/total?style=flat-square&color=success)
![license](https://img.shields.io/github/license/saad-mh/carrel?style=flat-square)
![stars](https://img.shields.io/github/stars/saad-mh/carrel?style=flat-square&color=gold)

**a quiet, native study workspace for macos.**

carrel keeps your readings, slides, assignments and notes together in one window. it is free, offline-first and open source, and built with swift rather than a bundled browser, so it stays small and feels like a mac app.

## why carrel

why open 10 different apps to read a pdf, a word doc, a powerpoint, a csv and a web page, when you can keep them all in one window? carrel is designed for students and researchers who want to focus on their work without distractions.

### features

1. **split panes**
   up to four panes in a window, and any pane can hold a pdf, a document, a note or a web page. read the textbook on the left, research on the right. `⌘\` splits, and tabs drag between panes and windows.

2. **folders and quick open**
   add your school folders to the sidebar as trees. `⌘K` finds a file by a few letters of its name or path. carrel keeps only an index of file names and never touches the files.

3. **session restore**
   quit, crash or lose power and carrel brings back your windows, tabs, pages and scroll positions. `⇧⌘T` reopens a closed window.

4. **pdf annotation**
   highlight in five colors, underline, strike through, add notes and draw. annotations are written into the pdf itself, so any reader sees them, and a hidden copy of the original can be restored. export highlights and notes to a markdown note for revision.

5. **web beside your work**
   links in documents open in a web tab next to them. downloads, bookmarks and a built-in blocker for known ad and tracker hosts.

6. **quick note**
   press `⌥space` from any app while carrel is running and a note opens. notes are plain markdown, saved as you type, with pasted images kept beside them.

7. **read aloud**
   `⌥⌘R` reads the selection, or the page, slide or document in view, using the voices on your mac. words are marked as they are read.

### file support

* **pdf**: search, contents sidebar, annotations, read aloud.
* **word (.docx)**: opens in carrel's own reading view, which shows content rather than page layout. charts and equations are marked where they were.
* **powerpoint (.pptx)**: slides beside thumbnails and speaker notes, with find and copy.
* **excel and csv (.xlsx, .csv, .tsv)**: a read-only grid with sheet tabs, frozen panes, copy and find. formulas show the last saved result.
* **markdown and text**: edit with live formatting, `⇧⌘E` to switch to the source.
* **images and web pages**.

## download

get the `.dmg` from the [latest release](https://github.com/saad-mh/carrel/releases/latest) and drag carrel to applications. it isn't notarized yet, so the first time macos blocks it: allow it under system settings, privacy & security, "open anyway". carrel updates itself through sparkle.

requires macos 14 or later. built for macos 27 first.

## privacy

carrel works offline and needs no account.

* **documents** are opened and read on your mac. nothing is uploaded.
* **read aloud** uses on-device voices.
* **history** stays on your mac. query strings are left out of addresses by default, and settings can turn history off or have it forget after 30 or 90 days.
* **the network** is used for web tabs, downloads and update checks only.

## for developers

open `Carrel/Carrel.xcodeproj` in xcode 27 and run. the first build fetches [swift-markdown](https://github.com/swiftlang/swift-markdown) (apache-2.0), [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (mit) and [Sparkle](https://github.com/sparkle-project/Sparkle) (mit).

```sh
swift test --package-path Packages/CarrelServices
swift test --package-path Packages/CarrelEngines
```

engines and services import no ui frameworks. the design and its reasons are in the [build plan](docs/plan.md).

each build raises the version by 0.0.1 from 1.0, counted locally in `Carrel/.build-number`. updates compare that count, so it must not go backwards. `scripts/release.sh` builds the `.dmg`, its sha-256 and the update feed in `build/release`, and notarizes when a Developer ID certificate is present.

## credit

inspired by [eleviewer](https://github.com/karefined-eng/eleviewer) by karefined-eng. carrel is a fresh implementation from it, with native approach and minor new features.

## license

gpl-3.0-only. see [license](LICENSE).
