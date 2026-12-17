# Monknot Agent Guide

This file orients AI agents and contributors working in this repository. Keep it current when major files, targets, or workflows move.

## Project Overview

Monknot is a SwiftPM macOS app for browsing a workspace, opening multiple files in lightweight tabs, editing Markdown and text-like files, editing Markdown visually in Preview, viewing and marking up PDFs and images, playing video and audio, showing Jupyter notebooks, listing every other file (archives, Office documents and other binary files open in their own app), searching text/PDF documents, exporting Markdown to PDF, and running an embedded terminal.

Direct releases use Sparkle 2 for standard in-app updates. The custom bundle
builder embeds and signs Sparkle.framework; GitHub Releases host immutable
DMGs and the signed appcast.

The package is organized around these main SwiftPM targets and helper executables:

- `MonknotCore`: reusable model and service logic with minimal UI coupling.
- `MonknotApp`: macOS application layer (SwiftUI, AppKit bridges, stores, views) including `@main`.
- `MonknotExport`: stdio/CLI read-only workspace export (`monknot-export --workspace PATH --json`).
- `MonknotCapture`: CLI helper for building and opening `monknot://capture` URLs (`monknot-capture`).
- `MonknotThemeCatalogExport`: build-time JSON export of the canonical theme catalog for the
  product website.

The package declares these test targets:

- `MonknotTests`: XCTest coverage for `MonknotCore`.
- `MonknotAppTests`: XCTest integration coverage for `MonknotApp` (`WorkspaceStore` conflict and dirty-state behavior).
- `RepositoryContractTests`: XCTest coverage for build, release, workflow, license, and repository policy.
- `MonknotSmokeTests`: one scanner-to-search-to-render executable smoke path.
- `MonknotStoreSmokeTests`: one executable `WorkspaceStore` open, edit, save, and external-change path.

## Copy and Documentation

All user-facing copy must describe Monknot concretely. This applies to the website, README, documentation, release notes, onboarding text, feature descriptions, empty states, and other product copy.

### Core rule

Do not write text simply because a section has space for text. Every sentence must either:

- explain what Monknot does,
- explain why a feature is useful,
- help the user complete a task,
- communicate an important limitation or behavior, or
- provide information the user genuinely needs.

If a sentence does none of these, remove it instead of replacing it with different filler.

### Avoid generic marketing copy

Do not use vague statements that could describe hundreds of unrelated products.

Avoid copy such as:

- "Open a folder and start."
- "Built for focus."
- "Everything you need in one place."
- "Your workspace, your way."
- "Stay in flow."
- "A seamless experience."
- "Powerful yet simple."
- "Designed for productivity."
- "Take your workflow to the next level."

Do not replace bad copy with a different version of the same idea.

### Describe the real product

Copy must be based on the current implementation, not assumptions or old marketing text.

Monknot is a native macOS application for working with local files. Its capabilities include, where relevant:

- Markdown editing
- Markdown preview and export
- PDF tools
- an integrated terminal
- local/offline AI writing features such as autocomplete and autocorrection

Only mention features that actually exist in the current repository.

Prefer concrete wording such as:

> Native macOS Markdown editor with PDF tools, an integrated terminal, and offline AI writing assistance.

over abstract positioning such as:

> A native workspace for the files already on your disk.

### Headlines and feature copy

Headlines should communicate the feature or benefit directly.

Bad:

> Work without interruptions

Better:

> Edit Markdown beside your terminal

Bad:

> Smarter writing

Better:

> Offline autocomplete and autocorrection

Supporting text should add information that is not already obvious from the heading or screenshot.

### README

The README is technical product documentation, not a landing page.

It should quickly communicate:

1. what Monknot is,
2. its main capabilities,
3. what platforms it supports,
4. how to install or run it,
5. anything contributors or users need to know.

Keep it factual and easy to scan. Do not fill it with slogans or repeat website copy unnecessarily.

### Website

Website copy may be more concise than documentation, but it must still communicate real product value.

Prefer screenshots, demonstrations, and concrete feature descriptions over paragraphs of positioning language.

Do not explain obvious interactions such as clicking a button, opening a folder, or starting the app unless the instruction is genuinely necessary.

### Editing existing copy

When modifying existing product copy:

1. Read the surrounding page or document first.
2. Check the implementation when necessary to verify claims.
3. Remove redundant, vague, or repeated text.
4. Preserve useful information even if the wording changes.
5. Keep terminology consistent across the website, README, and application.
6. Review the final page as a whole rather than optimizing sentences independently.

Shorter and more specific is preferable to polished but meaningless copy.

## Repository Map

- `Package.swift`: SwiftPM manifest. Add new compile targets or resources here if they should be part of SwiftPM builds/tests.
- `Sources/MonknotCore/Models`: value types and enums shared by the app and tests.
- `Sources/MonknotCore/Services`: core services for scanning workspaces, rendering Markdown HTML, parsing outlines, and searching workspaces.
- `Sources/MonknotCore/Resources`: `renderer.js` (the one Markdown parser and renderer, used by the preview, PDF export and the editor; every block and inline node records its source range) and `preview.css`; `editor.js` and `editor.css`, the visual editor loaded only into an editable Preview.
- `Sources/Monknot/App`: app entry point and application delegate.
- `Sources/Monknot/Stores`: `@MainActor` observable state containers for workspace, themes, terminal state, and Markdown outline state.
- `Sources/Monknot/Models`: app-layer UI state models such as save state and document search state.
- `Sources/Monknot/Views`: SwiftUI views and AppKit/WebKit/PDFKit representables.
- `Sources/Monknot/Services`: app-layer services that need platform APIs, including PDF export, FSEvents, and PTY management.
- `Sources/Monknot/Support`: SwiftUI support types, command wiring, keyboard monitoring, color/theme bridging, and window chrome helpers.
- `Sources/Monknot/Resources`: bundled terminal web assets.
- `Sources/MonknotThemeCatalogExport`: canonical theme-catalog JSON exporter used by the website
  build.
- `website`: dependency-free single-page product site. `npm run build` produces `website/dist`
  and derives its theme explorer data from `MonknotThemeCatalog`.
- `Tests/MonknotTests`: XCTest unit tests for core services and models.
- `Tests/MonknotAppTests`: XCTest integration tests for app-layer store behavior.
- `Tests/RepositoryContractTests`: repository, workflow, release, security, license, and real CLI process contracts.
- `Tests/MonknotSmokeTests`: scanner-to-search-to-render executable smoke test.
- `Tests/MonknotStoreSmokeTests`: executable `WorkspaceStore` lifecycle smoke test.
- `script/build_and_run.sh`: manual ad-hoc-signed app bundle builder/runner. It compiles explicit source-file lists and copies runtime resources into `dist/Monknot.app`.
- `dist`: local build output. Treat as generated.

## Main Runtime Flow

1. `MonknotApp` creates shared `WorkspaceStore` and `ThemeSettingsStore`, then renders `ContentView`.
2. `ContentView` owns UI preferences via `@AppStorage`, restores the previous workspace, coordinates lightweight document tabs, sidebar/detail layout, document search, workspace search, Markdown outline parsing, source jumps, terminal visibility, and Markdown PDF export.
3. `SidebarView` displays the workspace tree from `WorkspaceStore.rootNode`, recent documents, optional git status badges when a status map is supplied, selects and opens folders, selects several items with ⇧/⌘-click, takes keyboard focus when clicked, on a file's row and in Recents too (`SidebarDocumentOpenFocus.tree`), and below the rows, where a click selects nothing (`SidebarClipView`), so ⌘V from the sidebar pastes into the workspace rather than the open note (arrow keys, Home/End and type-to-select move the selection without opening files; ⌘↓ opens, and a document shown for typing then takes focus once it has loaded and mounted, `TerminalFocusRestorer.focusDocumentWhenShown` and `documentViewDidMount`; Return, ⌘D, ⌘⌫ and ⌘A act on the selection), handles drops, manages file/folder context menu actions, routes file opens through `ContentView` tab actions, and presents `WorkspaceSearchView`.
4. Markdown/HTML split editor: `EditorPaneView` can show source and preview side by side via `HSplitView` when split view is enabled (View menu or ⌘\\). Split view preference persists per document via `DocumentSplitViewPersistence` (`Monknot.markdownSplitView.<path-hash>` with legacy fallback to `Monknot.markdownSplitView`). Split divider ratio (source pane fraction) persists per document via `Monknot.markdownSplitRatio.<path-hash>` and is applied through `DocumentSplitViewRatioAccessor` (NSSplitView delegate on the editor split). Markdown split syncs scroll by source line via `MarkdownScrollSync`, `renderer.js` (`monknotScrollToLine` / `monknotVisibleSourceLine`), and `MarkdownPreviewView`/`NativeMarkdownEditorView` callbacks. HTML split uses proportional line sync via `HTMLScrollSync` and `HTMLPreviewView`'s page script (`scrollToLine` / `visibleLine`). PDF and other kinds are unchanged.
5. `EditorPaneView` switches on `WorkspaceDocument.kind`:
   - The `DocumentTabBar` above the editor renders open tab metadata only; inactive tabs do not instantiate hidden editors/previews.
   - Sidebar/recent/search/quick-open navigation opens regular lightweight tabs. Inactive tabs keep metadata only and do not instantiate hidden editors/previews.
   - Markdown source: `MarkdownTextEditor`.
   - Markdown preview: `MarkdownPreviewView`. In Preview (not beside Source) an editable Markdown document gets a `MarkdownVisualEditingConfiguration` and is edited in place; see "Visual editing in Preview" below.
   - HTML (`canPreviewHTML`): `MarkdownTextEditor` in Source; `HTMLPreviewView` in Preview, see "HTML Preview" below.
   - Text/source/data text files: `MarkdownTextEditor` as a generic plain text editor.
   - PDF: `PDFPreviewView`.
   - Image (raster formats in `WorkspaceDocumentSupport.imageExtensions`): `PDFPreviewView` on an `ImageMarkupPage`. SVG stays a text document.
   - Media (video and audio in `WorkspaceDocumentSupport.mediaExtensions`): `MediaPlayerView`, AVKit's `AVPlayerView` with inline controls.
   - Jupyter notebooks (`.ipynb`, `canPreviewNotebook`): `MarkdownTextEditor` on their JSON in Source; Preview renders `JupyterNotebookMarkdown`'s Markdown of their cells and outputs read-only in `MarkdownPreviewView`.
   - Every other file (archives, Office documents, binaries, `.unsupported`): listed in the sidebar and never read; `UnsupportedDocumentView` offers to open it in the app macOS uses for it. Generic Quick Look preview is intentionally disabled for performance.
