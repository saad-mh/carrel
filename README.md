# carrel

a quiet study workspace for macos. pdfs, word, powerpoint, excel, markdown and notes, side by side in one window. free, offline, open source.

## status
early. reading works: pdfs, images and plain text in up to four panes, with tabs and session restore. pdfs can be highlighted, underlined, struck through, noted and drawn on. the rest of the list below is [planned](docs/plan.md).

saving writes annotations into the pdf. carrel keeps a hidden copy of the original, which the file menu can restore, show or delete.

## what it will do
- read and annotate pdfs, saved into the file
- open docx, xlsx, pptx, csv, markdown and images natively
- split panes with tabs, up to four
- quick notes, quick switcher, read aloud

## requirements
macos 27 first. macos 14 and later supported.

## build
open `Carrel/Carrel.xcodeproj` in xcode 27 and run. no dependencies to install.

```sh
swift test --package-path Packages/CarrelServices
```

## credit
inspired by [eleviewer](https://github.com/karefined-eng/eleviewer) by karefined-eng. carrel is a fresh implementation from its described behavior, not a port of its code.

## license
gpl-3.0-only. see [license](LICENSE).
