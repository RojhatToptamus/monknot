<p align="center">
  <img src="docs/images/monknot-readme-icon.png" width="104" height="104" alt="Monknot app icon">
</p>

<h1 align="center">Monknot</h1>

Monknot is a native macOS app for editing Markdown, HTML, source code, and plain
text directly in local folders. It also previews and exports Markdown, searches
and annotates PDFs, and runs multiple terminal sessions.

Optional writing assistance corrects spelling and grammar inline. On supported
Macs with macOS 26, Apple’s on-device model adds reviewed sentence repairs and
short completions.

<p align="center">
  <a href="https://github.com/RojhatToptamus/monknot/releases">
    <img src="docs/images/download-for-macos.svg" width="224" alt="Download Monknot for macOS">
  </a>
</p>

<p align="center">
  <sub>macOS 14 or later · Apple silicon</sub>
</p>

<p align="center">
  <a href="https://monknot.app">Website</a>
  ·
  <a href="https://github.com/RojhatToptamus/monknot/releases">Releases</a>
  ·
  <a href="https://monknot.app/support">Support</a>
</p>

<br>

<p align="center">
  <img src="docs/images/monknot-workspace.png" alt="Monknot editing README.md in Preview, with the block menu open after typing /to below a to-do list">
</p>

<p align="center">
  <sub>Preview · <code>/</code> opens the block menu, and every edit is written to the file as Markdown</sub>
</p>

## Capabilities

- **Local files:** Monknot reads and writes supported files in place. It does
  not import them into a separate library. The sidebar lists every file in the
  folder except hidden ones, build folders such as `node_modules`, and packages;
  archives, Office documents and other binary files open in their default app.
- **HTML:** Preview shows an HTML file as Safari does. Its scripts run, and it
  loads styles, scripts and images from inside the workspace folder. Edits made
  beside it in Source show when you pause typing, before you save. Links to
  workspace files open in a tab, and web links open in your browser.
- **Notebooks:** Jupyter notebooks (`.ipynb`) show their cells and outputs in
  Preview and their JSON in Source.
- **Markdown:** Edit with syntax highlighting, formatting shortcuts (⌘B, ⌘I,
  ⌘E, ⌘K), tabs, Quick Open, heading navigation, daily notes, and wikilinks.
- **Editing in Preview:** Edit Markdown as rendered text in the full-width
  preview, with a block menu: `/` at the start of a line inserts text,
  headings, lists, to-dos, toggles, callouts, quotes, tables, dividers, code,
  images, video, audio, files, a new page or a table of contents. Drag a
  block's handle to reorder it, or click it to turn the block into another
  kind, duplicate or delete it. Selected text gets a floating format bar, and
  `[[` lists workspace notes to link. Each edit is written to the file as
  Markdown text, so syntax Monknot does not render is kept as written.
- **Alignment and image size:** Center or right-align paragraphs, headings,
  images and video (⇧⌘E, ⇧⌘R, ⇧⌘L for left, or from the format bar, the block
  menu or the bar over an image). The file gets `<div align="center">` around
  those blocks, which GitHub renders the same way. Drag the handles on an image's
  or video's sides to resize it. The width is saved in the alt text as Obsidian
  writes it, `![Chart|480](chart.png)`. GitHub ignores the width and shows the
  image at its own size. Double-click a handle to return to that size.
- **Preview and export:** Render Markdown beside the source with synchronized
  scrolling. Export Markdown to PDF with page and layout controls.
- **Search and replace:** Search text files and selectable PDF text across a
  folder. Preview and scope multi-file replacements, then undo the last batch.
- **PDF:** Add highlights, underlines, strikeouts, drawings, and text boxes.
  Export annotations to Markdown or save an annotated PDF copy. Read pages
  dimmed, or dark with light text in your theme's colours, from the PDF bar;
  the file is not changed.
- **Terminal:** Run multiple `zsh` sessions in the active document or workspace
  folder. Search the bounded scrollback for each session.

### Writing assistance

Monknot uses macOS spelling and grammar services for inline typo fixes and
reviewed corrections in Markdown, `.txt`, and `.text` files. System inline
predictions can also suggest text as you type.

On macOS 26, you can enable **On-device writing assistance (Beta)**. It uses
Apple Intelligence for reviewed sentence repairs and short completions. The
option is off by default and requires a supported Mac, language, and enabled
model. Press Tab to accept the next word, or hold Tab to accept the full
completion.

Apple Writing Tools are available on macOS 15.2 or later when macOS reports
that they are ready.

Typo fixes, reviewed repairs and on-device completions work the same way when
you edit Markdown in Preview as in the source, except inside table cells, where
Preview does not check or complete text. System inline predictions appear only
in the source, and Show Writing Tools in Preview switches to the source and
opens Writing Tools there.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="website/shots/writing-assistance-light.gif">
    <source media="(prefers-color-scheme: dark)" srcset="website/shots/writing-assistance.gif">
    <img src="website/shots/writing-assistance.gif" width="800" height="520" alt="Monknot editing Field-brief.txt in Source. The demo offers a sentence's typos and grammar slip as one repair for review and takes it with Tab, accepts a full on-device completion by holding Tab, and opens Apple Writing Tools.">
  </picture>
</p>

<p align="center">
  <sub>Reviewed sentence repairs · On-device completions · Apple Writing Tools</sub>
</p>

<p align="center">
  <img src="docs/images/monknot-pdf.png" alt="Monknot showing an exported PDF with a highlight and an underline, and the PDF markup tools above it">
</p>

<p align="center">
  <sub>PDF · Highlight, underline, strike out, draw and add text boxes</sub>
</p>

<p align="center">
  <img src="docs/images/monknot-terminal.png" alt="Monknot with README.md in Preview beside a terminal session that ran wc and grep in the workspace folder">
</p>

<p align="center">
  <sub>Terminal · New zsh sessions start in the open document's folder, beside the editor</sub>
</p>

## Install

1. Download the latest Apple-silicon DMG from [GitHub Releases](https://github.com/RojhatToptamus/monknot/releases).
2. Open the DMG and drag **Monknot** into **Applications**.
3. Open Monknot.

Release downloads are signed with a Developer ID certificate and notarized by Apple.

## Useful shortcuts

| Action | Shortcut |
| --- | --- |
| Quick Open | <kbd>⌘ P</kbd> |
| Go to Heading | <kbd>⇧ ⌘ O</kbd> |
| Show Writing Tools | <kbd>⌃ ⌘ R</kbd> |
| Show or hide the split editor | <kbd>⌘ \</kbd> |
| Show or hide the terminal | <kbd>⌥ ⌘ J</kbd> |

## License

Monknot is available under the [MIT License](LICENSE). Third-party components
remain subject to their respective license terms in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