6. `WorkspaceStore` is the main app state owner for workspace selection, document loading, dirty text, save state, file operations, security-scoped bookmarks, external file refresh, selected document state, and the sidebar's own selection (`sidebarItemSelection`, a `SidebarSelection` of one or more items with an anchor and a lead; empty while the sidebar selects the open document). `selectedFolderID` is the one selected folder, `sidebarSelectionIDs`/`sidebarSelectionURLs` every selected item, and `sidebarTargetFolderURL` is where New and Paste put items. Copy, Cut, Paste, Duplicate, Move to Trash and drags take several items (`putItemsOnPasteboard`, `duplicateItems`, `deleteItems`, a move run for several moves); moves, copies and Move to Trash of several items record one undo step each. Return, ⌘D and ⌘⌫ act only on items a row shows selected, and a selection whose items vanish outside Monknot clears rather than widening to their folder. `sidebarNodeKinds` indexes the tree's items once per scan, so selection checks never walk the tree per item.
7. `WorkspaceDocumentScanner` builds the sidebar tree and document list from the selected workspace.

## Visual Editing In Preview

- The Markdown source is the only document. `editor.js` renders it with `renderer.js` and turns every
  edit on the page into one patch `{from, to, inserted}` on the source; it never converts HTML back to
  Markdown. Unrendered Markdown therefore survives byte for byte.
- Each editable unit (paragraph, heading, item text, table cell, code block, raw block, empty line)
  maps visible text offsets to source offsets. Every node (a block at any depth, or a list item) keeps
  the offsets it was parsed at plus a `shift` relative to its `parent`, so an edit moves what follows
  it by changing a few numbers; read a node's offsets with `atNode`/`bStart`/`bEnd`, and a unit's own
  with `S`. A unit's `top` is its top-level block (handles, `blockIndex`, list targets).
- After a patch only the affected blocks are re-parsed, resynchronising at the next unchanged block:
  at the top level, or inside the toggle body, quote or list holding the changed lines
  (`applyInside`), so typing in a 5,000-paragraph toggle costs what a plain paragraph does. A change
  that would move where that container ends (a fence or `<details>` line in a toggle, a line losing
  its `>`, a list's first marker) re-parses at the level above. The page replaces only the changed
  blocks' or items' elements; an item keeps its `<li>`, since a new one makes WebKit renumber every
  item after it. A container's own line lists (`body`, `lines`, `inner`) go stale after edits inside
  it, so they are read from the source (`nodeLines`). A footnote's text is updated in place, and only
  a changed link reference or footnote key renders the whole document again.
- `renderer.js` reads CommonMark backslash escapes (`\*` shows `*`); an escape's backslash is markup
  that typing stays outside of, and that is deleted, styled and copied with its character. `editor.js`
  `keepBackslashes` keeps a shown backslash shown wherever an edit would put punctuation after it,
  except in code. `htmlToMarkdown` (HTML pasted from other apps), Remove Inline Code and code-to-text
  escape text that would otherwise read as Markdown, such as `2020\. A year` or `snake\_case`.
- The read-only page watches `#content`'s subtree for the element holding its reading anchor, since an
  edit inside a container replaces nested elements or what a kept `<li>` holds.
- The page is the single writer while Preview is editable. It posts each patch with a version number
  to `MarkdownPreviewView.Coordinator` (`monknotEditor` message), which mirrors the page's text,
  moves local edits past app patches the page has not applied yet, applies the patch through
  `WorkspaceStore.applyTextMutation` and records undo in `MarkdownVisualEditingSession`. Store changes
  the page did not make (file changed on disk) are diffed against the text already sent, go to the page
  as patches and clear Preview's undo history. Undo and redo apply to the store first, as one combined
  patch checked against the text it removes and 32 characters on each side; a step that no longer fits
  beeps and changes nothing. A mismatch resets the page to the store's text. Files dropped on the page
  go through the same import as the Image, Video, Audio and File blocks (`dropFiles`).
- `MarkdownVisualEditingSession` is owned by `EditorPaneView`, so Preview's undo history survives a
  switch to Source and back; steps verify the text they change. `MarkdownEditorWebView` hands the Edit
  menu that undo manager and drops WebKit's own undo registrations.
- Menus (slash, block menu with its Turn Into and Align submenus, callout kind, wikilinks, table,
  code language), the floating format bar, link card and editor, and table bar live in the page
  (`editor.js` `UI`); the media bar and resize handles are `editor.js` `Media`; the block handles
  and drag-and-drop are `editor.js` `Handles`. All are styled by `editor.css` from theme tokens;
  their glyphs come from `MarkdownEditorIconAssets` as mask images, named as `MonknotIcon` names them, and
  `MarkdownPresentationTokenTests` checks the glyphs the page asks for and the glyphs drawn match,
  both ways. There is no docked Markdown toolbar in any view mode; the word count is
  `MarkdownWordCountLabel` in the editor's corner. design.md §10.10 is the interaction spec.
- Notion's blocks map to Markdown the renderer parses: toggles are `<details>`/`<summary>` (an unclosed
  one runs to the end, which keeps re-parsing local), callouts are `> [!KIND]` quotes, `[TOC]` lists the
  top-level h1–h3. A toggle's open state on the page is view state carried across re-parses
  (`carryToggleState`), never written to the file. Units carry `scope` (the toggle whose body holds
  them); joins never cross it, so toggle markup cannot be broken by Delete or Backspace.
- Alignment is `<div align="center">` or `<div align="right">` around blocks, a blank line inside
  each edge, as GitHub renders it; left has no div. `renderer.js` parses it as an `align` container
  like a toggle's body (`containerBody`, units scoped to it, re-parsed inside by `applyInside`), so
  text never joins across its edges. `planAlign` regroups the blocks from the first to the last it
  changes into runs of one alignment and writes only div lines, so taking an alignment away gives
  back the file; an empty line is aligned on its own (`alignEmptyLine`, a div whose body is one
  blank line). ⌫ at the start of a div's first block takes its alignment away, ⌫ after a div and ⌦
  at its end join text into it (`joinIntoDiv`), and ↩ after an aligned image that ends its div
  starts a line after the div. A toggle's or div's last empty line writes a blank line before the
  closing tag when typed in. ⇧⌘L / ⇧⌘E / ⇧⌘R, the format bar's alignment selector, the block menu's
  Align › (one `choiceMenu` lists Turn Into's blocks or the alignments) and the media bar all run
  it.
- An image's or video's width is a number after a bar at the end of its alt text, as Obsidian writes
  it: `![Chart|480](chart.png)` (`RE_MEDIA_WIDTH`, read by the renderer as the `width` attribute).
  `mediaAt` finds an image's Markdown and `planMediaWidth` writes or removes the number. The page's
  `Media` module (beside `Handles`) shows the media bar and the side handles: a drag resizes the
  element live and writes one patch when it lets go, a double-click removes the width.
- Whole-block operations (`planMoveBlock`, `planDuplicateBlock`, `planDeleteBlock`, `planWrapToggle`,
  `planWrapCallout`, `planUnwrapQuote`) move source lines: a top-level block, or a list item with its
  nested items. The page messages `requestFile` (image, video, audio, file), `createPage`,
  `showEmoji` and `copyText` reach `MarkdownPreviewView.Coordinator`; `WorkspaceStore.createPage`
  writes the Page block's file beside the note.
- Typing `[[` posts `wikilinkQuery` messages; the coordinator ranks `wikilinkDocuments` with
  `WikilinkAutocompleteService` off the main actor and answers `MonknotEditor.wikilinkSuggestions`
  with the query's serial, so Preview lists the same notes, in the same order, as Source completes.
- Writing assistance (Flow) works while Preview edits: `MarkdownPreviewFlowCoordinator`
  (`MarkdownPreviewFlow.swift`, owned and torn down by `MarkdownPreviewView.Coordinator`) hosts the
  `EditorFlowPipeline` Source runs (`EditorFlowCheckPlanner`, the `EditorFlowCheckingClient` checker,
  `FlowSentenceRepairService`, `FlowProseCompletionService`, cooldowns and suppression) on the
  coordinator's mirror of the source and the caret's source offset, and every repair decision, the
  timings (`EditorFlowTiming`) and the model cooldowns (`EditorFlowModelCooldown`) come from
  `EditorFlowRepairPolicy.swift`; only the presentation and taking a fix or completion are per editor. Preview scans for protected Markdown
  only while a Flow setting is on, and its context menu's Ignore Spelling also reaches Flow's spell
  document tag. The page reports `focus`, its version and focus with each `selection`, and `flow` messages
  (accept, dismiss, cancel, unrendered, declined, settled, revert); the coordinator answers with
  `MonknotEditor.flow` (`configure`, `review`, `ghost`, `clear`, `apply`, `revertRefused`, after which
  the page deletes as ⌫ would have). ⌫ takes a fix back only while its `⌫ undo` hint shows, which
  `settled` reports. editor.js's `Flow` draws a
  review, a completion or a fix's mark as skipped non-editable spans or wrappers the text model never
  sees, and anything taken arrives as an `apply` patch (change kind `flow`, one undo step named as in
  Source) checked against the source first. `FlowProtectedRangeService` keeps both editors out of
  code, link addresses, URLs, HTML, front matter and a table's pipes; Preview also runs nothing while
  the caret is in a table cell (the page reports `cell` with each edit and selection), and checks
  nothing and asks its models nothing while a menu or the link field is open (the page posts `menu`
  when one opens or the last one closes). Tests inject fakes through
  `EnvironmentValues.markdownPreviewFlowDependencies`. WebKit's own inline predictions stay off.
- Edit › Check Document Now in Preview checks the sentence before the caret at once; Show Writing Tools
  switches to Source (`MarkdownTextEditor`'s `writingToolsRequested`) and opens them there. Beside
  Source the preview is read-only.

## HTML Preview

- `HTMLPreviewView` shows an HTML file as Safari shows the same file from disk. WebKit loads the file
  from its URL (`loadFileURL`, with the workspace as the readable folder), so the page's scripts run,
  its files load from inside the workspace only, and WebKit's own rules for `file:` pages keep its
  scripts from reading other files. `WorkspaceResourceSchemeHandler` is not involved: it serves
  Markdown Preview and PDF export.
- Unsaved text shows on the page's own URL (`loadSimulatedRequest`), 0.4 s after the last change. WebKit
  lets a page read the workspace only after a file has loaded from its URL, so in a new web view the
  saved file loads first, with its scripts off and under a cover. The request's URL must equal the
  current one, fragment included, or WebKit only scrolls. `HTMLPreviewSource.alreadyShows` decides
  what reloads the page: saving, or touching the file, does not.
- Each load is covered by a picture of the page (a new web view by the theme's surface) until the new
  page is at its old scroll position, so nothing flashes or jumps.
- The store's text is not needed: the page shows while the store reads the file, and when the editor
  refuses it (`WorkspaceStore.previewsFromDisk`: over `interactiveTextOpenMaxBytes`, or not UTF-8).
- Monknot's page script (find, scrolling, the user's presses) and its message handler live in the
  content world `Monknot`, which the page cannot see or change; evaluate page functions only there. It
  never changes the document: find draws matches with the CSS Custom Highlight API, and Content Width
  does not apply.
- The web view only ever shows its own document. Links, `target="_blank"`, `window.open` and scripts
  that change the address open through `onMarkdownPreviewLinkRequest`, the route of Markdown
  Preview's links, and only within a second of a press in the page or a choice in its context menu.
  A link to part of an HTML file (`page.html#part`) opens its Preview there
  (`DocumentViewportState.htmlPreviewFragment`, which also keeps a deck's slide across tab switches).
- A page's alert, confirm and prompt, its file inputs and its downloads show sheets. Sound needs a
  press, and camera and microphone are refused.
- The page has its own zoom, apart from the workspace's: `HTMLPageZoom` (`Views/HTMLPageZoom.swift`)
  sets WebKit's `pageZoom` from ⌘+, ⌘− and ⌘0 and counts a pinch's `magnification`, its control floats
  in the corner, and `DocumentViewportState.htmlPreviewZoom` keeps it. `MonknotPageZoomCommand` sends the
  zoom keys to the PDF, image or HTML page shown, and to the workspace from a text editor or the
  terminal (design.md §9.7).
- Each document has its own web view. Leaving the tab or closing the window loads a blank page, so
  scripts, timers and sound end at once, and a page stuck in a script ends with its process.

## Core Domain And Service Boundaries

Prefer putting logic in `MonknotCore` when it can be tested without SwiftUI/AppKit view state.

- Workspace model:
  - `WorkspaceDocument`: document identity, path, relative path, kind, content type metadata, capabilities, and depth.
  - `WorkspacePaneLayout`, `WorkspacePaneFrames`, `MovingValue` and `MotionCurve`: the window's panes as arithmetic (see UI Conventions).
  - `WorkspaceDocumentCapabilities`: explicit preview/edit/search/export/outline capability flags.
  - `WorkspaceTabState`: lightweight tab order, active document ID, pinned state, document snapshots, close behavior, and rename/move ID remapping.
  - `SavedWorkspaceStore`: ordered saved-folder metadata, custom labels, opaque bookmark data, last-active workspace, and legacy recent-workspace migration.
  - `WorkspaceTreeExpansionPersistence`: per-workspace expanded sidebar folder IDs.
  - `WorkspaceDocumentSupport`: UTType-backed classification, conservative extension fallback groups, capability mapping, and relative path helpers. The scan lists every file except hidden ones and those in ignored build folders (`WorkspaceDocumentScanner.defaultIgnoredDirectoryNames`) and packages: a type the system does not know is text, opened and searched through `WorkspaceTextFileGuard` (which refuses a large file from its first bytes when they are not text, and `WorkspaceTextContentCache` remembers that until the file changes); a type it knows as binary, and `ownAppExtensions` (undeclared binary formats, RTF), is `.unsupported`. `isKnownFileExtension` decides what New File and Rename count as an extension, so "Release 1.2", "Release v1.0-beta" and "John.Smith" do not change a note's type. An old saved kind that no longer exists decodes as `.unsupported`.
  - `JupyterNotebookMarkdown`: a notebook's cells and outputs as Markdown for Preview (text, `data:` images, errors; HTML outputs are named, not shown).
  - `SidebarNode`: folder/file tree model for the sidebar.
  - `SidebarSelection` and `SidebarTypeSelect`: the sidebar's multi-item selection over the rows it shows (⇧ ranges from an anchor, ⌘ toggles, arrow-key moves, ⌘A) and type-to-select by name.
- Markdown rendering:
  - `MarkdownRenderService`: builds the HTML shell with theme variables, CSP, base URL, CSS, and renderer JavaScript.
  - `Sources/MonknotCore/Resources/renderer.js`: custom Markdown renderer, document search highlighting, source-jump events, and dynamic appearance updates.
  - `Sources/MonknotCore/Resources/preview.css`: preview styling and print/export styling.
- Search and outline:
  - `WorkspaceSearchService`: searches editable text documents and PDFs, and returns `WorkspaceSearchBatch` (`results`, `skippedLargeFileCount`, what the limits cut off). `search(...)` takes the files in order and returns once; `updates(...)` (`WorkspaceSearchUpdates.swift`), which Find in Workspace uses, searches the files whose text is at hand with a few tasks at once, sends what it has, then adds each PDF when its text is read. Both put results in the workspace's order through one collector, so the last update equals what `search` returns. Text reads go through `WorkspaceTextFileGuard` (size/encoding guard) and `WorkspaceTextContentCache`.
  - `WorkspaceSearchableText`: a text split into lines with a copy in one case and without accents. A byte search in the copy finds the lines that can match and `MonknotTextSearch` (Foundation) decides on those alone, so a search of millions of characters takes a few milliseconds. A line or query with characters that folding does not cover (loose accents, ligatures, "ß", digits of other scripts) is always compared by Foundation; when that list changes, `testSearchableTextFindsWhatFoundationFinds` must still hold for many more random cases than it runs by default.
  - `WorkspaceSearchIndex` (text files, 96 MB) and `WorkspacePDFTextCache` (PDFs, 256 MB, about 100 million characters) keep searchable text in `WorkspaceSearchStore`s, which remove what was used longest ago. Every entry is checked against the file's date and size (`WorkspaceFileVersion`) before use, and `WorkspaceStore` removes changed files as FSEvents reports them. PDF text stays when the workspace changes, because it is slow to read.
  - `WorkspacePDFTextReader`: reads a workspace's PDFs into that cache in the background, smallest file first and 16 pages at a time, each range from a `PDFDocument` of its own, with at most eight at once. `WorkspaceSearchState` starts it when Find in Workspace opens and stops it when it closes. It belongs to the workspace, not to a search: typing never interrupts it, and the pages of a PDF read in part are kept. Once the cache is full it stops, without pushing out this workspace's PDFs; each search then reads the rest for itself and keeps nothing of them.
  - `WorkspaceReplaceService`: case-insensitive workspace-wide find/replace for editable text/markdown files on disk. Skips unsaved (dirty) documents. Supports `limitToDocumentIDs` for scoped replace (`WorkspaceReplaceScope`: all files, all search-result files, or selected search-result file only). `preview(...)` returns a dry-run `WorkspaceReplacePreview` (file list + counts) before Replace All confirmation. Captures `previousTextsByDocumentID` for batch undo. `WorkspaceStore.replaceInWorkspace(find:replacement:scope:searchResultDocumentIDs:)` writes files, refreshes open clean tabs, publishes `workspaceReplaceSummary`, and exposes `undoLastWorkspaceReplace()` (⌘Z) for the last batch.
  - `WorkspaceSearchResultExporter`: tab-separated export of workspace search hits for clipboard copy from `WorkspaceSearchView`.
  - `WorkspaceReadOnlyExportService`: read-only stdio JSON export for workspace document metadata (`list_documents`) and workspace search (`search` with `query`). One-shot CLI via `swift run monknot-export --workspace PATH --json`.
  - `WorkspaceQuickOpenMatcher`: fuzzy path ranking for Quick Open (⌘P).
  - `DailyNotePlanner`: dated `inbox/YYYY-MM-DD.md` paths for Daily Note (⇧⌘N).
  - `MarkdownSymbolQuickOpenMatcher`: heading ranking for Go to Symbol (⇧⌘O).
  - `WikilinkAutocompleteService`: `[[` prefix detection and markdown title suggestions (Tab completes in Source; Preview's `[[` menu uses the same ranking).
  - `WorkspaceContextAssembler`: builds local excerpt chunks for agent-friendly export and terminal workflows, optionally prioritizing Related Notes paths from the active document.
  - `DocumentSplitViewPersistence`: per-document split-view toggle and source-pane ratio persistence keyed by standardized document path hash; remaps stored preferences when documents are renamed or moved on disk.
  - `DocumentSplitViewRatioAccessor`: AppKit bridge that applies persisted split ratios to SwiftUI `HSplitView` and writes divider drags back to `DocumentSplitViewPersistence`.
  - `WorkspaceDocumentSupport.displayName(forRelativePath:)`: shared relative-path display label used by Related Notes and context chips.
  - `HTMLScrollSync`: proportional source-line ↔ scroll-position math for HTML split-view sync scroll.
  - `WorkspaceGitStatusService`: parses `git status --porcelain` for optional sidebar git badges. The app no longer runs git status automatically during workspace open because that background work can compete with early file switching.
  - `RecentDocumentStore`: per-workspace recent document list for the sidebar.
  - `MonknotKeyboardShortcutCatalog`: static shortcut list for the keyboard-shortcuts help overlay.
  - `BetaFeedbackRecorder`: appends local beta feedback to Application Support JSONL (no network).
  - `WorkspaceSearchResult`: normalized result model for text and PDF matches.
  - `MarkdownOutlineParser`: extracts Markdown headings while ignoring fenced code blocks.
  - `MarkdownOutlineItem` and `MarkdownSourceLocation`: outline/source-jump models.
- PDF export options:
  - `MarkdownPDFExportOptions`: page size, margins, theme mode, scale, clamping, and last-used persistence.
- PDF page appearance:
  - `PDFPageAppearance`: Original, Dim or Dark pages in the PDF viewer (`Monknot.pdfPageAppearance`), and `PDFPageColorTransform`, the sRGB matrix the app turns into Core Image filters (Dark's paper and ink are the theme's base colours).
- Document column:
  - `DocumentMeasure`: the comfortable line length shared by Source (`ContentWidthPreference.textColumnWidth`, points) and Preview (`--content-measure`, `em`); the Content Width setting scales it and 100 % removes it. Both modes centre the same width so text starts at the same x (design.md §10.11).

App-layer code should stay in `Sources/Monknot` when it uses SwiftUI state, AppKit, WebKit, PDFKit UI classes, FSEvents, PTYs, window behavior, menus, or user defaults tied directly to UI.

## Important App-Layer Owners

- `WorkspaceStore`: central workspace state machine. It uses generation counters and cancellable tasks to prevent stale async results from overwriting newer state. Preserve this pattern when adding async workspace, document, save, or refresh behavior.
- New files are Markdown: the sidebar's New File suggests `Untitled.md`, and `WorkspaceStore.newFileName` gives a name typed without an extension `.md` (a name with an extension keeps it).
- `WorkspaceLibraryStore`: app-wide observable owner for saved workspace order, labels, bookmark resolution, and reversible removal. Saved workspaces are folder references, not on-disk manifests.
- Tab state is owned by `ContentView`, but `WorkspaceStore` remains the source of truth for the active document text, dirty buffers, save state, external refresh, and file operations. Do not create per-tab editor state or per-tab preview instances.
- `WorkspaceStore` publishes document-ID remap events for rename/cut-paste operations so inactive tabs can survive path changes; each event also names the moved item, so the sidebar's open folders, Recents and a pending Copy or Cut follow it.
- Every window's `WorkspaceStore` registers in a weak table, so a Paste in one window can finish a Cut made in another (moving the item, or refusing while that window has unsaved changes the move would touch).
- `WorkspaceStore` records every sidebar move, rename, copy and Move to Trash (drag, Option-drag, Cut + Paste, Duplicate, a drop's moves as one step, ⌘⌫) in `WorkspaceFileOperationHistory` (`Stores/WorkspaceFileOperationHistory.swift`) for Edit › Undo/Redo (`undoFileOperation()` / `redoFileOperation()`, named by `fileOperationUndo`). A move keeps the revisions of the notes whose links it rewrote, so undo writes the old text back with conditional writes and redo writes the new; `WorkspaceFileOperationDisk` checks the disk still matches before each step, never overwrites, and puts back a partly made operation. Undo runs as a generation-counted workspace operation like the move itself, publishes one remap event for every item it moves, and `fileOperationLanding` for the sidebar's landing tint. The stacks are bounded (50 operations, 16 MB of rewritten text; an operation over that clears the history rather than being skipped) and cleared when the workspace changes. Undo and redo refuse, keeping the operation, while an unsaved note links to what they move; an undo of a copy refuses once the copy changed (`WorkspaceItemFingerprint`). Undoing Move to Trash moves each item back from where `moveItemToTrash` reported the Trash keeps it, only to a name still free. A workspace Replace's undo ends once a move, rename or trash touches one of its notes, and ⌘Z never runs it past a newer file operation; it writes a note back only while the note still holds the replaced text (`WorkspaceReplaceUndoSnapshot`), and waits while one of its notes has unsaved changes. Saves and file operations never overlap (`ensureNotBusy` refuses while a save runs, and a save refuses while an operation runs, each saying to try again), and nothing new or moved may take the name of a removed note whose unsaved text is still open (`keptUnsavedDocument`). `monknotUndoCommandDestination` routes ⌘Z to them from any focus but text, the terminal or a document view. The Edit menu's focus checks read the key window through `MonknotKeyFocus.window`, which a test may point at its own window (and must restore), since a test process cannot always become the active app (`UndoKeyRoutingTests`); `ContentView`'s focus moves fall back to it after the main window (`responderWindow`).
- `WorkspaceStore` tracks open document IDs so dirty open documents removed externally are not silently pruned before the UI can surface the conflict.
- `WorkspaceFileWatcher`: wraps macOS FSEvents and reports changed paths, modification-only paths, and full-rescan requirements back to `WorkspaceStore`. Modification-only events can refresh the active document without a full workspace scan.
- `ThemeSettingsStore`: persists selected light/dark theme IDs and sanitized per-theme customizations in `UserDefaults`.
- `MarkdownOutlineStore`: debounces outline parsing off the main actor.
- `WorkspaceSearchState`: debounces workspace search (30 ms), runs it off the main actor and shows its updates, at most every 100 ms. It keeps the previous results until the new search has some (`showsPreviousResults`), the selection on its result while others arrive, and the reading of PDFs going while the panel is open.
- `TerminalSessionCollectionStore`: owns the terminal tab collection, active terminal selection, and per-terminal create/switch/kill/restart actions.
- `TerminalSessionStore`: owns one terminal's transcript, working directory, lifecycle, resize, and PTY interaction.
- `TerminalPTYSession`: low-level `/bin/zsh` PTY process management using `forkpty`, dispatch read sources, and wait handling.
- `MarkdownPDFExportService`: uses an offscreen `WKWebView`, `WKPDFConfiguration`, and `PDFKit.PDFDocument` to export paginated PDFs.
- Writing assistance: `EditorFlowPipeline` (`Support/EditorFlowPipeline.swift`) runs it once for both editors: request tokens, tasks and deadlines, the checker → candidates → validation chain, the model's repairs and completions, and the protected-range scan. `MarkdownTextEditor.Coordinator` (Source) and `MarkdownPreviewFlowCoordinator` (Preview) host it through `EditorFlowPipelineHost`: each supplies its text, selection, revision, what holds Flow back (`EditorFlowHold`) and how a fix or completion is shown, and records how each attempt ended (Source in its diagnostics and AppKit's inline predictions; Preview records nothing). Repair decisions come from `EditorFlowRepairPolicy` (`Support/EditorFlowRepairPolicy.swift`) and `EditorFlowAIRepairValidator`, timings and cooldowns from `EditorFlowTiming` / `EditorFlowModelCooldown` in the same file, and when anything runs from `EditorFlowTypingCadence` there: the median gap between the user's recent keys sets the check pause (1.25×, 0.1–0.3 s), the model pause (1.5×, 0.14–0.4 s) and the fix pause before a fix applies or shows (2.5×, 0.3–0.6 s); tests replace each through `EditorFlowPipeline.Configuration` (`checkDelayNanoseconds`, `proseCompletionDelayNanoseconds`, `sentenceRepairDelayNanoseconds`, `fixDelayNanoseconds`). Apple's checker answers in about 2 ms; the on-device model takes about 0.35 s a request and answers one request at a time for the whole system. So the pipeline asks for a completion alongside the model's repair at a sentence end and holds it until the repair leaves the sentence as it is (`readyProseCompletion`), shows the rest of a completion at once after ⇥ takes a word (`showProseRemainder`), asks for the next completion at once after one is taken whole (`noteCompletionTaken`), and while a completion shows asks for the one that would follow it (`prefetchFollowingCompletion`). `Services/FlowModelSessions.swift` holds what makes the model answer sooner: `FlowProseCompletionCache` (a completion comes back for the same text, or the rest of it after the user typed its start; a context answered with nothing is not asked again), `FlowSentenceRepairAnswers` (one answer per sentence), `FlowProseCompletionStream` (a streamed completion stops once all Flow can show is written), and `FlowPrewarmedSession` with `FlowModelActivity` (one prewarmed single-use session, made only after the model has been idle 5 s, since a prewarm takes a turn on the model). Every answer streams, a cancelled stream is checked with `Task.checkCancellation()` (it ends without throwing), completions use greedy sampling, and repairs use Apple's guardrails for text transformations. How a fix is chosen (design.md §10.10): for each misspelled word the pipeline asks Apple's checker for its guesses and for the word AppKit's autocorrection would choose (`EditorFlowCheckingClient.requestCorrection`, `correction(forWordRange:)`, off the main thread), which comes first (`EditorFlowRepairPolicy.spellingResolution`; a capitalized word past a sentence's start is a name and is left alone). The system client drops misspellings the writer's own variant of the language spells that way (`keepingWordsOfThePreferredVariant`: the checker identifies "en" and spells it American even for a British English writer) and autocorrects in that variant. With on-device writing assistance on, a fix that waits for review goes to the model first: `FlowSentenceRepairPrompt` gives it the checker's flags and suggestions as notes (`FlowSentenceRepairHint`) and four worked examples, `EditorFlowModelEditFilter` (`Support/EditorSentenceRepairPolicy.swift`) keeps only its edits to single words and refuses an answer that rewrites a phrase or keeps none (the model counts as failing for that sentence), `preferringModelChoice` shows Apple's review with the model's choice first when it chose among Apple's alternatives, nothing shows when the model keeps the sentence as it is, and only the fixes Apple would apply by itself show when the model gives nothing usable or takes longer than `modelChoiceTimeoutNanoseconds` (1.5 s). Without the model, a sentence with several misspelled words gets fixes only for the words whose one guess is autocorrection's choice. The filter's rules and the prompt were tuned on public error corpora (GitHub Typo Corpus, BEA-2019 W&I+LOCNESS, JFLEG, Holbrook, Wikipedia's common misspellings) with `FlowAccuracyEvaluationTests` and `FlowPromptExperimentTests`; measure a change there the same way, on a held-out split, before relying on it. Completions read the note, not only the paragraph: `EditorFlowProseContextPlanner.context(in:selectedRange:protectedRanges:documentName:)` adds a `FlowCompletionDocument` (the first `#` heading or the file name as title, the section heading above the caret, up to 1,200 characters of earlier text; a line inside the protected ranges, code, front matter or HTML, is neither prose nor a heading, and it reads at most 16 KB at each end of the note, so a long note costs what a short one does), `FlowProseCompletionRequest` carries it, `FlowProseCompletionPrompt` lays it out as labelled lines, and `FlowProseCompletionCache` keys on it. Change a decision there and the async flow in the pipeline, not in one editor. Source draws a fix or completion over a copy of the paragraphs it touches (`makeFlowOverlay(covering:)`), aligned to the editor's own layout, never over a copy of the whole note.

## Platform API Usage

Use Apple-native APIs where they fit the feature:

- PDF viewing: `PDFPreviewView` renders PDFs in-app with PDFKit, including annotation/search state. Generic Quick Look preview remains disabled for file-switching performance.
- PDF page appearance (the PDF bar's pop-up beside zoom, View › PDF Pages, Settings › Appearance; the bar's menu previews the row it highlights through `PDFPreviewView`'s `previewedPageAppearance`): only what the screen composites changes. `AnnotatingPDFView.pageAppearanceFilters` shows the filters through `PDFPageAppearanceLens`, a view right above PDFKit's clip view (under its scroll bars) whose layer's background filters change what is composited behind it, at the screen's resolution, and puts them on a text box being edited, which sits above the lens; a scroll view never resizes a view added to it and puts it in front of the scroll bars, so the lens follows the scroll view's frame itself and the scroll bars' layers are raised above it; `PDFNavigatorView.applyPageAppearance` puts them on the collection view holding the thumbnails. Never put filters on PDFKit's own views: its pages draw at 1×, so a filter that renders them first blurs them on a 2× screen. The lens filters the canvas too, so the canvas is painted in the colour the transform shows as the theme's (`PDFPageColorTransform.preimage`). Never draw it into a page: PDFKit draws pages the same way to save them, so it would be written into the file. Images show as they are.
- Image viewing and markup: images reuse `PDFPreviewView` through a `PDFPage` subclass (`ImageMarkupPage`) that draws the decoded `CGImage`; `PDFPage(image:)` is not used because PDFKit recompresses the pixels. Decoding, orientation, DPI and saving go through ImageIO (`CGImageSource` / `CGImageDestination`). Unsaved markup travels as a small annotations-only PDF; never serialize the image into it on each edit. `WorkspaceDocumentKind.opensInPDFViewer` covers both kinds in the store and commands.
- PDF text extraction for workspace search: `PDFDocument` in `WorkspacePDFSource` (`WorkspacePDFTextCache.swift`); keep this out of the file-selection/render hot path. Never read one `PDFDocument` from two threads: give each its own.
- Find in a PDF (⌘F): `PDFDocument.findString` for a short document. A longer one goes through `PDFIncrementalFind` (`beginFindString`, a few pages at a time on the main thread), since the first search has PDFKit read the text of every page.
- Find in Source: `MarkdownTextEditor.Coordinator` supplies the fill of each match as its layout manager draws it (`layoutManager(_:shouldUseTemporaryAttributes:…)`). Never add a temporary attribute for each match: in a long note that takes seconds.
- Markdown preview/export rendering: `WKWebView`; the HTML shell comes from `MarkdownRenderService`.
- HTML files: `WKWebView.loadFileURL(_:allowingReadAccessTo:)` and `loadSimulatedRequest(_:responseHTML:)` in `HTMLPreviewView`. Relevant docs: https://developer.apple.com/documentation/webkit/wkwebview/loadfileurl(_:allowingreadaccessto:) and https://developer.apple.com/documentation/webkit/wkcontentworld.
- PDF export: `WKWebView.createPDF(configuration:)` plus `PDFKit.PDFDocument` pagination.
- Video and audio playback: `MediaPlayerView` hosts AVKit's `AVPlayerView` (`MediaPlayerNSView`). Media files are listed by extension only (`WorkspaceDocumentSupport.mediaExtensions`, formats AVFoundation plays; AVI, which it seldom plays, is listed as `.unsupported` and opens in its own app) and are never read during scanning or search. The player is created only while a media document is the visible tab, never autoplays, and is paused and released when the tab is switched or closed or the window closes. Missing or unplayable files show Monknot's empty state with a warning glyph, as a damaged PDF or image does. Space plays and pauses while the player has focus.
- Generic native previews: disabled. Raster images and video/audio are workspace documents opened on demand in their own viewers, never decoded during scanning or search; Office, archive and other binary files are listed as `.unsupported` documents that are never read and open in their own app; do not route them into Quick Look without an explicit performance decision.
- File type detection: `UniformTypeIdentifiers.UTType` in `WorkspaceDocumentSupport`, with extension fallbacks for formats UTType may not classify consistently.
- Text editing: `NSTextView` through `MarkdownTextEditor`, used for Markdown source and generic editable text/source/data files. Interactive editor opens are capped by `WorkspaceStore.interactiveTextOpenMaxBytes` so very large text files do not block file switching; search/export services can still use their own guarded limits. `WorkspaceTextFileGuard` rejects files that are not UTF-8 or that hold NUL bytes (binary data under a text name): the editor shows the reason instead of the bytes, and search and replace skip the file.
- File watching: FSEvents in `WorkspaceFileWatcher`.
- Saved folder access: `WorkspaceLibraryStore` creates and resolves Foundation security-scoped bookmarks; `WorkspaceStore` owns only the active access scope. Relevant docs: https://developer.apple.com/documentation/foundation/nsurl/bookmarkcreationoptions/withsecurityscope and https://developer.apple.com/documentation/foundation/url/init%28resolvingbookmarkdata%3Aoptions%3Arelativeto%3Abookmarkdataisstale%3A%29-3ic6f.
- File/folder open panels, reveal in Finder, and pasteboard interactions: AppKit in the app layer.
- Terminal: Darwin PTY APIs in `TerminalPTYSession`.

Terminal lifecycle notes:

- Multi-terminal UI is explicit: `TerminalSessionCollectionStore` owns tab metadata and one `TerminalSessionStore` per terminal. Each session owns one `TerminalWebController` (a `WKWebView` running xterm.js) for its lifetime, so an inactive tab or a hidden drawer keeps its screen and scrollback; `TerminalWebView` only hosts the active session's view. Session output is kept in a bounded `TerminalOutputLog` (2 MB) for replay after a web process crash.
- Hiding the terminal drawer does not kill sessions. Terminal tabs use a single VS Code-style destructive action: killing a terminal stops its PTY if needed and removes that one session/tab.
- New terminals start in the active document directory when possible, then the workspace directory, then the user's home directory. Existing running terminals keep their original working directory.
- `TerminalPTYSession` follows Apple's Dispatch source guidance: a read source owns its file descriptor while active, and the cancellation handler closes it after the source releases the descriptor. Relevant docs: https://developer.apple.com/documentation/dispatch/dispatch_source_cancel and https://developer.apple.com/documentation/dispatch/dispatchsource/makereadsource%28filedescriptor%3Aqueue%3A%29.
- `TerminalWebController` removes its WebKit script message handlers when its session stops (kill or quit), not when the view is dismantled. Relevant docs: https://developer.apple.com/documentation/webkit/wkscriptmessagehandler.

Before adding custom parsing, indexing, PDF handling, file watching, or rendering code, check whether Foundation, AppKit, PDFKit, WebKit, CoreServices, or UniformTypeIdentifiers already provides the behavior.


## State And Concurrency Conventions

- Keep UI state owners on `@MainActor`.
- Run file scanning, searching, outline parsing, loading, saving, and rendering preparation off the main actor when work can block.
- Use task cancellation and generation tokens for debounced or replaceable work.
- Do not let stale async completions update `@Published` state.
- Update `WorkspaceStore` rather than duplicating workspace/document state in views.
- Keep save/dirty state transitions centralized in `WorkspaceStore`.
- Preserve security-scoped access behavior when changing workspace open/restore logic.
- Use `WorkspaceDocument.id` as the canonical document identifier; it is the standardized file path.

## Implementation Quality And Performance

- Consider performance, memory, CPU usage, and lifecycle cleanup as part of every feature implementation, not as a separate cleanup pass.
- Avoid designs that introduce retain cycles, orphaned processes, leaked file descriptors, unbounded buffers, unnecessary background work, repeated expensive recomputation, or main-thread blocking.
- Bound memory growth for transcripts, search results, cached previews, and other accumulative state.
- Prefer simple, platform-aligned implementations over custom machinery when native APIs already handle the behavior.
- If a feature creates long-lived tasks, watchers, WebViews, PDF views, PTYs, timers, dispatch sources, or observers, define and verify its teardown path.
- Do not accept an implementation as complete if it works functionally but introduces high CPU usage, memory leaks, poor async patterns, or brittle architecture.

## UI Conventions

- `design.md` is the authoritative design-language and interface-metrics guide. Before any UI work,
  read its opening sections (how to use it, the bar, the workflow, the generic patterns that do not
  belong) and the sections its table names for what you are touching; verify the rendered app the
  way its workflow says (light and dark, zoom 0.8 and 2.0, frame-by-frame for motion), and update it
  in the same change when a rule changes.
- The outline rail and its panel live in `MarkdownOutlineRail.swift` (design.md §10.5): a bounded
  column of marks that never scrolls, and a panel on the context menu's surface that opens after the
  pointer stays on the rail, is at most 380 tall and keeps its highlighted heading in view
  (`MarkdownOutlinePeek` decides when it shows and what is highlighted). Keep its features: hover to
  peek, click to jump, the current section following the scroll, Full Keyboard Access on the marks.

- Main layout is `WorkspaceSplitView` (`Support/WorkspaceSplitView.swift`). `WorkspacePaneLayout`
  (MonknotCore) is its arithmetic: which panes a window width has room for and how wide they are.
  `WorkspacePanes`, owned by `ContentView`, opens, closes and sizes panes and publishes `presentation`
  once they come to rest; `WorkspacePaneContainerView` places the sidebar, the document's card, the
  terminal's card and the dividers, and moves them on one display-link clock. A movement or a drag
  never evaluates `ContentView`: keep it so. Widths are saved at zoom 1 (`WorkspacePaneWidthStore`)
  when a drag ends.
- Views read preferences with `@StoredPreference`, not `@AppStorage`, which re-evaluates its view on
  every write to the defaults because it cannot observe a key with a dot. Hosted AppKit views conform
  to `FillingViewRepresentable`, which answers SwiftUI's size question; without an answer SwiftUI
  solves the view's constraints in every layout pass.
- The window is one chrome tone (`AppTheme.chromeSurfaceColor`): titlebar, sidebar and the gaps.
  The document and terminal sit on rounded cards (`WorkspaceCardView`, styled by
  `WorkspaceCardStyle`) with 6pt gaps between them and to the window's edges (design.md §10.0). The titlebar's edges sit on the columns below them: the traffic lights start on
  the sidebar's glyph column and the last control ends over the terminal bar's buttons
  (`MonknotMetrics.titlebarLeadingInset` / `titlebarTrailingInset`, design.md §10.1). AppKit resets the
  traffic lights whenever it lays the titlebar out; `WindowChromeConfigurator` puts them back in the
  same pass. Controls are fills, never outlines; selection is the neutral
  `chromeSelectedFillColor`; the active tab on the chrome and a selected segment are the one chip
  (`chipFillColor`, `chipRingColor`, `chipShadowColor`). The ink ladder is derived per theme
  (`AppTheme.labelInkOpacity` / `glyphInkOpacity`, scaled by the theme's contrast) and shared with the
  Preview editor's `--mk-ink2/3/4`. Build chrome from the shared components in
  `Sources/Monknot/Support/Design`, never a local copy: `MonknotIconButton` (28/17 in bars, 22/13 in
  rows and fields) and `MonknotMenuButton`, `MonknotTab` (files and terminal sessions),
  `MonknotBar` (every 40 pt bar below the titlebar; the `.list` inset for a header over a list) and
  `MonknotBanner` (the file-changed banner and the PDF markup hint), `MonknotChip` (the active tab and
  the selected segment), `MonknotSegmentedControl`, `MonknotPopUpButton`,
  `View.monknotField`, `MonknotStepper`, `MonknotSlider`, `MonknotColorWell`, `MonknotListRowLabel`
  with `MonknotListRowButtonStyle` (sidebar and its header, Recents, Find in Workspace's results,
  Links, Settings' sections), `MonknotMenuRowLabel` with
  `MonknotMenuRowButtonStyle` (popovers and overlays), `View.monknotPopover` (every popover, on
  `MonknotPopoverController`'s floating surface), `MonknotMonogram` (a workspace's
  initial), `MonknotDocumentGlyph` (a file's glyph with its
  save state), and `MonknotTypography`'s three styles (label 13/400, title 13/600, secondary 12/400).
  Every component, Settings' included, takes `zoomScale`. `danger` comes from `dangerColor` /
  `dangerSoftFillColor`, never `semanticColors.diffRemoved`.
  Panel toggles never take an on state. A control's state change animates only its colour or
  opacity (`monknotStateStyle`, `monknotStateOpacity` in `MonknotMotion.swift`), a list or menu row's
  not at all; a control never takes
  `.animation(_:value:)`, which also slides a frame that moves in the same update
  (`MonknotMotionContractTests`). The sidebar's tree keeps its thumb in its gutter
  (`MonknotChromeScrollView`), so it never takes width from the rows, and the rows fade where the list
  runs on past its edges (`EdgeFade`). A row's name (`MonknotRowName`) is cut
  at its end only, so a resize never moves or replaces its letters. Every scroll bar except an HTML file's own page (which keeps WebKit's) is `MonknotScrollbarStyle`'s thumb; Preview draws it with `html.mk-legacy-scrollbars`
  (CSS the shell gets from `MarkdownRenderService`, built from `ScrollThumbGeometry`, which
  `MonknotScrollbarStyle` takes its numbers from too) when the system shows scroll bars always, a class `MarkdownRenderService` puts on
  the shell's root (`legacyScrollbars`) so WebKit's own bar never paints first. During a
  pane movement the document is laid out live on every frame, and the container posts
  `WorkspacePaneTransition` notifications (`WorkspacePaneTransition.swift`: will begin, did start, did
  end) with the card's start and end frames. A web view cannot follow a moving edge, so
  `PaneTransitionWebView` (Preview's `MarkdownEditorWebView`, the HTML preview) keeps its size through
  `WebViewPaneTransitionHold`: an HTML file's page rides the card at the wider of its two widths, and
  Preview's is held over the card's old and new areas and lays out in the part the card shows (`--mk-pane-left/right` in preview.css, set each frame by renderer.js
  `monknotPaneTransition`). A page that has to take its place first holds the start back with the
  transition's `preparation`, for a tenth of a second at most. Both modes keep the line at the top of
  the window in place across width changes (renderer.js's reading anchor, `MarkdownNSTextView`'s,
  which also undoes AppKit's scroll to the insertion point at the end of a live resize). WebKit runs
  no animations in a test process, so Preview's reflow is seen only in the app.
- Context menus in the chrome are Monknot's own (design.md §5.8): views declare a SwiftUI
  `.contextMenu` built from `MonknotMenuCommand` buttons (`MonknotMenuCommandButton`), and
  `MonknotContextMenuController` (`Support/Design/MonknotContextMenu.swift`, installed at launch)
  takes the right-click, asks the hit SwiftUI host for that menu as AppKit would, and draws its rows
  on a non-key floating panel. Each window reports its theme and zoom with
  `MonknotContextMenuAppearance`. Text views, web views, PDFs and the player keep the system's menu.
  A control's menu is the same menu, opened below it by `MonknotMenuPresenter` through
  `MonknotContextMenuController.presentMenu`: the PDF bar's More (`MonknotMenuButton`) and every
  `MonknotPopUpButton`'s values (the current one checked with `MonknotMenuRowCheck`, a colour's
  `MonknotColorSwatch` or a tool's glyph in the glyph column, past 380 tall scrolling under the
  chrome thumb). Never show a system `NSMenu` from a chrome control.
- Popovers in the chrome are Monknot's own too (design.md §5.9): a control attaches
  `View.monknotPopover(isPresented:label:contentKind:listRows:theme:zoomScale:content:)`
  (`Support/Design/MonknotPopover.swift`) and holds its open state while the binding is true.
  `MonknotPopoverController` shows one at a time, on the context menu's surface, in a
  `MonknotPopoverPanel`: a child panel that becomes key (its controls take focus) but never main (the
  window keeps its active chrome). It places the surface with `MonknotPopoverPlacement`, follows the
  content's size, closes on a click outside (which does nothing else), Esc, scrolling outside, the
  window moving, resizing or closing, another window or app, the menu bar and the control going away,
  sends a ⌘ shortcut on to the window, and gives focus back to what had it. The workspace switcher
  (`.list`), the PDF bar's markup colours (`.strip`, `Views/PDFMarkupStyle.swift`) and Text Style
  (`.form`) use it; no `NSPopover` or
  SwiftUI `.popover` remains in the chrome. While a popover is open the context-menu controller
  steps aside. A list passes `listRows`; its event monitor then gives the list a context menu's keys
  (↑ ↓ ⌃P ⌃N, Home/End, typing, ↩/Space, ⌫ for a row's `remove`) without Full Keyboard Access, while
  Tab and a form's keys stay with the focused control. `MonknotPopoverListModel`, in the content's
  environment, owns the list's one highlight: rows report the pointer
  (`monknotPopoverListHover`) and keyboard focus to it and draw it with
  `MonknotMenuRowButtonStyle(isHighlighted:)`.
- Glyphs are Monknot's own (design.md §8), never SF Symbols. `MonknotIcon` (MonknotCore) names each for
  what it means, `MonknotIconArtwork` draws it as SVG path data on a 20 × 20 grid (a line, a wash, at
  most one solid detail; `SVGPathData` reads it), and `MonknotIconRenderer` renders it as a template
  image for the chrome, the PDF tools' cursors and Preview's page. Show one with `MonknotGlyph` at a
  `MonknotGlyphSize`, or with `MonknotRowGlyph` beside a label; the line is 1.25 pt at every size. Views
  pass `icon: MonknotIcon`. To add one, name it, draw it on the keylines and look at it at 18 pt beside
  its neighbours (§8.10).
- A file's glyph is `WorkspaceFileGlyph`, from its kind and name (§8.7), in its kind's colour
  (`MonknotIcon.fileColor`, `AppTheme.fileColorHex`, §1.5): seven hues of one lightness and strength,
  derived per theme. Notes, plain text and files that open elsewhere stay in ink, and nothing but a file
  takes one of these colours. `WorkspaceFileGlyphTests` checks them on every theme. Every
  menu draws one instant highlight for the pointer and the keys (`MonknotMenuRowButtonStyle`,
  `MonknotCommandOverlayResults(hover:)`, design.md §5.6).
- Moving files in the sidebar is `SidebarDragSession` (`Views/SidebarDrag.swift`) driven by the rows'
  drag gesture in `SidebarView`: the floating copy, Option, Esc, spring-loading, auto-scroll, the
  `accsoft` target region and landing tint, and the hand-off to a system file drag once the pointer
  leaves the sidebar (design.md §10.4, Moving files).
- Sidebar-specific state and tree presentation live in `SidebarView`. Its tree builds only the rows in
  view (`SidebarTreeRows`, `SidebarTreeViewport`), placed by `SidebarRowLayout`: SwiftUI builds every row
  of a lazy stack inside an AppKit scroll view.
- Detail/editor state lives in `EditorPaneView`.
- File tabs are rendered by `DocumentTabBar` under `TopNavigationBar`. Keep tabs lightweight: labels, pinned state, close/pin actions, and save indicators only. Inactive tabs must remain metadata only; do not create per-tab editor/preview runtimes. When split view is active for markdown/HTML documents, `TopNavigationBar` shows an active split indicator (click to turn off; ⌘\\ also toggles).
- App menu commands flow through `MonknotCommandActions` and `FocusedValues`. Quick Open uses ⌘P; Export PDF is menu-only.
- Markdown preview behavior belongs in `MarkdownPreviewView` and `renderer.js`, not scattered across unrelated views.
- PDF and image viewing behavior belongs in `PDFPreviewView`; image decoding and saving belong in `ImageMarkupDocument`.
- HTML file behavior belongs in `HTMLPreviewView`. Do not restyle the page or add a policy of Monknot's own to WebKit's.
- Video and audio playback belongs in `MediaPlayerView`. Keep one player per visible media tab; inactive tabs must not hold an `AVPlayer`.
- Generic preview-only behavior is intentionally disabled; files Monknot does not show (`.unsupported`) are listed but must not mount preview runtimes.
- Route behavior by `WorkspaceDocument.capabilities` when possible. Keep `WorkspaceDocumentKind` coarse; do not add one enum case per file extension.
- Theme colors should flow through `AppTheme` and `Color+Theme.swift`.
- User-facing persisted UI preferences generally use `@AppStorage` keys prefixed with `Monknot.`.

## Manual Build Script Warning

`script/build_and_run.sh` does not discover Swift files automatically. It contains explicit `CORE_SOURCES` and `APP_SOURCES` arrays.

When adding, moving, or deleting Swift files that must be included in the manually built app, update this script as well as `Package.swift` if needed.

The script also manually copies these runtime resources into the app bundle:

- `Sources/MonknotCore/Resources/preview.css`
- `Sources/MonknotCore/Resources/renderer.js`
- `Sources/MonknotCore/Resources/editor.css`
- `Sources/MonknotCore/Resources/editor.js`
- `Sources/Monknot/Resources/xterm.css`
- `Sources/Monknot/Resources/xterm.js`
- `Sources/Monknot/Resources/xterm-addon-fit.js`
- `Sources/Monknot/Resources/xterm-addon-search.js`
- `LICENSE`
- `THIRD_PARTY_NOTICES.md`
- `ThirdPartyLicenses/xterm-MIT.txt`
- `ThirdPartyLicenses/xterm-addon-fit-MIT.txt`
- `ThirdPartyLicenses/xterm-addon-search-MIT.txt`
- `ThirdPartyLicenses/sparkle-MIT.txt`
- Verified theme MIT texts listed by `THEME_LICENSE_FILES` in
  `script/build_and_run.sh`

When adding a Swift source file to the app or core target, update `script/build_and_run.sh`. The declared XCTest suite includes a build-script sync check, but the local SwiftPM command may be blocked until the current CommandLineTools issue is fixed.

## Testing

The full app target requires Xcode 26 or newer because
`WindowChromeSupport.swift` conditionally references `NSGlassEffectView`.
GitHub Actions pins Xcode 26.3 on its arm64 macOS runner. This build
SDK requirement is separate from the macOS 14.0 deployment target, which the
release scripts and artifact verifier enforce.

Primary command:

```sh
script/test_suite.sh
swift run MonknotSmokeTests
swift run MonknotStoreSmokeTests
swift run monknot-export --help
swift run monknot-capture --help
```

The tests run one at a time. CI runs them as three shards on three machines at once
(`script/test_suite.sh editor|workspace|app`), and a run that prints nothing for 300 seconds is
stopped with the test process's stacks. `Tests/README.md` describes the shards, the shared fixtures
and how to write a test that does not depend on the machine it runs on. Do not enable parallel
testing.

If SwiftPM fails before test compilation with a CommandLineTools module-map issue (`SwiftBridging` redefinition and Foundation/CoreServices module build failures), record the exact output and use the manual build/smoke verification paths below until the toolchain is repaired.

The suites by area (`MonknotTests` without a UI, `MonknotAppTests` in real windows):

- Files on disk: `WorkspaceFileOperationsTests`, `FileOperationsScenarioTests` and
  `WorkspaceFileOperationUndoTests` run every file operation and its undo on real stores and check
  the disk. `UnsavedChangesIntegrityTests`, `WorkspaceStore*Tests`, `ExternalDocument*Tests` and
  `Conditional*WriterTests` guard saving, conflicts and changes made outside the app.
- Sidebar: `SidebarContextMenuTests`, `SidebarMultipleSelectionTests`, `SidebarDragTests`,
  `SidebarInteractionTests` and `SidebarDocumentFocusTests` click and type in the real sidebar;
  `SidebarSelectionTests` and `WorkspaceScanResultPatcherTests` check its model.
- Preview: `MarkdownEditorCoreJavaScriptTests` checks the editor's source patches in JavaScriptCore
  (its scenarios, and random edits whose incremental parse must equal a full parse).
  `MarkdownVisualEditorTests`, `MarkdownEditorMenuTests` and `MarkdownPreviewPageTests` type and
  click in real WebKit. `MarkdownRendererJavaScriptTests` covers what Markdown renders to.
- Writing assistance: `FlowProtectedRangeTests` (what is never checked), `EditorFlowPipelineTests`,
  `EditorFlowRepairPolicyTests` and `EditorFlowModelEditFilterTests` (what is offered, and when)
  need no editor. `SentenceRepairCoordinatorTests`, `ProseCompletionEditorTests` and
  `FlowPresentationTests` run in Source, `MarkdownPreviewFlowTests` in Preview.
- Viewers: `DocumentViewerRoutingTests` opens a generated file of every type. `PDF*Tests`,
  `ImageMarkupDocumentTests` and `HTMLPreviewTests` cover their viewers; the HTML suite's
  workspaces are in Caches, because WebKit lets every page read the temporary folder.
- Search: `WorkspaceTextSearchServiceTests`, `WorkspacePDFSearchServiceTests`,
  `WorkspaceSearchUpdatesTests` and the cache suites in the core, `WorkspaceSearchStreamingTests`
  for the panel.
- Window and controls: `WorkspacePaneLayoutTests` and `WorkspacePanesTests` (the panes and every
  frame of their movements), `WindowChromeInteractionTests`, `DocumentTabBarLayoutTests`,
  `MonknotContextMenuTests`, `MonknotPopUpMenuTests`, `MonknotPopoverTests`, `MonknotControlTests`
  and `MonknotIconSetTests`. `MonknotMotionContractTests` keeps `.animation(_:value:)` out of the
  app. `UndoKeyRoutingTests` presses ⌘Z in the whole window.
- Terminal: `TerminalPTYSessionTests` runs real shells and `TerminalWebViewLifecycleTests` a real
  terminal page.
- Repository: `RepositoryContractTests` checks the manual build's file lists, signing, the release
  workflow's permissions and secrets, signed updates, licences and the export CLI.

Some tests run only when an environment variable asks for them:

- Pictures for a design review. Each variable names the folder to write to:
  `MONKNOT_UI_TOUR_DIR` (the whole window in many states; `MONKNOT_UI_TOUR_ONLY` picks stops by name
  (`a|b`), `MONKNOT_UI_TOUR_ZOOM` sets the zoom and `MONKNOT_UI_TOUR_RAW` also keeps the window
  server's own image, with WebKit's scroll bars), `MONKNOT_UI_TRANSITION_DIR` (a side pane's
  movement every few milliseconds; `MONKNOT_UI_TRANSITION_PANE=terminal|fullscreen|folder`, `_COLD`,
  `_SOURCE`, `_TERMINAL`, `_FILE` and `_LIKE_APP` vary it, and Preview's reflow does not show because
  pages in a test process count as hidden), `MONKNOT_EDITOR_SNAPSHOT_DIR` (with
  `MONKNOT_EDITOR_SNAPSHOT_ZOOM`),
  `MONKNOT_OUTLINE_SNAPSHOT_DIR`, `MONKNOT_CONTEXT_MENU_SNAPSHOT_DIR`,
  `MONKNOT_POPUP_MENU_SNAPSHOT_DIR`, `MONKNOT_POPOVER_SNAPSHOT_DIR`,
  `MONKNOT_SIDEBAR_SELECTION_SNAPSHOT_DIR`, `MONKNOT_SIDEBAR_DRAG_SNAPSHOT_DIR` and
  `MONKNOT_PDF_PAGE_APPEARANCE_SNAPSHOT_DIR`.
- The README's pictures (`MONKNOT_README_SHOTS_DIR`) and the website's, with the
  writing-assistance demo (`MONKNOT_WEBSITE_SHOTS_DIR`; website/README.md lists the steps).
  `ContentView.InitialLayout` sets the side panes such a window starts with and an overlay it opens
  once its document shows.
- The accuracy of writing assistance on real sentences: `FlowAccuracyEvaluationTests`
  (`MONKNOT_FLOW_EVAL_CORPUS`, `MONKNOT_FLOW_EVAL_REPORT`, and `MONKNOT_FLOW_EVAL_MODEL=1` for the
  real on-device model), `FlowPromptExperimentTests` (`MONKNOT_FLOW_PROMPT_*`,
  `MONKNOT_FLOW_FILTER_*`) and `FlowCompletionContextExperimentTests` (`MONKNOT_COMPLETION_*`). A
  corpus is JSON Lines of `{"id", "dataset", "kind", "category", "source", "references"}`. The
  corpora come from public datasets with their own licences and stay out of the repository.
  `MONKNOT_RUN_FLOW_E2E=1` types sentences with mistakes into Preview at a person's pace with the
  real checker, model and pauses (pictures with `MONKNOT_FLOW_E2E_SNAPSHOT_DIR`).
- Search times on a release build: `SearchBenchmarkTests`, with
  `MONKNOT_SEARCH_BENCHMARK_WORKSPACE` set to a folder and `MONKNOT_SEARCH_BENCHMARK_WORDS` to a
  rare and a common word in it.
- More random edits for the Preview editor's parser: `MONKNOT_EDITOR_FUZZ_RUNS`.

Manual Core smoke verification used in this repo when SwiftPM is blocked:

```sh
script/build_and_run.sh --verify
swiftc -vfsoverlay .build/manual/swift-vfs-overlay.yaml -I .build/manual -L .build/manual -lMonknotCore -Xlinker -rpath -Xlinker .build/manual Tests/MonknotSmokeTests/main.swift -o .build/manual/MonknotSmokeTests
.build/manual/MonknotSmokeTests
```

When adding logic:

- Write tests to discover real issues in the app, not tests shaped only to pass the current implementation.
- Cover realistic workflows, edge cases, failure paths, regressions, and cross-component behavior when the feature touches app-level state.
- Do not repeat a constant, test one thing twice, or search source text for words. A test must fail when what it guards breaks; try that once.
- A passing test suite is not enough if the tests do not exercise the risky behavior introduced or changed by the feature.
- Put pure logic in `MonknotCore` and add XCTest coverage in `Tests/MonknotTests`.
- Add tests for cancellation-safe service behavior when feasible.
- Add regression tests for path handling, file type classification, Markdown parsing, search matching, theme persistence, and PDF export option logic.
- Add regression tests for capability classification, editable text support, files that open in their own app, and PDF workspace-result targets.
- For AppKit/SwiftUI/WebKit/PDFKit UI behavior, prefer small testable model/service seams plus manual verification until a UI test target exists.

## Common Commands

Run unit tests:

```sh
script/test_suite.sh
swift run MonknotSmokeTests
swift run MonknotStoreSmokeTests
swift run monknot-export --help
swift run monknot-capture --help
```

Build and open the app bundle:

```sh
script/build_and_run.sh
```

Build the app bundle and verify the process launches:

```sh
script/build_and_run.sh --verify
```

Run with logs:

```sh
script/build_and_run.sh --logs
```

Debug the built binary:

```sh
script/build_and_run.sh --debug
```

## Generated And Local Files

- Do not hand-edit `dist` unless the task is specifically about generated bundle output.
- Do not commit local `.build` artifacts.
- Be careful with uncommitted files. This repo often contains active feature work; do not revert changes you did not make.

## Guidance For Future Agents

- Read `WorkspaceStore` before changing workspace, document, save, dirty-state, bookmark, or external-refresh behavior.
- Read `WorkspaceTabState`, `DocumentTabBar`, `ContentView`, and `WorkspaceStore` before changing tab behavior. Tabs are metadata around the active `WorkspaceStore` document, not independent document runtimes.
- Read `MarkdownRenderService`, `MarkdownPreviewView`, `renderer.js`, and `preview.css` together before changing Markdown preview or export behavior.
- Read `editor.js`, `MarkdownVisualEditing.swift`, the editing parts of `MarkdownPreviewView`, and design.md §10.10 before changing Preview editing. Keep every edit a source patch; never serialize the page back to Markdown.
- Read `PDFPreviewView`, `WorkspacePDFTextCache`, and `MarkdownPDFExportService` before changing PDF behavior.
- Read `WorkspaceSearchUpdates`, `WorkspacePDFTextReader` and `WorkspaceSearchState` before changing workspace search.
- Read `PDFPreviewView`, `MediaPlayerView`, and `WorkspaceDocumentSupport` before changing PDF, image or media viewing or file-format support.
- Read `ThemeSettingsStore`, `AppTheme`, and `Color+Theme.swift` before changing theming.
- Read `TerminalSessionCollectionStore`, `TerminalSessionStore`, `TerminalPTYSession`, `TerminalDrawerView`, and `TerminalWebView` before changing terminal behavior.
- Keep `MonknotCore` independent from SwiftUI/AppKit view types unless there is a deliberate architectural change.
- Prefer narrowly scoped changes and focused tests over broad refactors.
- Avoid adding duplicate state to views when the state already belongs to a store.
- Avoid adding new global singletons; inject services where the current design already supports it.
- If a feature needs platform integration, put the platform wrapper in `Sources/Monknot/Services` and keep reusable policy/model code in `MonknotCore`.
- When implementing a feature, first consult the official Apple Developer Documentation and related Apple guides/articles first. Prefer Apple-recommended APIs and lifecycle patterns over ad hoc implementations, and record the relevant docs links in research notes or implementation docs when the decision affects architecture.
