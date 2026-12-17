# Monknot — design language and UI rules

Authoritative reference for the Monknot macOS app: a Markdown, PDF, image and code editor with a
video and audio player and a terminal. Every interface change follows it, and a change that needs a
rule this document does not have adds the rule here first, with its numbers and its reason.

Monknot is a **native SwiftUI/AppKit app**. Glyphs are **Monknot's own set** (§8). Type is **SF Pro Text** for
UI and **SF Mono** for code. Everything below is prescriptive: if a choice is not derivable from
these rules, it is not a Monknot choice.

## How to use this document

Before any interface work, read **The bar**, **Workflow** and **Generic patterns** below, then the
sections for what you are touching:

| Touching | Read |
|---|---|
| a colour, a fill, a theme | §1, §2, §3, §14 |
| a control: button, tab, row, field, menu, pop-up, segmented control | §0, §4, §5, §6, §7, §8 |
| a glyph: its drawing, its size, a file's kind and colour | §8, §1.5, §6, §10.7 |
| a right-click menu, or dragging files in the sidebar | §5.8, §10.4 (Moving files), §11 |
| a popover: the switcher, markup colours, Text Style | §5.9, §2, §11 |
| the outline rail and its panel | §10.5, §5.6, §9.6, §11 |
| anything that changes size with zoom | §9 |
| the window, a pane, a bar, the titlebar | §10.0–§10.7a |
| Preview editing, its menus and surfaces | §10.10, §10.11 |
| anything that moves | §11 |
| hover, press, open, a menu's highlight, the cursor | §5.1, §5.6, §5.6a |
| Settings | §12 |
| words on screen | §13 |

- **The numbers are the code's numbers.** When this document and the implementation disagree, one of
  them is wrong: fix the code, or change the rule here in the same change and say why.
- **Keep the reason with the rule.** The reason is what lets the next change judge a case the rule
  did not foresee, so an edit that drops it makes the document weaker.
- **Describe behaviour, never another product.** A rule says what Monknot does and why. "Like app X"
  tells the next reader nothing they can check.
- **Name the mechanism.** Where a rule is enforced by a component, a function or a test, name it, so a
  change can find every place it lands.

## The bar

Monknot reads as calm, native macOS chrome. One chrome tone frames the window; the document and the
terminal sit on rounded cards set into it. Controls are fills, never outlines. Colour is scarce.
Nothing moves that does not have to. The Preview editor's surfaces (§10.10) and the window's chrome
are one system: the same fills, row geometry, radii and ink.

Polish here is not taste. It is a set of properties anyone can check:

1. **One system.** Every control is a shared component (`Sources/Monknot/Support/Design`; AGENTS.md
   lists them). A screen that needs a variant extends the component; it never draws a local copy.
   Two screens that each size their own buttons or type read as two apps.
2. **Every value is derived.** Colours come from §1.2, sizes from the scale tables (§6, §10.7)
   through the zoom functions (§9). A literal colour or point size is a bug even when it looks right,
   because it will not follow the theme, the zoom or the next change to its siblings.
3. **Edges sit on columns.** What stacks lines up: the titlebar's edges on the sidebar's glyph column
   and the terminal bar's buttons (§10.1), a header's title on its rows' text edge, the tab strip on
   the card's edge. Check alignment by measuring; an edge a few points off its column reads as broken.
4. **Siblings are identical.** Things of one kind — a filename in a tab and in the sidebar, the chip
   in the tab strip and in a segmented control, every 28 pt control in a bar — resolve to the same
   numbers and the same states: rest, hover, press, focus, selected, open, disabled.
5. **Only what changes moves.** Two timings (§11). A change animates only the property it changes.
   Whatever opens one way closes the same way in reverse. Nothing jumps, flashes, settles or slides
   back.
6. **It holds everywhere.** Light and dark, every zoom level from 0.8 to 2.0, a narrow window, Reduce
   Motion, "Show scroll bars: Always", a long document, an empty one.
7. **Less, not more.** When unsure, remove: a border, a fill, a badge, a button, a line of copy, an
   animation. A missing element is easy to add later; a wrong one teaches users a habit.

## Workflow for any interface change

1. **Read** the sections for what you are touching, and find the shared component that already does
   it. Change the component, and so every place that uses it, rather than one screen.
2. **Design before building** anything new or visibly different: lay it out with the real tokens and
   metrics beside what it stands next to, in a light and a dark theme, and settle it there. Then build
   the app to match.
3. **Build from components and tokens.** No local copy of a control, no literal colour, no literal
   size outside the scale tables. A web page (Preview and its menus) takes its values from Swift
   (`MarkdownRenderService` sends the tokens), never from its own copy in CSS.
4. **Verify what renders, not what you wrote.**
   - The UI tour (`MONKNOT_UI_TOUR_DIR`) in light and dark, and again at the zoom extremes
     (`MONKNOT_UI_TOUR_ZOOM=0.8` and `2.0`); `MONKNOT_UI_TOUR_RAW` also keeps WebKit's own scroll
     bars for documents with scroll bars shown always.
   - The Preview editor's gallery (`MONKNOT_EDITOR_SNAPSHOT_DIR`, and `MONKNOT_EDITOR_SNAPSHOT_ZOOM`
     for its menus, bars and handles at another zoom).
   - For anything that moves, the frame-by-frame capture (`MONKNOT_UI_TRANSITION_DIR`, with
     `MONKNOT_UI_TRANSITION_PANE`), measuring edges on every frame: a still image cannot show a
     jump, a flash or a one-way animation.
   - Every state of every control you changed, and the same control where else it appears.
   - Captures need an awake, unlocked screen: a locked screen or a sleeping display returns black
     chrome and stops AppKit animations, so tests that wait for them fail.
5. **Update this document in the same change**, and sweep for the old rule's vocabulary (§16, item 7).

## Generic patterns that do not belong

Each of these is a common default of generated or hurried interfaces. Monknot does the opposite, for
the reason in the section named.

| Generic habit | Monknot instead | § |
|---|---|---|
| Borders around buttons, panels and cards | fills; a hairline only on fields and grouped containers | §3, §5.2 |
| A shadow under docked panels or resting cards | a tone step; only floating surfaces cast | §2 |
| Gradients, glows, glass and blur as decoration | flat, derived tones | §1, §13 |
| Colour as decoration: a tint on every icon | accent only as state, where §1.3 lists it; seven quiet colours that say what a file holds (§1.5); every other glyph on the ink ladder | §1.3, §1.5 |
| A size picked per screen (a 14 pt label here, a 30 pt button there) | the scale tables, through zoom | §6, §9, §10.7 |
| Bold for emphasis; a label that gets bolder when hovered or selected | two weights; state is a fill and one step of ink | §4 |
| Uppercase, letter-spaced section labels | sentence-case 12 `ink3` group headers | §4.3 |
| A row of icon buttons, a "⋯" overflow menu | two affordances right of the tabs; everything else in the menu bar | §10.1 |
| Badges, count pills and status chips on everything | state in the glyph column | §10.3 |
| Motion for its own sake: springs, bounces, staggered slide-ins | two timings; only what changes moves | §11 |
| Empty states with an illustration and a paragraph | one glyph, a title, one line, at most two actions | §5.7 |
| Copy that explains the interface or sells it | matter-of-fact and specific | §13 |
| Words for what is already on screen: a name beside a colour, "Choose" beside ↑↓, a count over a list | the thing alone; its name is for VoiceOver and the tooltip | §13 |
| A one-off copy of a shared control "for this screen" | extend the component | The bar |

---

## 0. Five principles

1. **One row primitive.** `28 tall · 8 padding-x · 18 glyph · 8 gap · 13 label`, no
   gap between rows, inside a 10 list inset (`MonknotListRowLabel`). Sidebar rows, Recents,
   Settings' sections, Find in Workspace's results and the PDF navigator's lists are this row; a tab
   is the same row with 10 padding, for files and terminal sessions alike (`MonknotTab`). Menus and
   popovers take the editor's menu row: 30 tall, the same glyph and column, a 10 gap, inside a 6
   inset (`MonknotMenuRowLabel`). Overlay results are the menu row at 34.
2. **Depth is a property of the surface class, not the colour mode.** Docked never casts. Resting
   never casts, but for two one-point seats (§2.3). Only floating casts — in both modes.
3. **Two weights, one job each.** 400 for every label, sidebar names included; 600 for headings,
   titles and the workspace name. Nothing is ever bolder for being hovered, selected or focused.
4. **Five radii and a capsule.** 2 · 6 · 8 · 12 · 16. A sixth value is a mistake, not a case.
5. **One zoom factor drives the entire workspace.** Chrome and document scale together.

---

## 1. Colour

### 1.1 Everything is derived

A theme supplies **six** colours. Every other value in the interface is computed from them. Never
hand-pick a colour; add it to the derivation or it does not exist.

| Input | Meaning |
|---|---|
| `surface` | the canvas — also decides light vs dark |
| `ink` | foreground text colour |
| `accent` | the one hue that means "active/selected/current" |
| `ok` | success, running |
| `danger` | destructive, failed |
| `skill` | skill/agent affordances |

Variant is decided by **measured relative luminance**, never by a flag:
`dark = relativeLuminance(surface) < 0.45`. A theme that calls itself light but ships a `#1e1e2e`
surface renders as dark, correctly.

### 1.2 Derivation (normative)

```
bg        = surface
surf2     = mix(surface → ink, dark ? 0.11  : 0.05)     floating surfaces: menus, popovers, the format bar
surf3     = mix(surface → ink, dark ? 0.17  : 0.09)     inset wells, key caps

ink       = ink
ink2      = ink @ max(72%, the least that reads 4.5:1 on chrome and surface)   label at rest
ink3      = ink @ max(50%, the least that reads 3:1 on chrome and surface)     glyph at rest, secondary text
ink4      = ink @ 30%     disabled, placeholders

line      = ink @ (dark ? 9%  : 12%)    structural seams + control borders
line2     = ink @ (dark ? 6%  : 8%)     in-container dividers only

hover     = ink @ (dark ? 6%  : 5.5%)
press     = ink @ (dark ? 11% : 10%)
selected  = ink @ (dark ? 10% : 9%)     selected sidebar or Settings row, active terminal session, and
                                        the highlighted row of every menu, in the chrome or in Preview (§10.10)
on        = ink @ (dark ? 17% : 12%)    a format that is on, in the format bar (§5.1)
track     = ink @ (dark ? 7% : 6%)      segmented track, pop-up, stepper, an off switch, Settings'
                                        groups; half of it under a disabled push button
chip      = dark ? mix(surface → ink, 0.12) : surface
                                        the active tab and a selected segment, lifted out (§5.5)
chipring  = ink @ (dark ? 9% : 10%)     the chip's hairline
chipseat  = dark ? none : ink @ 9%      the chip's one-point seat (radius 0.75, y 1)
button2   = ink @ (dark ? 10% : 8%)     secondary push button

chrome    = dark ? mix(surface → #000000, 0.28) : mix(surface → ink, 0.055)
                                        titlebar, sidebar and every gap between cards (§10.0)
cardring  = ink @ (dark ? 9% : 11%)     the document, terminal and settings cards' ring
handle    = ink @ 28%, 42% while dragged  a split divider under the pointer (§10.0)

accent    = accent
onaccent  = contrast(#ffffff, accent) >= contrast(#101010, accent) ? #ffffff : #101010
sel       = mix(surface → accent, dark ? 0.28 : 0.20)
accsoft   = accent @ (dark ? 18% : 14%)

dangersoft = danger @ (dark ? 12% : 10%)
scrim     = black @ (dark ? 32% : 16%)  behind an overlay

Preview's page adds, with c = the theme's contrast (§14):
border    = ink @ (8 + 0.16c)%          the table grid (14.4 % at 40)
soft      = ink @ (3 + 0.06c)%          a table's header row on a light page
soft-strong = ink @ (6 + 0.10c)%        inline code; a table's header row on a dark page
code-bg   = mix(surface → ink, dark ? 0.07 : 0.045)   a code block's panel
```

**`onaccent` picks by measured contrast, not by a luminance threshold.** A 0.5 threshold hands
white to any accent below it, and a mid-luminance accent — a 0.40 green, a 0.44 brass — then carries
a white label at 2.2:1, which is an unreadable primary button. Compare both candidates and take the
winner. Every accent must clear **4.5:1** against its `onaccent`; if it cannot, darken the accent
rather than accepting the label.

**The ink ladder is measured, not fixed.** `ink2` and `ink3` start at 72 % and 50 % and rise, a
hundredth at a time, until they read 4.5:1 and 3:1 on both the chrome and the canvas
(`AppTheme.labelInkOpacity`, `glyphInkOpacity`). A dark ink on white keeps the floors; Catppuccin
Latte's soft ink needs 84 % and 66 %. One ladder serves the sidebar, tabs, menus, Settings and the
Preview editor (`--mk-ink2`, `--mk-ink3`), so no surface reads fainter than another.

**Note the inversion on `line`.** Dark runs *lighter* (9%) than light (12%). Dark already has a
large luminance step between canvas and chrome doing the separation, so the line only hints. Light
has almost no step — near-white on near-white — so the line carries the seam alone. Getting this
backwards makes light chrome look seamless and dark chrome look over-ruled.

### 1.3 Where colour is allowed

Accent marks state, in exactly these places:

1. A dirty/unsaved dot
2. The workspace monogram in the sidebar header — the window's identity — and the open workspace's
   tile in the switcher
3. A search match option that is on
4. The outline's current heading: its mark on the rail, and the same mark at its row's end in the
   panel
5. Where a drag in the sidebar will land, and the row that just landed: `accsoft` (§10.4)

Controls use it only for focus (a focused field's hairline, the keyboard ring) and for on or primary
(a switch that is on, a slider's fill, a primary button). `ok` and `danger` appear only as state: a
running or failed terminal session, the success toast's check, a failed save, a missing file, an
invalid field, a file-gone banner.

The only other colour in the chrome is a file's (§1.5). Panel toggles (sidebar, terminal, terminal fullscreen) never
light up: the open panel is its own state, and their glyphs already say which way they act. A new use
of colour takes the place of one of these, or does not happen. A selected row or tab is its fill and
its ink: its glyph does not turn `accent`, so accent never competes with a file's colour.

The document is not chrome. In Preview, links and a checked task box take the accent, callouts tint
their panel with `accent` (note), `ok` (tip), `skill` (important) or `danger` (warning, caution) at
7 %, exactly as PDF export prints them; the editing surfaces floating over the document stay neutral.
Writing assistance marks the words it changes with `accent` mixed into `surface` and draws a
completion in `ink` mixed toward `accent`, in Source and Preview alike (§10.10). Search matches tint
with the accent: in Preview at 28 %, the current one at 54 % with a 74 % outline; in Source at 18 %
light and 24 % dark, the current one at 30 % and 44 % with a thick underline. An HTML file's page has
colours of its own, so its matches are yellow and the current one orange whatever the theme.

### 1.4 Ink ladder

`ink4` disabled → `ink3` glyph at rest and secondary text → `ink2` label at rest → `ink` label or
glyph when its row or control is hovered or active.

Hover raises the label and the glyph to `ink` **and** adds a `hover` fill. Selection moves one step up **and**
adds the neutral `selected` fill — never an accent tint, so a selected row never reads as a text
selection. Search match options are the one exception: their selected state uses an `accent` glyph
with no resting fill, so the option stays visually subordinate to the query field.

### 1.5 File colours

A file's glyph says what the file holds by its shape and, for seven kinds, by its colour
(`WorkspaceFileColor`), wherever the file shows: tabs, the sidebar, Recents, Quick Open, Find in
Workspace, a drag's copy.

| Colour | Hue (OKLCH) | Files |
|---|---|---|
| red | 26° | PDF |
| amber | 72° | data: JSON, YAML, TOML, XML |
| green | 150° | tables: CSV, TSV |
| teal | 195° | images |
| blue | 252° | web pages |
| violet | 296° | code |
| pink | 350° | video and audio |

**Notes, plain text and files that open elsewhere have no colour.** They rest at `ink3` and go to `ink`
hovered or selected, as every glyph does. A folder of notes therefore stays calm, and the few colours in
it are the files that are something else. Colouring the notes too would colour everything and say
nothing.

**One lightness, one strength.** The seven differ only in hue: lightness 0.60 in a light theme and 0.74
in a dark one, strength 0.145, in OKLCH, where equal numbers look equal. No kind calls louder than
another, as a pure red beside a pure yellow would. `AppTheme.fileColorHex` derives them per theme:

- the strength follows the theme's own `ok`, `danger` and `skill` (0.72 to 1.1 of the base), so Nord's
  files are as muted as Nord;
- the lightness moves away from the window, a hundredth at a time, until the colour reads **3.2:1** on
  the chrome and on the canvas.

A file keeps its colour hovered, selected and open. Disabled, it is `ink4`; missing on disk, `danger`;
Quiet Sidebar subdues it with the rest. The colour never stands alone: each kind has its own shape.
Nothing but a file takes one of these colours, and a file takes no other.

---

## 2. Depth — the surface class decides, not the mode

Assign the class first; the treatment follows mechanically.

| Class | What | Treatment |
|---|---|---|
| **Frame** | titlebar, sidebar, the gaps around and between cards | the `chrome` tone, no line at all: the cards' edges are the seams. **Never a shadow.** |
| **Card** | the document, the terminal, a Settings page | `surface` on `chrome`, radius 12, a `cardring` hairline. **Never a shadow.** |
| **Contained** | fields | `e1`: the `line` hairline, nothing else, both modes. **Never a shadow.** Settings' groups are a `track` fill with no edge (§12). |
| **Floating** | menus, popovers, toasts, the outline's panel, sheets, windows | shadow **in both modes** — a shadow is what says *dismissible*. |

A sidebar is not hovering above the canvas, so a shadow under it is a lie the eye catches
immediately.

Menus and popovers are one floating surface: `surf2`, radius 12, `e2`, no arrow
(`monknotFloatingSurface`; §5.8, §5.9). Never the system's popover, whose arrow, material, shadow and
spring read as another app beside Monknot's menus.

### 2.1 Elevation tokens

```
dark:
  e1     a field's `line`: ink 9%
  e2     inset ring: white 14%   +  0 8px 24px black 50%,  0 2px 6px black 34%
  e3     inset ring: white 14%   +  0 24px 60px black 64%, 0 6px 16px black 40%

light:  (shadowHue = mix(ink → accent, 10%))
  e1     a field's `line`: ink 12%
  e2     inset ring: sh 8%  +  0 4px 12px sh 8%,   0 1px 3px sh 5%
  e3     inset ring: sh 8%  +  0 16px 40px sh 14%, 0 4px 10px sh 6%
```

Light shadows are **never pure black** — black on a warm white goes muddy. The 10% accent mix picks
up the theme temperature with no visible cast. Alphas stay in the 5–14% band; past that a light
shadow stops reading as shadow and starts reading as dirt. Dark shadows *are* plain black at
34–64%: there is no hue to preserve down there, only density.

Always two shadow layers: the tight key gives the edge, the wide ambient gives the lift, blur stays
2–3× the offset.

### 2.2 Windows

A window's shadow and rim are the system's. Monknot draws neither around a window, and puts no
`e3` on a window's content: a second rim inside the system's reads as a 2px edge. **One ring per
boundary** everywhere.

### 2.3 Never

- No shadow on anything docked.
- No shadow on anything at rest. Two exceptions, both one point: the chip's seat (§5.5) and a
  knob's shadow (black 18 %, radius 1.5, y 0.5), which keeps a white knob visible on a white canvas.
- No shadow stacked on a surface that already sits on a shadow.
- No inner top-only highlight — on a rounded card a single lit edge reads as a bevel, and it falls
  apart the moment the card sits against a lighter neighbour.
- No elevation change on hover. Hover changes fill, not height.

---

## 3. Borders

| Token | Value | Where |
|---|---|---|
| `line` | ink 9% dark / 12% light | **Field** edges, an off switch's track and a knob; in Preview, the divider (`---`) and the dividers in its floating bars. The frame has no edges of its own (§10.0); no button, segmented control, pop-up or group has a border. |
| `line2` | ink 6% dark / 8% light | In-container dividers only — between rows of a card, between popover blocks, under a panel header. Always inset from the container edge so it never meets a radius. |
| elevation rings | inside `e1`/`e2`/`e3` | Part of the elevation token; must never be paired with a separate border. |
| accent stroke | 1px `accent` | **Only** a focused field. Not active buttons — see §5.2. |
| field focus ring | 3px `accsoft`, centred 1.5 outside the field's edge | Around the accent stroke of a focused field (`View.monknotField`), fading with the field's state. |
| keyboard focus ring | 3px `accent` @ 35%, 2 outside the box | A button reached with the keyboard (`MonknotIconButton.focusRingOpacity`). Icon buttons inside a fixed-height field contain it within their box instead. Neither ring takes part in layout. |

**Never use `line2` for a structural edge.** It is the in-container divider; an edge drawn with it
disappears. The frame itself has no edges at all: the cards' edges are its seams (§10.0).

### 3.1 Where no stroke is allowed

- Between segments of a segmented control — the 2px gap does it.
- Between tabs — the chip does it.
- Around any button, at rest or active — the fill does it.
- Around a segmented control or pop-up — its track does it.
- Under the titlebar, beside the sidebar, around the terminal — the cards do it.
- On any hover state — a border appearing on hover reads as a jump even though nothing moved.
- On both a container and its first child at the same edge.
- On top of an elevation token.
- On a filled accent button.

### 3.2 Always a hairline

1 pt (two device pixels on a Retina display). Never 2 pt, never dashed, never a left-border accent stripe on a card,
never inset and outset on the same element. If a boundary needs more presence than a hairline, it
needs a tone step or a shadow — not a thicker line.

---

## 4. Typography

### 4.1 Two weights, total

- **400 (regular)** — every label: sidebar and menu rows, tabs, search matches, fields, button
  labels, Settings' rows, body and help text. Selected or not, hovered or not, focused or not
  (`MonknotTypography.rowTitle`).
- **600 (semibold)** — headings, panel, sheet, overlay and window titles, the workspace name
  (`MonknotTypography.panelTitle`).

No other weight in the chrome. No bold/700 anywhere at all. Three type styles cover the chrome:
label 13/400, title 13/600, and secondary 12/400 for paths, counts, captions, details and group
headers (`rowDetail`, `groupHeader`).

### 4.2 Never bolder on

Hover · selection · focus · press · active · current.

A label that thickens on selection reflows its own glyphs by a fraction of a point, so the row
appears to twitch under the pointer, and running down a list makes the whole column breathe. It
also reads as a permanent property rather than a reversible state. If an item needs more presence it
takes a fill plus one step up the ink ladder — fill is a far louder signal than weight.

### 4.3 Sizes

| Role | Size / line-height |
|---|---|
| Preview prose | 14 / 1.6 at the default 13 pt code size (prose is code size × 14⁄13) |
| Document h1 / h2 / h3 | 1.875 / 1.45 / 1.2 em of prose, line 1.2 / 1.25 / 1.3, tracking −0.021 / −0.016 / −0.01 em, weight 600; h4–h6 1 em |
| Row + tab + button label | 13 / 1 |
| Field text, overlay queries included | 13 / 1 |
| Panel, sheet, overlay and empty-state title | 13 / 1, weight 600 |
| Secondary + caption | 12 / 1.4 |
| Group header (sidebar Recents, Settings sections, menus over the document) | 12 / 1.2, weight 400, `ink3`, sentence case ("Recents", "Basic blocks"), no tracking. Nothing in Monknot is uppercased. |
| Source and code | 13 SF Mono (the theme's code size); Source's line is max(22, ⌈size × 1.45⌉), 22 at 13 (`MarkdownEditorLayout.lineHeight`), in every text file, the letters in its middle (`baselineOffset`) |
| Terminal | 13.5 SF Mono (`TerminalDrawerView.fontSizeBase`) |

### 4.4 Shortcut labels

Standalone keyboard-shortcut metadata uses one shared **12/400 rounded system** label everywhere.
The rounded design keeps modifier symbols such as ⇧, ⌘, ⌥ and ⌃ at one optical height. Do not use
the monospaced code face or a smaller local font for these labels. The component has exactly two
presentations. A **quiet hint** uses `ink3` with no fill, border or padding. A **reference key cap**
in Settings or the Keyboard Shortcuts reference uses `ink2`, 9 horizontal and 4 vertical padding,
radius 6 and `surf3`/inset fill. A key cap contains only the key or modifier sequence; trigger
context such as “after [[” belongs in the action label; words never go inside the label. A list never
lists the keys every list has (↑ ↓, ↩, Esc). Modifiers and named keys use the macOS key symbols (⌘ ⇧ ⌥ ⌃ ↩ ⇥ −); Escape is written “Esc”.
Shortcut text embedded in prose, help strings, tooltips and native menu items keeps the surrounding
native text treatment.

---

## 5. Controls

### 5.1 Icon-only button

**Two sizes, no third** (`MonknotIconButton`). Every bar uses the `28 × 28` box, radius 8, its glyph
**19** (§8.2) — the same button as the Preview format
bar's. A button inside a row or a field (match options, a row's Remove, a stepper's − and +) is the
small `22 × 22` box, radius 6, its glyph **16**. No padding value — the box and the
centring do it. Back and forward are two regular buttons 2 apart, with no shell around them: arrows
with a shaft. A button that shows or hides a panel has no
on state (§1.3). A button that opens a menu of commands (More) is the same button (`MonknotMenuButton`),
holding `press` while its menu shows; the menu is Monknot's menu (§5.8), below the button and 4 clear of
it, above it where the screen ends, and ending on the button's trailing edge where it would cross the
window's (§5.3).
A disabled container (a PDF bar while its document loads) disables its buttons, and they draw
themselves at `ink4`; nothing dims the bar.

| State | Treatment |
|---|---|
| Rest | no fill, no border, `ink3` glyph |
| Hover | `hover` fill, `ink` glyph |
| Pressed | `press` fill |
| On (format applied) | `on` fill (`fg` at 12 % light, 17 % dark), `ink` glyph. Preview's format bar uses it for bold, italic, strikethrough, code and link, so formatting never spends the accent, a format that is on never looks like the text selection under it, and the fill still reads on a 28 pt button where a menu row's `selected` fill disappears |
| Open (its menu is showing) | `press` fill and `ink` glyph until the menu closes: the format bar's block selector, the table bar's Row and Column, the code language label, a block's grip while its block menu shows, the PDF bar's More and Text Style, a pop-up, the markup style while its colours show, the sidebar header while the switcher is open. A callout's title takes its own tint at 16 % |
| Disabled | `ink4` glyph, no fill. No extra opacity on top. |

**Search option exception.** Match Case and Match Whole Word are small buttons inside the search
field in both search surfaces, and stay transparent at rest whether off or on. On uses an
`accent` glyph. Hover alone adds the standard full-box `hover` fill; pressed uses `press`. Keyboard
focus uses the standard ring, never the hover fill. As with every icon button nested in a
fixed-height search shell, contain that ring inside its 22-point box so focus cannot enlarge the
shell's visual envelope. Keep the native selected accessibility state in sync with the icon.

### 5.2 Fills, not outlines

A control's state is its fill and its glyph colour, nothing else. No button, segmented control,
pop-up or tab has a border at rest or in any state; an outlined control beside a filled one reads as
two products. Fields are the exception: they keep a `line` hairline, which a focused field turns
`accent` (§3).

### 5.3 Text push button

Two heights, no third: **28 in bars and banners, 30 in sheets.** Padding-x 12, radius 8, label
13/400.

- **Secondary** — `button2` fill, no border.
- **Primary** — `accent` fill, `onaccent` label, no border.
- **Destructive** — `danger` fill, white label.
- **Quiet** — no fill at rest, `ink2` label; the `hover` tint and `ink` under the pointer, as every
  button; actions inside a toast or a status line.

Disabled, a push button draws the `track` at half with an `ink4` label.

Hover adds the `hover` tint over the fill and press the `press` tint (§1.4), in both themes. It never
changes padding, size, weight or elevation.

A **pop-up** (`MonknotPopUpButton`: Settings' pickers, the PDF zoom, tool and font,
Find in Workspace's replace scope) is 28 tall: its value (13 `ink`, tabular, as wide as its longest
option, or a swatch or glyph) and a 13 chevron in `ink3`, 10 leading (8 before a swatch or
glyph) and 8 trailing, on the `track` fill; `hover` tint under the pointer, `press` while its menu is
open. Its menu is Monknot's menu (§5.8), opened below the button as More's is, so a value list and a
command list beside it in a bar are one surface:

- **Where:** its leading edge on the button's, 4 below it, above it where the screen ends; at least
  as wide as the button. Where it would cross the window's trailing edge (the zoom ends the PDF bar),
  it ends on the button's trailing edge instead, so a menu never hangs off its window.
- **Values:** the current one carries a 13 check in `ink2` at the row's end, as Preview's
  value menus do (`MonknotMenuRowCheck`), and opens highlighted and in view; every value row keeps
  the check's room, so the labels never shift. A value missing from the list (a zoom between
  presets) leaves nothing checked or highlighted. A tool shows its glyph in the glyph column; plain
  names (zoom levels, fonts, themes) have no glyph column.
- **Colours are not a menu.** They open side by side in a popover (§10.7a): a list of colours would
  have to name each one beside itself.
- **Commands** that are not values (Add Text Box) follow a separator.
- **Long lists** scroll past 380, as Preview's menus do: the chrome lists' thumb shows while the rows
  scroll and fades 0.7 s after, the keys keep the row they reach in view, and typing finds a row by
  its name, a space included ("Helvetica Neue").
- **Previews:** where the control previews (Settings' theme), the highlighted value is shown until
  the menu closes; Esc or a click elsewhere restores the value it opened with.

### 5.4 Button with glyph and label

Padding **10 leading / 12 trailing** — asymmetric on purpose, because the glyph's own side bearing
adds optical space on the left. Glyph 17 (§8.2), gap 7, label 13.

### 5.5 Segmented control

Cells 24 tall (icon cells 28 wide, text cells 12 padding), radius 6, a 19 glyph, 2 between cells, on
a `track` fill 28 tall with radius 8 and **no border** (`MonknotSegmentedControl`), whose padding is
what a 24 cell leaves (2 at 1×; each height is rounded once, §9.3), so it measures 28 at every zoom,
like every other control in the bar. The titlebar's view mode, the PDF tools and navigator, the text
style popover and Settings use it. Two independent toggles (the text style's Bold and Italic) are the
same control.

- Selected: a **chip** lifted out of the track, the same chip as the active tab (§10.3): `chip`
  fill (the canvas colour in light, the canvas blended 12 % toward `ink` in dark), a 1 `chipring`
  hairline, and in light themes a one-point seat (`ink` 9 %, radius 0.75, y 1); `ink` glyph. Settings'
  text segments are the same chip.
- Idle: a glyph `ink3`, a word `ink2`; hover `hover` + `ink`.
- Each segment disables independently, and the control never resizes.

### 5.6 Hover timing

120ms ease-out on **fill and foreground colour only** (`monknotStateStyle`, §11), in the chrome and
on Preview's page alike (CSS `120ms ease-out`, never plain `ease`). Never animate size, position,
elevation, border or weight: a pressed control fills with `press`, it never shrinks, on the page too.
The hover fill covers the whole 28pt box, not an inset — an inset highlight makes the target look
smaller than it is.

**A list row highlights at once** (the sidebar, Recents, Find in Workspace's results, Links, Settings'
pages): fill and ink change with no fade, in and out. A pointer crosses a list, and a fade on each row
would trail behind it; a button is a place it stops, where the short fade reads as an answer.

**A menu's highlight is not a hover.** In every menu — a context menu, the switcher, the outline's
panel, Quick Open and the other overlays, Preview's menus — the row under the pointer and the row the
keys chose are **one highlight**: the `selected` fill and `ink`, applied at once, never faded, so it
never trails the pointer (`MonknotMenuRowButtonStyle`, `MonknotCommandOverlayResults`). The outline
rail's highlighted mark is the same highlight: whichever of the rail's marks and the panel's rows the
pointer or the keys moved last, its mark and its row show it together (§10.5). In a popover's
list the row with keyboard focus (Full Keyboard Access) is that highlight too: the list owns it
(`MonknotPopoverListModel`) and its rows draw only that (`MonknotMenuRowButtonStyle(isHighlighted:)`),
so whichever moved last — the keys, the pointer or Tab — has it, and a row the pointer rests on never
keeps a second fill. A row scrolling or appearing under a pointer that holds still does not take the
highlight from the keys. A current item
(the open workspace, the heading in view) is marked by its glyph or ink, never by a second fill.

**Which state wins.** Disabled over everything; then selected (a selected row right-clicked keeps its
selected fill); then press, or open while its menu shows; then on; then hover.

**Chevrons on a value control** (a pop-up, the sidebar header, Preview's block selector) rest at
`ink3` and go to `ink` with their control hovered, held or open. A callout's title shows its chevron
only under the pointer or while its menu is open: at rest the callout reads as the document.

### 5.6a Cursor

The arrow by default. With Settings › General › Pointing hand over buttons on, every click target in the
chrome and on Preview's page — buttons, tabs, rows, handles, the toggle's triangle, a callout's title,
the code language label — shows the pointing hand (`monknotPointerCursor`, CSS
`var(--interactive-cursor)`). Menu rows keep the arrow, as the system's menus do. Text keeps the
I-beam; a draggable grip shows the open hand; ⌘ over a link shows the hand whatever the setting.

### 5.7 Other controls

One implementation each (`MonknotFormControls.swift`, `SettingsComponents.swift`):

- **Field** 28 (`View.monknotField`): the canvas inside a `line` hairline, radius 8, 8 leading and 8
  trailing (3 when small buttons end it); focused, an `accent` hairline and a 3 pt `accsoft` ring
  outside; invalid, a `danger` hairline. Find, Find in Workspace, Replace, the rename sheets,
  workspace names and hex values.
- **Toggle** 32 × 18 capsule, 14 white knob, `accent` when on, the `track` inside a `line` hairline
  when off. Disabled, the track draws at half and the knob dims, on or off; the knob is the slider's;
  with keyboard focus it takes the shared ring.
- **Stepper** 28: small − and + around a 13 tabular value on the `track` (`MonknotStepper`).
- **Slider** track 4 in the `on` fill, `accent` up to a 16 white knob (`MonknotSlider`). Focused, ←
  and → move it a step; dragging, the keys and VoiceOver all keep it in range and on its step.
- **Colour well** the system's minimal well, 44 × 22, which draws its own edge (`MonknotColorWell`).
- **Menu row** 30, **overlay row** 34 (§0).

**Empty states.** One layout everywhere: a 44 glyph in `ink3`, a 13/600 title, and at most two actions.
A 12 `ink3` line only says why something could not be shown or done; a title over its button needs none. A primary action shows its shortcut as a quiet hint beside it. No
paragraphs of explanation and no decorative glyphs.

**Sheets.** 20 padding, the 13/600 title with an optional 12 `ink3` line under it, the content, then
trailing 30 push buttons, Cancel before the default action.

**Scroll thumbs.** One thumb everywhere (`ScrollThumbGeometry` in MonknotCore, drawn by
`MonknotScrollbarStyle` and by every page that styles a scroll bar): no track, a capsule 4pt wide at
`ink` 25 % that grows from its centre to 6pt at 45 % under the pointer, centred in a 9 lane flush
with the container's edge (2.5 clear of it at rest), its ends
6 clear of the lane's ends so it never runs into a card's rounded corner. Only those ends are inset,
never the lane: an inset across it would leave an unpainted strip between the thumb and the card's
edge. It takes its colour from the theme's `ink`.

- **The sidebar's tree** keeps its thumb in the gutter between its rows and the document's card
  (`MonknotChromeScrollView`), so the thumb takes no width: a list that grows past its height never
  narrows its rows, and no name loses a letter. It follows "Show scroll bars" as a document does,
  always visible or fading, and sits 2.5 from the card it stands beside. Where the rows run on past
  the list's top or bottom they fade over 20 into the chrome, in step with the scroll offset, as tabs
  fade at the ends of their strip: rows cut hard under the header read as a drawing fault. A row the
  list scrolls to stops clear of the fade.
- **Other chrome lists** (search results, palettes, panels, PDF navigator, diff panes, Settings) have
  no gutter for a thumb, so they always overlay it, whatever "Show scroll bars" says: it appears only
  while the list scrolls, and fades. A chrome list takes the thumb before its first layout, and again
  whenever AppKit resets its style, so no legacy bar flashes and nothing shifts sideways.
- **Documents** follow the system setting, so side-by-side panes always behave alike. Overlay: the
  thumb fades as the system's does. "Always": the same thumb stays in its 9 lane with no track —
  Source and PDF through `MonknotScroller`, Preview through `html.mk-legacy-scrollbars`
  (preview.css), which the page shell carries from its first paint, never WebKit's 17pt legacy bar.
  The lane stays laid out while the document fits, so text never rewraps when it grows past one
  screen. An HTML file's preview is the file's own page and keeps WebKit's scroller.
- **The terminal** draws the thumb always (§10.6).

### 5.8 Context menus

Every right-click (or Control-click) in the chrome opens Monknot's menu, never the system's: a sidebar
row, the tree's empty space, a Recents row, a document tab, a terminal session; so do the PDF bar's
More button and every pop-up's values (§5.3), opened below their control
(`MonknotContextMenuController.presentMenu`). It is the menu row on a floating surface, the same as
Preview's menus and the workspace switcher, so a menu looks the same wherever it opens
(`MonknotContextMenuController`, `MonknotContextMenuSurface`). A popover is the same surface with controls
in it (§5.9).

- **Surface:** `surf2`, radius 12, `e2`, the 6 list inset. 232 wide, as Preview's narrow menus; a
  longer label widens it, up to 320. Rows 30, 1 apart, 8 padding, an 18 glyph at
  `ink2`, a 10 gap, a 13 label in `ink`. A separator is `line2`, 4 inside the inset, 6 above and below.
- **Every row has a glyph.** The commands and their glyphs are one list (`MonknotMenuCommand`): a call
  site builds its buttons from it and the menu reads the glyph and role back from the title, so they
  cannot drift. No two commands in a menu share a glyph.
- **No shortcuts.** A context menu acts on what was clicked; a shortcut acts on the selection. Showing
  ⌘D beside Duplicate would promise that ⌘D duplicates the clicked row, which it does only when that
  row is also selected. The menu bar teaches shortcuts.
- **States:** one highlight, moved by the pointer and the keyboard alike: the `selected` fill with
  `ink` label and glyph, at once, never animated. Held, `press`. A destructive command (Move to Trash,
  Kill Terminal) turns its label and glyph `danger` while highlighted, and only then. Disabled: `ink4`,
  skipped by the keys, no highlight.
- **The clicked row** holds its open state (`press`, `ink`) while its menu shows, as a control does
  while its menu is open (§5.1), so the menu visibly belongs to it.
- **Choosing by letting go.** A right-click held 0.25 s and let go over a row chooses that row, as a
  system menu does. A quicker release is a click whose pointer drifted as the menu opened under it:
  it only highlights the row it ends on. A destructive command never runs from the release that
  opened the menu — it takes a click of its own — so a menu flipped up under the pointer can never
  trash the file just right-clicked.
- **Where:** the surface's top-left corner at the pointer; flipped left or up where the screen ends,
  6 clear of its edge. It floats in a panel that never takes focus, so the window keeps its key
  appearance and its selection.
- **Motion:** grows in from the pointer's corner, scale 0.97 → 1 with opacity over 150 ms
  `cubic-bezier(0.23, 1, 0.32, 1)`; leaves in a 90 ms fade, a chosen row's action running as it starts.
  With Reduce Motion it fades in over 120 ms.
- **Keys:** ↑ ↓ (and ⌃P ⌃N) move over enabled rows without wrapping; Home and End jump; typing
  highlights the first row that starts with what was typed; ↩ or Space chooses; Esc closes. A list
  popover, the switcher, takes the same keys (§5.9).
- **Pointer:** a click chooses on release over an enabled row; a right-press is chosen by letting go
  as above; a quick right-click leaves the menu open. A press on the menu's shadow is a click
  elsewhere.
- **Closing:** a click elsewhere closes it and does nothing else; a right-click elsewhere opens that
  place's menu (over an open popover it only closes); scrolling (not a trackpad's events around a
  click, nor momentum from before it opened), Esc or ⌘., the menu bar, another app, the window
  moving, resizing, minimizing or losing focus close it. Caps Lock changes none of its keys.
- **What keeps the system's menu:** text in Source, Preview, a PDF and the terminal, and the media
  player. Their menus carry spelling, Writing Tools, Look Up, Translate and Services, which only the
  system's menu has. A menu with a submenu also stays the system's, and so
  does VoiceOver's Show Menu, which reaches the same items.

### 5.9 Popovers

A popover is the context menu's surface with controls in it: the workspace switcher, and the PDF bar's
markup colours and Text Style. A control attaches it with `View.monknotPopover` and
`MonknotPopoverController` shows it, one at a time. It is never the system's popover: an arrow, a
material, another radius and shadow, and a spring beside Monknot's menus read as two apps.

- **Surface:** `surf2`, radius 12, `e2`, no arrow. What it holds brings its inset. A **list** (the
  switcher, 232 wide) takes the 6 list inset and menu rows 30, 1 apart. A **strip** (the markup
  colours) takes the 6 inset and its choices side by side in 28 cells, 2 apart. A **form** (Text Style
  248) takes 12 padding, rows 10 apart, controls 8 apart, every control the shared one.
- **Where:** 4 below its control, their leading edges together. A list sits 6 outside its control, so
  its rows share the control's edges and glyph column: the switcher's monograms sit on the header's. With no room below it opens 4 above; where it would cross the screen's trailing edge, or
  the window's while ending on the control's edge keeps it in the window, the trailing edges meet, as a
  control's menu does.
  Only a surface that would still leave the screen is moved in, 6 clear of the edge, so one that fits
  keeps its edges on its control's (`MonknotPopoverPlacement`). It follows its content's size, its edge
  on the control staying put.
- **Its control** holds its open state (`press`, `ink`) while it shows (§5.1).
- **Motion:** opened by the pointer, it grows from the corner that faces its control, scale 0.97 → 1
  with opacity over 150 ms `cubic-bezier(0.23, 1, 0.32, 1)`; opened from the keyboard it appears at
  once, as Preview's surfaces do (§10.10). It leaves in a 90 ms fade however it closes. With Reduce
  Motion it fades in over 120 ms.
- **Focus:** it floats in a child panel that takes keyboard focus and never becomes main, so the
  window keeps its active titlebar and chrome (a text selection behind it draws inactive, as behind
  any key panel). With Full Keyboard Access, focus starts on its first control and Tab and ⇧Tab move
  through them; in a list the focused row is the one highlight (§5.6), and a workspace row's Remove
  shows while the row is highlighted or Remove has focus, so Tab reaches it; Remove focused, its row
  keeps the highlight. Closing gives focus back to the window and to what had it.
- **Keys:** Esc and ⌘. close it. A ⌘ shortcut closes it and goes on to the window, as though it were
  not open. A **list** takes a context menu's keys (§5.8) whether or not Full Keyboard Access is on:
  ↑ ↓ (and ⌃P ⌃N) move the one highlight over its enabled rows — in the switcher, the saved
  workspaces other than the open one, Add Workspace… and Manage… — without wrapping, from
  no highlight to the first or last; Home and End (Page Up and Page Down) jump; typing highlights the
  first row whose name starts with what was typed, a space included while a name is being typed, and
  a second's pause starts over; ↩ or Space chooses, and closes it, or with nothing highlighted only
  closes it; ⌫ removes a highlighted workspace, once however long it is held, the highlight moving to
  the row that takes its place and the switcher staying open. Past nine rows the list scrolls to keep
  the keys' row in view, and keyboard focus follows the keys, so Tab goes on from the highlighted row.
  Tab, and Space while a row's Remove has focus, stay with the focused control. A **strip** takes the same
  keys, with ← → beside ↑ ↓. A form's keys all
  belong to its focused control, ← → step the slider, and text being edited keeps every key.
- **Closing:** a click outside closes it and does nothing else, so a click on its own control closes it
  rather than opening it again, and a right-click outside opens no menu. Scrolling outside, the window
  moving, resizing, entering or leaving full screen or closing, another window or app taking focus,
  opening the menu bar, and its control going away (another tool, another tab) close it too. What it
  opens belongs to it: the font menu and the colour well's picker keep it open. Opening a popover
  closes any other and any context menu.
- **VoiceOver** reads it as a popover named for its control (Workspaces, Markup Color, Text Style); its
  controls read as they do anywhere, and a workspace row offers Remove as an action.

---

## 6. Proportion — every ratio, so nothing is eyeballed

| Relationship | Rule |
|---|---|
| Glyph beside a label | **18 square, its drawing 13.5 across**: label + 0.5 on sidebar rows, menu rows and tabs alike. Smaller, the icon reads as an afterthought; larger, it leads and the name becomes its caption. |
| Gap, glyph to label | **8** beside a 13 label in rows and tabs; menu rows take **10** (their glyph reads lighter, at `ink2`), a push button's glyph **7**. Always smaller than the glyph it follows, or the two stop grouping as one object. |
| Icon-only button | **the drawing is about half the box.** A 19 square in a 28 button draws a 14.3 tile, a 16 in a 22 button a 12 one. Smaller, the button looks empty; above 70 % the glyph crowds the radius. |
| Row height | **28** in the chrome, the same as a tab chip, so the sidebar's rows and the titlebar's tabs share one rhythm. Menus and popovers take 30, overlays 34. |
| Row padding-x | **8** on every row, leading and trailing equal. A row's glyph therefore sits 18 from the list's edge (10 inset + 8), and its label 44. |
| Secondary glyph (close, chevron, check) | chevrons, a check and a tab's badge **13**, the close and clear × **12** in a **16** round target, everywhere — Preview's menus and bars too. They are smaller but drawn with the same 1.25 line as the glyph beside them (§8.2), so they never read as a thinner set. Deliberately off the label ratio — these are not content, and sizing them like content gives a row three things all claiming to be the subject. |
| Dot indicator | **glyph ÷ 2.5** → 6. |
| Bar divider | Only in Preview's floating bars (the format bar, link card and table bar): **1 × 16** in `line`, 3 clear on each side. Docked bars — the titlebar, the terminal's bar, the PDF bar — group by space alone: items 2 apart, groups 8 apart. Never full height — a full-height rule turns a bar into a table. |
| Bar height | **tab height + 16** for the titlebar (44: 8 of air each side of a 28 control); **40** for every bar below it (`MonknotBar`: the terminal's and the PDF's, the sidebar and panel headers, the banners), 6 padding; a header over a list (the sidebar, Find in Workspace, Links) pads by the 10 list inset instead, so its title or monogram sits on the rows' glyph column and its last button ends on the list's edge. |

**Where the ratios stop.** Editor body text, PDF page content, image pixels and empty-state illustrations are not
chrome and follow none of this. Everything from the window's edge inward to the document does.

**Why this matters more than it looks.** If two rows can appear on screen at once and hold the same
kind of thing — a filename in a tab and the same filename in the sidebar — they must resolve to
identical numbers. Slightly different padding or glyph size on each makes one look smaller than the
other and the whole interface reads as miscalibrated.

---

## 7. Radius — five values and a capsule

| Value | Use |
|---|---|
| **2** | A mark rather than a container: Preview's drop line, a writing-assistance mark. |
| **6** | Small controls and nested cells: the 22 icon button, a segment, a key cap, a swatch, Preview's block handles, its code-language label and tooltip, the workspace monogram. |
| **8** | Every standalone control, no exception: the 28 icon button, push button, pop-up, field, tab chip, sidebar row, list row, badge, segmented track, popover row, stepper. |
| **12** | Container **and** floating layer: the document, terminal and Settings cards, grouped lists, popovers, menus, toasts, the outline's panel. Same value on purpose — they are one structural tier, and giving a menu a different radius than the card it visually replaces makes it look imported. |
| **16** | Sheet: modals, dialogs, full overlay panels. The only radius that reads as "in front of everything". |
| **capsule** | Toggle track, any pill, the outline rail's marks, scroll thumbs; a circle for a dot. A capsule is a *shape*, not a radius — never write half the height as a number, it breaks silently when the height changes. |

**Nesting: child = parent − 4, floor 6.** A 16 sheet holds 12 cards which hold 8 rows which hold 6
cells. Never nest equal radii — concentric corners at the same value look like a rendering error —
and never let a child be rounder than its parent.

---

## 8. Glyphs — Monknot's own set

Every glyph is drawn for Monknot: `MonknotIcon` names them by meaning, `MonknotIconArtwork` draws them,
`MonknotIconRenderer` renders them for the chrome, the PDF tools' cursors and Preview's page. No view
uses an SF Symbol; only the system's own menus and controls show the system's.

### 8.1 How a glyph is drawn

On a 20 × 20 grid, with three layers and one colour:

1. **One line**, round caps and joins. Its width is not part of the drawing (§8.2).
2. **A wash**: the same colour at 20 % inside every closed shape, so a glyph has a body and holds its
   place beside a label. A sign with nothing to fill — an arrow, a chevron, a plus — has none.
3. **At most one solid detail**, where it says what the glyph is: the fold of a page, the pupil of the
   eye, the pencil on New Markdown, the panel in the sidebar's window.

**Where one thing lies over another, the one below stops short of it** (`gap`, `hole`), as a strand does
in a drawing of a knot: the pencil over its square, the clip on the clipboard, the scissors' blades. Two
lines that cross at this size otherwise close into a blot.

**Keylines make the set one size.** A square tile is 15 across with its line, a circle 16, a page
13 × 16.4, a folder and a window 16.8 × 13.8; an open sign spans 13 to 15. A shape that looks small at
its keyline is the wrong shape, not a reason to enlarge it. Corners of a tile are 3.6, of a page 3.

**Draw the thing, not its name.** A glyph shows an object or a movement. The PDF's three letters are the
one exception: no object says PDF, and its readers look for the letters.

### 8.2 One size per place, one line everywhere

`MonknotGlyphSize` has a size for each place, the side of the square the glyph is drawn in; there is no
other:

| Place | Side |
|---|---|
| alone in a 28 button, in a segment | 19 |
| beside a row's, a tab's or a banner's label | 18 |
| beside a push button's label, a field's text or a status line | 17 |
| alone in a 22 button | 16 |
| a chevron, a check, a tab's badge | 13 |
| the × of a tab or a field | 12 |
| an empty state's illustration | 44 |

**The line is 1.25 in every one of them** (2 in an illustration), times the zoom. A glyph that is only
scaled draws a heavier line when it is large and a thinner one when it is small, and a bar then reads as
icons from two sets. Here the chevron, the tab's glyph and the bar button beside it are one weight.

All of it scales with the zoom factor. `MonknotIconArtworkTests` checks that every drawing stays in its
square and sits in its middle; `MonknotIconSetTests` renders every size at zoom 0.8, 1 and 2. Preview's
editor takes its glyphs from the same renderer at the same sizes (`MarkdownEditorIconAssets`).

### 8.3 Fixed glyph column

A glyph beside a label is the 18 column: its square is the column, whatever it draws
(`MonknotRowGlyph`), so labels start on one edge. **Never crop a glyph to its ink**: a page is narrower
than a globe, and the labels under them would step.

### 8.4 Vertical alignment

`HStack(alignment: .center)` in a fixed-height row centres the glyph on the label's capitals. In a row
set on its text's first baseline `MonknotGlyph` brings its own alignment guide, which does the same.

### 8.5 Horizontal spacing

`HStack(spacing: 8 * z)`, measured from the glyph's square, so the gap is the same whatever the glyph.

### 8.6 No glyph is nudged

A glyph that looks off in its place is off in its drawing: move the drawing in its square, and every
place is right. The disclosure chevron turns a quarter around its square's centre as a folder opens, so
an offset in one direction would become one in the other.

### 8.7 The set

One action draws one glyph wherever it appears, and no two commands in a menu share one. The pairs that
are easy to confuse:

- `sidebar` is the workspace's sidebar and nothing else; a PDF's navigator is `pageStrip`.
- `compose` makes a file (New Markdown, New File); `rename` edits a name in place, and Preview's link.
- `copy` has two sheets; `duplicate` adds a plus on the front one.
- `source` is the bare code sign, `code` the same sign on a tile: a file of code.
- `reload` is one arrow (a page, a terminal); `turnInto` is two.
- `link` copies a path or makes a link; `openLink` leaves the window; `pageLink` goes to another note.

**A file's glyph says what it holds** (`WorkspaceFileGlyph`, from the file's kind and name), the same
in a tab, a sidebar row, Recents, Quick Open and Find in Workspace, in its colour (§1.5):

| File | Glyph |
|---|---|
| Markdown note | `note`: a page with a fold and two lines |
| PDF | `pdf`: the page with a solid foot and its letters |
| Plain text: `.txt`, `.log`, `.rst`, README, LICENSE | `plainText`: a sheet without a fold, three lines |
| HTML, which Preview shows as a page | `webPage`: a globe |
| Code: source, scripts, notebooks, SVG, Makefile | `code`: angle brackets on a tile |
| Data: JSON, YAML, TOML, XML, plist, `.env` | `data`: braces on a tile |
| Table: CSV, TSV | `table`: a grid with its header |
| Image | `image`: hills and a sun |
| Video | `video`: a play triangle on a tile |
| Audio | `audio`: a waveform on a tile |
| Opens in its own app | `page`: the empty page |

Pages hold text, tiles hold everything else. No other file shows the Markdown page. Source and Preview
stay disabled, not hidden, for a file without a preview (§10.2).

A solid glyph is a state, in three places: `folderCurrent` for the active workspace, `pinned` on a
pinned tab, and `warningFilled` for a warning (a banner, a status line).

### 8.8 One colour per glyph

A glyph is a template: the foreground style tints the line, the wash and the solid together. Its colour
is a step of the ink ladder, or a file's colour. Never two hues in one glyph.

### 8.9 In the document and on the page

The page's own stylesheets draw from the set too: `MarkdownRenderService` hands them each glyph as a CSS
image made from its artwork (`MonknotIconArtwork.cssImage`), in Preview and in an exported PDF alike. No
stylesheet holds a drawing of its own.

- **Block handles**: `plus` and `grip` in a 16 box, `ink3` at rest. The grip is the one Settings ›
  Workspaces shows.
- **A toggle's triangle**: `disclosure`, 1 em, turning a quarter as it opens.
- **Keys beside a writing suggestion**: `tabKey`, `forward` and `deleteKey` at 13 on their caps, in both editors;
  "Esc" is written out.
- **A task's tick**: `check`, 0.75 em, its line the box's own 1.5 so it reads on the accent.

Outside the set are only marks that are not glyphs: the outline rail's capsules, whose length says a
heading's depth, the spinner, whose line is the set's, and a list's bullets and numbers, which are type.

### 8.10 Adding a glyph

Name what it means in `MonknotIcon`, draw it in `MonknotIconArtwork` with the keylines and layers of
§8.1, then look at it at 18 and 19 points beside its neighbours, light and dark, before anything else: a
drawing that reads at 200 points often closes at 18. Reuse a shared shape (the page, the tile, the
window, the folder) before drawing a new one.

---

## 9. Zoom — one factor, the whole workspace

⌘+ / ⌘− / ⌘0 change the workspace zoom (`Monknot.zoomScale`, handed to every view as `zoomScale`).
**Every** metric in the window is a function of it: titlebar, tabs, sidebar rows, glyph sizes and their line,
gaps, paddings, radii, outline rail width and dash lengths, and all document text — except what §9.4
lists. Text in the chrome also follows Settings › Appearance › UI font size: base × zoom × (UI font
size ÷ 16, held to 0.875–1.25). Boxes and glyphs follow zoom alone, and every size in this document
is at the default 16. Chrome and content move together, so the window keeps one proportion.

Zooming only the body text is the usual mistake — 125% prose under an unchanged 44pt titlebar makes
the chrome look borrowed from another app.

### 9.1 Steps, not continuous

`0.8 · 0.9 · 1.0 · 1.1 · 1.25 · 1.5 · 1.75 · 2.0`

Discrete, so every level has been seen by someone. A continuous slider guarantees levels where a
13pt label rounds to 13.4 and every sidebar row sits on a different subpixel. ⌘0 returns to 1.0. The
level is one for the app (`WorkspaceZoomPolicy.supportedLevels`), shared by every window and kept
across launches.

### 9.2 Never `.scaleEffect`

Derive every number and lay out normally. **Never wrap the window in `.scaleEffect(zoom)`.** It
rasterises text at 1× and resamples it, so labels go soft; it scales 1px hairlines into 1.25px grey
smudges; and it leaves hit rectangles at their unscaled size, so buttons stop matching where they
look.

### 9.3 Rounding

- Box metrics → whole points: `h = round(30 * z)`
- Type → nearest half point: `size = round(13 * z * 2) / 2` (SF Pro has real optical sizes; a half
  point is the finest step that still lands cleanly)

Round **once**, at the point of use, from the base number in the scale table. Never chain roundings —
`round(round(30*z)/3)` drifts.

### 9.4 What does not scale

The traffic lights themselves (the system owns them; their inset follows the sidebar's glyph column,
which does scale, §10.1), and the 64 reserved for them · the window corner radius · the 6 gaps between
cards and the cards' radius 12 · every 1 pt
hairline (`line`, `line2`, `cardring`, elevation rings stay 1 pt at every zoom, because a border is a
boundary rather than an object) · shadow blur and offset, for the same reason · focus rings stay 3 pt.

### 9.5 Titles stay in proportion

Preview's prose is the code size × 14⁄13 (14 at the default 13) and its h1 1.875 em of it, about 26
at 1.0. Both scale with the same factor as the chrome, so the ratio between a tab label, body text
and a heading is constant. **Nothing is clamped** but the UI-font factor above. A clamped element is exactly what makes
a zoomed interface look unbalanced, because it silently changes the proportion the eye is using to
judge everything else.

### 9.6 Outline rail under zoom

Every number in §10.5 scales: the rail's 38 column, its 12 slots and their 4 floor, its 380 bound,
the marks' lengths and their 2 thickness, and the panel's width, rows and bound. A slot shrunk to fit
is not rounded, so a long outline keeps its 380; the marks inside it are still whole points thick.
At 2.0 the 380 bound is 760, which most cards cut to their height less 12 above and below.

### 9.7 Floor, and the pages that zoom on their own

At 0.8 a row is 22pt, its glyph 14.5pt and its label 10.5pt — the floor. Below that macOS hit-target guidance
breaks before the type does, which is why the scale stops there rather than at a smaller type size.

**A PDF, an image and an HTML page zoom on their own.** They have a size of their own, so over one of
them ⌘+, ⌘− and ⌘0 zoom the **page** and leave the workspace alone, and the workspace's zoom leaves the
page alone. The keys go to the page that has keyboard focus, or to the one the window shows while focus
is in the sidebar or a field; in a text editor or the terminal they zoom the workspace
(`MonknotPageZoomCommand`). Zoom is therefore two independent values: the PDF bar's zoom pop-up and the
HTML page's control (§10.9a) show the page's; View › Interface Zoom and Settings › Editor › Interface
zoom the workspace's. Each document keeps its page's zoom.

Everything else zooms with the workspace — including **every page of Settings**, not just the editor.

---

## 10. Layout — the shell

### 10.0 The frame and the cards

```
┌──────────────────────────────────────────────────────────────┐
│ ● ● ●  ⊟  ← →   [ Tab ]  Tab   Tab                [≡|◉]  ⊞   │  titlebar, chrome
│ ▣ Workspace ⌄  ⌕ ✎╭───────────────────────────╮ ╭──────────╮ │
│ › Notes          │                           │ │ terminal │ │
│   Product brief  │        document card       │ │   card   │ │
│ Settings         ╰───────────────────────────╯ ╰──────────╯ │
└──────────────────────────────────────────────────────────────┘
```

The window is one `chrome` tone: the titlebar, the sidebar and the gaps. The document sits on a
**card** — `surface`, radius 12, a `cardring` hairline, no shadow — and so does the terminal when it
is open. Nothing else draws an edge: there is no rule under the titlebar, beside the sidebar or
around the terminal, because the cards' edges are the seams.

Every gap is **6**: between the sidebar and the document card, between the cards, and between a card
and the window's trailing and bottom edges. The sidebar's content runs on through its gap to the
document's card, so its rows end 10 from the card as they start 10 from the window, and its thumb
stands beside the card. `WorkspacePaneLayout` (MonknotCore) is the arithmetic behind all of this: one
window width always gives one layout. The gap before an open pane's neighbour is that pane's divider.
It draws nothing at rest; under the pointer, a 1 pt hairline down the
middle of the gap (`ink` 28 %, 42 % while dragging) shows what will move. Never `accent`. The card's
top edge meets the titlebar, 8 below the tab chips.

Settings uses the same frame: its sections on `chrome`, the page on a card inset 6 from the trailing
and bottom edges.

### 10.1 Titlebar, 44 tall

Left to right: traffic lights + sidebar toggle + back/forward │ **tab strip** │ flexible gap │ a
spinner slot (18, empty when idle, so nothing moves when work starts) │ the find field while ⌘F is open
│ view mode │ terminal toggle. While the sidebar is open the tab strip starts on the document card's leading
edge, so the first tab sits over the card it shows, and it follows the edge as the sidebar slides;
with the sidebar closed it follows the navigation buttons. No divider separates the groups: items
sit 2 apart (back and forward) and groups 8 apart.

The titlebar's edges sit on the columns below them, so nothing in it floats free of the layout. The
close traffic light's coloured edge starts on the sidebar's glyph column (list gutter 10 + row
padding 8 = **18**), level with the workspace badge and the rows' glyphs, and about as far from the
window's left edge as from its top (16). The terminal toggle ends over the terminal bar's buttons
(card margin 6 + bar padding 6 = **12**), so its glyph stands in the column of the bar's close
button; its ink then sits 18 from the right edge, matching the left. Both follow workspace zoom as
those columns do (`MonknotMetrics.titlebarLeadingInset`, `titlebarTrailingInset`). Move the native
traffic-light trio as one group so its macOS inter-button spacing remains unchanged, and put it back
in the same pass whenever AppKit lays its titlebar out (`WindowChromeConfigurator`).

Every part of the titlebar that is not a control drags the window, and a double-click there does what
System Settings says (zoom, minimize or nothing). In full screen the window buttons leave the titlebar
and the row closes up over their place. The window gets as small as 488 × 360, the sidebar at its
minimum beside the document at its own, so it fits a third or a quarter of a small screen; under
that the sidebar steps aside.

Navigation leading, document actions trailing, as a macOS window's toolbar orders them. **Exactly
two affordances right of the gap.** There is no ⋯ overflow: anything that would land in one belongs
in the menu bar, where macOS already indexes it for Help search.

Tabs live in this single 44pt bar. There is no second bar and no centred workspace title — the
workspace name appears only in the sidebar. Outline is the rail, not a button. Export is a File menu
item (Export PDF…, in Print's place, with no shortcut; ⌘P is Quick Open).

**Ceiling:** never more than two icon affordances right of the tab strip. Hitting the ceiling means
the next command goes to the menu bar, not into the window.

The in-document ⌘F surface is find-only and one field (§5.7): the search glyph, the query, Match
Case and Match Whole Word, the result count in 12 `ink3` tabular figures, previous/next and close,
all small buttons inside it, with no rule. Replacement belongs only to Find in Workspace in the sidebar.
Inspect Links remains an ⌥⌘L menu command and appears in the Markdown source editor's native
context menu; it is never a titlebar affordance. In a row under 640 wide the open find bar takes the
tab strip's place: a scrap of a tab beside it says nothing and would push the navigation buttons.

**Menus.** A command that shows or hides something says which it does now (Show Sidebar, Hide
Sidebar), never "Toggle", and panes, panels and split views are in View. ⌘W closes what is in front:
the tab, or a window without tabs, Settings among them; ⇧⌘W closes a window with its tabs.

### 10.2 Markdown mode cluster

The trailing controls read as one set because they share every number: 28 tall, radius 8, no
border, 8 between them (a group gap), no divider. Left is the two-cell view-mode segmented (`source` /
`preview`) on its track; right is the terminal toggle. Nothing in the cluster has a fill except the
track and the selected segment's chip. **If one of them needs a different height or a border, it does
not belong in the cluster.**

**View mode is two cells: Source and Preview.** A side-by-side editor is a *window arrangement*, not
a view mode — it belongs in the View menu (Show Split Editor, ⌘\), not in a control whose other
cells switch how one pane renders.

**Disabled, not hidden.** For PDFs, images, video, audio and plain text the view-mode control takes
the disabled treatment of §5.1: `ink4` glyphs, its track at half strength, and no selected cell. Controls
never appear or disappear between file kinds — the toolbar must not reflow.

**No Markdown toolbar row.** Nothing docks between the titlebar and the document in any view mode, so
switching view mode never moves the document. Preview formats from surfaces that float over the text
it acts on (§10.10); Source formats from the keyboard (⌘B ⌘I ⌘E ⌘K ⇧⌘7 ⇧⌘8). The word count sits in
the editor's bottom-trailing corner: 12 `ink3`, tabular digits, on a `surface` capsule, inset 14 × 10;
its help text gives lines and words. An empty note shows none.

### 10.3 Tab strip — hug, cap, scroll

One tab for files and terminal sessions (`MonknotTab`). Geometry: 28 tall, radius 8, 3 between
tabs, strip inset 3 inside the titlebar, no dividers. On the chrome the active tab is a **chip**
lifted out of it — `chip` fill, a 1 `chipring` hairline and in light themes the one-point `chipseat`
(§5.5); inside a card (the terminal) it takes the neutral `selected` fill, as a selected row does.
Other tabs have no fill at rest and no border; the label rests at `ink2` and the glyph at `ink3`, both
`ink` under the pointer and while active. A file with a colour keeps it in every state (§1.5).
Content: `10 padding · 18 kind glyph · 8 gap · 13 label · 10 padding`, then an 8 gap and a 13 badge for
a pinned tab (`pinned`, `ink3`) or a file missing on disk (`danger` triangle).

- **Width:** hug the label, cap at **220 outer**. No minimum, no floor, no shrinking. A tab is the
  same width with thirty open as with two, so the strip the user learned stays put. No slot is
  reserved: close appears in the glyph's own column, so nothing shifts when the pointer enters.
- **State in the glyph column:** an unsaved file carries a 6 pt `accent` dot on its glyph's corner,
  knocked out of the glyph's strokes; while saving the glyph is a 12 spinner, and a failed save a
  `danger` triangle. A sidebar row draws the same mark (`MonknotDocumentGlyph`).
- **Scroll:** horizontal scroller. Two-finger horizontal, ⇧-wheel **and a plain mouse wheel**
  scroll it: each vertical wheel notch over the strip moves it sideways. A trackpad's vertical
  swipe over the titlebar does nothing, and nothing over the strip is **ever** forwarded to the
  document. Momentum and rubber-band come from the platform scroller — do not reimplement them. No
  scrollbar is drawn: the strip is the titlebar's row of 28 tabs, and a bar would crowd them.
- **Reveal:** activating, opening or restoring a tab scrolls it just inside the strip by the
  **nearest edge**, clear of the edge fade. **Never centre it** — re-centring moves every other tab out
  from under the pointer, so the tab you meant to click next is somewhere else. If already fully
  visible, nothing scrolls.
- **Edge fade:** 24pt fade to `chrome` (to `surface` in the terminal card), holding near-opaque
  for its outer third, present on a side only while content remains that
  way, cross-fading over 120ms, non-interactive so the tab beneath stays clickable. **This is the
  only overflow affordance** — no count pill, no chevron, no menu.
- **Truncation:** only when one name alone exceeds 220. Then middle-elide the basename and keep the
  extension whole — `planting-vege…onth.md`. Head says what it is, tail says which one; tail
  truncation makes `Untitled 4` and `Untitled 5` identical. Two tabs that would still render the
  same label get the minimal distinguishing parent folder, applied only to those two. Ellipsis is
  U+2026, never three periods.
  **The app computes the elided string.** Never leave the label to the framework's default tail
  truncation — that can only clip the tail and would append a second ellipsis to an already
  middle-elided string, taking the extension with it.
- **Close:** a 12 × in a 16 round target, `ink2` → `ink` with the `hover` fill under
  the pointer. It takes the glyph's place while the pointer is over the tab, active or not, and VoiceOver reaches it as the tab's named action. ⌘W closes the
  active tab.
- **Opening:** a file the user makes or asks for — New Markdown, New File, Daily Note, the starter
  README — opens in a tab of its own and shows, even after every tab was closed
  (`WorkspaceStore.requestDocumentOpen`). A strip the user emptied stays empty through a reload or a
  rescan.
- **Reorder:** drag a tab along the strip: 4 pt starts the drag, as in the sidebar; the dragged tab
  stays at 35 % (a 120 ms fade) and the others make room at once.
- **Pinned:** sits left of the unpinned run and scrolls with everything else. Pinning is about order
  and session persistence, not about staying on screen. A pinned tab never closes by accident: in
  close's place it shows the struck-through pin of Unpin Tab in the same target, which unpins it; ⌘W
  leaves it open and moves to the most recently active unpinned tab (nothing, when every tab is
  pinned). Its menu's Close Tab closes it, and Close Other Tabs closes only unpinned tabs.

Do not add compression tiers, width floors, condensed icon-only chips, least-recently-used overflow
lists, hidden-count pills or overflow menus. They are several mechanisms for what one scroller does,
and they share one defect: the tab you were reading changes size or vanishes because you opened
something unrelated.

### 10.4 Sidebar

Width 240 on a first window, 196 at least. Header 40: the workspace **monogram** (the name's initial,
10.5/600 `onaccent`, on an 18 `accent` tile of radius 6) in the rows' glyph column, the name 13/600 on
their text edge and a 13 chevron beside it, which open the workspace switcher; then Search
Workspace and New Markdown, two regular icon buttons 2 apart. · row 28 · list inset 10, 4 above the first row · no gap between rows · 14 indent
per depth · disclosure chevron 13 · Recents group · footer row 28, Settings only, with no rule above
it. The sidebar is part of the frame: `chrome`, no edge line.

Rows are the **row primitive** (§0), on purpose.

**One glyph per row.** A folder's disclosure chevron (13, centred in the column, turning 90° over
120 ms, instantly with Reduce Motion) sits in the 18 glyph column, and folders carry no
folder glyph. Files use their kind's glyph (§8.7) in the same column.
Names at one depth therefore share a left edge, and a child steps right by exactly the 14 indent.

Label 13/400 at `ink2` and glyph at `ink3` at rest — the same ladder as tabs, menus and Settings —
both `ink` on hover, press or selection, on the `selected` fill while selected (§1.4). A file with a
colour keeps it in every state (§1.5). An unsaved file carries the tab's
dot on its glyph (§10.3). Quiet Sidebar takes a fifth off each opacity, once, never below 52% light /
48% dark.

**Only the rows in view exist** (`SidebarTreeViewport`), so a folder of thousands of files opens like one
of ten. A row's place is arithmetic (`SidebarRowLayout`): every row has one height, and nothing in the
tree may take another. The tree comes back where it was when Find in Workspace closes.

**Find in Workspace** takes the tree's place and nothing else moves: the header stays, its search button
now the × that closes it, where the pointer already is. Below it the query field in the 10 inset, then,
once there is a query, one 28 row: what was found on the rows' glyph edge (12 `ink3`, "89 in 4 files",
"5 matches" in one), and Copy, Match Case, Match Whole Word and Replace as small buttons ending on the
list's edge. Replace opens its field, its scope and its button between the field and that row. No title,
no rule and no label says "search": the field with its glyph does.

Results are one list of 26 rows (`WorkspaceSearchLayoutPolicy.rowHeightBase`, one height so a long list
knows its length). A file is its glyph, its name at 13 and its folder in 12 `ink3`; its matches sit on
its name's edge in 12 `ink2`, each line cut between words with the match marked, and without the
Markdown marker that starts it (`WorkspaceSearchSnippet`). A PDF's match ends with its page. A file's
count shows only where the list stops short of it ("50+"), and a line number never: the rows are there to
count, and a number names no place in a note being read. Files left out for their size are named in one
12 `ink3` line under the results.

Text results show at once and each PDF's when its text is read, in the order the files have in the
whole result. While files are read a spinner stands in for the field's glyph; the row says what is being
read ("Reading 3 PDFs…") only until something is found, and never a percentage. Rows
hold still while others arrive above them: the row under the pointer, or the first in view once the
list is scrolled. The selection stays on its result, the status line keeps one height so the list below
never moves, and another query's results start at the top. The results of the query before stay, dimmed,
until the new ones have something to show.

**The workspace switcher** is a list popover (§5.9), 232 wide, so it ends 4 inside a 240 sidebar, 4 below
the header row and 6 outside it: its monograms sit on the header's. Each row is a workspace's monogram
(`MonknotMonogram`) and its name at 13 `ink`; the open one's tile is `accent`, the others' neutral. The
letters tell the rows apart where a column of folders says nothing. The folder a workspace is in shows,
in 12 `ink3`, only beside a name another one has too; the whole path is the tooltip, and the ⌃⌘ numbers
are in the File menu and Settings. Remove, a small button, shows on the highlighted row and under the
pointer. Then a separator, Add Workspace… and Manage…. It opens with no row highlighted (with Full
Keyboard Access, on the first it can open); ↑ ↓, typing a name and ↩ open another workspace from the
keyboard, and ⌫ removes the highlighted one (§5.9). Past nine workspaces the list scrolls.

**Selection.** The tree's selection is the items it picked — a clicked folder, or files and folders
picked with the keys, ⇧ or ⌘ — or else the open document. Clicking a
folder selects it, opens or closes it and gives the tree keyboard focus, without closing the open
document. Clicking a file, in the tree or in Recents, opens it and keeps keyboard focus in the tree, so
⌘C, ⌘X, ⌘V, ⌘D and ⌘⌫ act on the file, never on its text; a click in the document starts typing, and so
does ⌘↓ (below). A click on the empty space below the rows gives the tree keyboard focus and selects
nothing (with ⌘ or ⇧ it only takes focus). New Markdown, New File, New Folder and Paste put items in the
selected folder, or the selected file's folder, or the root when nothing is selected; the empty tree's
menu and files dropped from another app onto empty space act on the root. A created
or pasted item is selected and its folder opens; files pasted or dropped in from elsewhere open their
folder. The selection follows a rename or move, clears when the items it holds are removed outside
Monknot (of several, the rest stay), and clears when the workspace changes;
open folders stay open when renamed or moved. Nothing is selected after the selection goes to the
Trash, or after the open document leaves the workspace: the tab beside it shows, as when its tab
closes, but the tree selects it only once the user picks it.

**Several items.** ⌘-click adds an item to the selection or takes it out; ⇧-click selects the rows from
the anchor — the item last clicked or ⌘-clicked — to the one clicked, across open folders, in place of
the rest. Neither opens a file or a folder; a plain click selects that row alone again. Selected rows
next to each other share one `selected` fill, its corners square where they meet
(`MonknotListRowButtonStyle.joinsSelectionAbove`), so a run reads as one block. Everything that acts
on the selection acts on every selected item, one inside another selected folder going with it:
⌘C, ⌘X and ⌘V, ⌘D, ⌘⌫ (refused, moving nothing, while any of them has unsaved changes), a drag, and
a row's menu when that row is one of them — a row outside the selection acts on itself alone, as
its held open state shows. Several items moved, copied or duplicated at once are one step of
Edit › Undo (Undo Move 3 Items), and the copies come out selected. Closing a folder (←, ⌘←, Collapse
All Folders) takes the selected items inside it out of the selection, so nothing ever acts on an item
the tree does not show; when none is left, the row that holds the last one picked is selected.

**Keys.** While the tree has focus (`SidebarView.handleTreeKeyDown`, `SidebarSelection`):

- ↑ ↓ select the row above or below, and with ⇧ extend the selection from its anchor; Home and End go
  to the first and last row. None of them opens anything, so a held arrow never fills the tab strip.
- → opens a folder, then selects its first item; ← closes an open folder, otherwise selects the folder
  holding the item. With ⌥ they open or close the folder and every folder inside it; ⌘← closes every
  folder. ⌘↑ selects the folder holding the item; ⌘↓ opens the selected files, the lead's tab last,
  and opens the selected folders. A document shown for typing (Markdown in Source or Preview, text,
  or a source beside its preview) then takes keyboard focus, once it has loaded and shows, unless
  focus moved meanwhile; any other file leaves it in the tree. ⌘A selects every row shown.
- Typing a name selects the first row from the lead on whose name starts with what was typed within a
  second (case and accents ignored, Space only once a name has started).
- Return renames the one selected item, ⌘D duplicates and ⌘⌫ moves to the Trash what is selected,
  once per press however long the key is held, and only items a row shows selected: collapsing a
  folder hands the selection (the open document's too) to the folder's row, and a selected item
  removed outside Monknot leaves nothing selected rather than its folder. ⌘Z and ⇧⌘Z undo and redo
  the last move, copy or Move to Trash (Moving files, below). With the editor, terminal or a field
  focused, all of these stay theirs.

**Row menus.** Folder and file rows start with New File and New Folder (in the folder, or beside the
file), then Rename and the location items, then Copy, Cut, Paste and Duplicate, then Move to Trash.
Paste is enabled only while the clipboard holds something to paste. The empty tree's menu ends with
Collapse All Folders, enabled while a folder is open.

**Moving files.** Dragging a row moves its item, or every selected item when the row is one of
several selected; the whole drag is designed, frame by frame (`SidebarDragSession`):

- **Start.** 4 pt with the button down starts a drag; anything shorter is a click, which opens the
  file as it always has.
- **The row and its copy.** The row stays where it is at 35 % (a 120 ms fade); a copy of it — its glyph
  (`folder` for a folder) and name on `surf2`, radius 8, `e2`, 28 tall, at most 240 wide — lifts off in
  place and rides under the pointer, the name kept under it. For several items the copy reads "3 Items"
  beside the copy glyph, every row they come from dims, and they move one after another, a move that
  would rewrite links asking first.
- **The target** is a folder: a folder row, or any row inside an open folder, means that folder; a file
  at the top level or the empty space below the rows means the workspace root. The folder's row and its
  open rows tint `accsoft` as one region, on the row radius inside the list inset (the whole tree for
  the root): the place it lands, not a line between rows, since the tree sorts itself. A new target
  cross-fades with the last over 120 ms; nothing slides.
- **Not here.** The folder it is already in (every dragged item, for several), a dragged item itself,
  or a folder inside one tint nothing, and a drop there changes nothing. Over the sidebar's header the list scrolls rather than targeting.
- **Option** copies: the cursor takes the system's copy badge and the row returns to full strength,
  because it stays; the folder it is in becomes a target, where the copy is a duplicate beside it.
  Letting go of Option makes it a move again.
- **Spring-loading.** Resting on a closed folder for the system's spring-loading delay (0.5 s unless
  changed in Accessibility; none when it is off) opens it, the chevron turning as a click turns it.
  Folders the drag opened close again unless the drop lands in them.
- **Auto-scroll.** Within one row of the list's top or bottom edge, and beyond it, the tree scrolls:
  from nothing at the zone's inner edge to 12 rows a second at the edge. The target updates under a
  pointer that holds still.
- **Landing.** The destination opens, the tree scrolls the item into view by its nearest edge, and its
  row holds the `accsoft` tint and lets it go over 900 ms (none with Reduce Motion). A moved file is
  not opened and the selection stays where it was; a copy is selected, as Duplicate selects it. A move
  that would rewrite links asks first (Update Links Before Moving?), and the landing waits for it.
- **Esc, or a drop on no target**: the copy glides back to its row on the pane motion (240 ms) and the
  row returns to full strength. Nothing changes on disk.
- **Out of the sidebar** the drag becomes a system file drag with the same copy as its image: the
  terminal types the path, Source and Preview link the file, Finder copies it — never moves it out of
  the workspace. Brought back over the tree, it targets as a drag from Finder does.
- **From Finder** (or another window): the same targets, tint, spring-loading and refusals; files from
  outside are copied in, files already in the workspace are moved.
- **Undo.** Edit › Undo takes back the last move, rename, copy or Move to Trash made in the sidebar —
  a drag, an Option-drag, Cut and Paste, Duplicate, a drop of items already in the workspace, or ⌘⌫ —
  as one step named for it: Undo Move “a.md”, Undo Duplicate “a.md”, Undo Move 3 Items, Undo Move
  “a.md” to Trash. Redo makes it again, and a new move or copy ends what Redo held. Undoing a move
  puts the item back and the links the move rewrote back as they were, without asking again; undoing
  a copy moves the copy to the Trash; undoing Move to Trash brings the items back from the Trash to
  the names they had, selected. ⌘Z and
  ⇧⌘Z reach it with keyboard focus anywhere but text (Source, Preview, a field), the terminal and a
  document view (a PDF, an image, the player), which keep their own undo, so typing's undo never moves
  a file (`monknotUndoCommandDestination`). Of a move and a workspace Replace All, the newer is undone
  first, and an older Replace is never undone — not from text either — while a newer move or copy
  waits to be undone: Replace's undo writes its notes back by path. Moving, renaming or trashing one of
  those notes, or rewriting its links, ends the Replace's undo. Before it acts, the step checks that
  the disk still matches what the operation left — the item is where it put it, nothing has taken the
  name it goes back to, every rewritten note holds the text the move wrote, a copy is as it was made —
  and otherwise changes nothing and says why; it never overwrites. Such a step leaves the history,
  since the disk no longer matches it. One that would rewrite or trash unsaved text, or leave a link in
  unsaved text pointing where the item no longer is, waits until that text is saved. A copy, transfer
  or Move to Trash of several items that fails part way can still undo what it made. What goes back
  lands as a drop does: its folders open, it scrolls into view and its row holds the tint. Files
  copied in from outside the workspace stay, and an item emptied from the Trash cannot come back
  (the step says so). The history is the window's, ends when its
  workspace changes, and keeps at most 50 operations and 16 MB of rewritten notes; a move that rewrote
  more than that cannot be undone, so the history ends there rather than skip past it
  (`WorkspaceFileOperationHistory`, `WorkspaceStore.undoFileOperation`).

**Recents** is a collapsible group between the tree and the footer, 6 below the tree: the chevron in
the glyph column and a group header (§4.3), with no count, which would change with every file opened
and help with nothing. Its entries are file rows one level in, whose
menu is Open and the file row's location items, and they follow a rename or move. It never
grows past a third of the sidebar; the tree keeps the rest. It is a jump list and never marks a
selection.

**Names.** A name that does not fit is cut at its end, the ellipsis last, as VS Code cuts it:
`Weekly plan for the n…` (`MonknotRowName`). While the sidebar changes width the letters before the
ellipsis neither move nor change, and nothing is drawn after it. Never cut a row's name in the middle
or keep its extension: both redraw letters with every point of width. The glyph shows a file's type
and the tooltip its whole path.

**Dividers** (sidebar and terminal alike). A divider follows the pointer between its pane's limits and
stops where the document and the other pane would go below their minimums; a drag never closes or
opens the other pane. Dragged past half its pane's minimum, it closes the pane, and back again opens
it, in the pane motion (§11). A closed pane has no divider: the window's own edge is there, for
resizing the window. VoiceOver reads a divider as a splitter with its width, which it can change.

Too narrow a window hides a pane and a wider one brings it back at its width. The document gives way
first, down to its minimum of 280, then the terminal, then the sidebar.

**Toolbar buttons always act.** When the window cannot fit the document and both side panes, the pane
shown last stays and the other steps aside: its button reads closed, and it returns on its own once the
window is wide enough or the pane that displaced it closes. If not even one pane fits beside the
document (high zoom in a small window), the button beeps rather than doing nothing.

### 10.5 Outline rail

A column of marks at the document's right edge, one per heading, and a panel of the headings beside
it while the pointer or the keys are on it (`MarkdownOutlineRail`). Present whenever a Markdown
document has two headings or more and Settings › Editor › Outline beside notes is on; no toolbar button.
In a long document it stays a compact column, so the page shows around it and every heading can
still be pointed at.

- **The rail:** a 38 column, 10 clear of the document's scroll lane, centred on the card. One slot
  per heading, **12** tall; past **380** tall (a pop-up's bound, §5.8) the slots shrink so the rail
  stays 380, down to **4**; past that the rail runs the card's height less 12 above and below, and the
  slots share it. It never scrolls: every heading keeps a slot on screen. Only the column itself takes
  the pointer; the card above, below and beside it keeps its clicks.
- **Marks:** capsules **2** thick, trailing edges together, **16 / 12 / 9 / 6** long by depth below the
  document's shallowest heading (a document that starts at `##` draws those 16). `ink3` at rest; the
  current section `accent`; the highlighted heading `ink` and **24** long, at once (§5.6).
- **The panel:** the context menu's surface (`surf2`, radius 12, `e2`, the 6 list inset), 8 left of
  the rail and centred on it, never closer than 12 to the card's top or bottom. **232** wide; a longer
  title widens it, up to **320**, and never past the card. As tall as its rows, at most **380**; past
  that it scrolls under the chrome lists' thumb (§5.7). No header and no line numbers: the rail says
  what it is, and Go to Symbol (⇧⌘O) has the line numbers.
- **Rows:** menu rows 30, 1 apart, 13 `ink` labels, 14 per depth up to three, truncated with the full
  title and its line on hover. The highlighted heading is the one highlight. The current section
  carries the rail's accent mark, 12 × 2, at its row's end, in a slot every row keeps so the mark never
  moves a title: marked by its mark, never a second fill (§5.6).
- **Opening:** the pointer's mark answers at once; the panel opens once the pointer has stayed on the
  rail **200 ms**, so crossing the rail on the way to the scroll bar opens nothing. It grows in from
  the rail as a menu does (§11). Full Keyboard Access focus on a mark opens it at once.
- **Scrolling:** the panel opens with its highlighted heading centred, never showing its top first.
  Moving along the rail, or the keys, moves the highlight and keeps it in view with the least scroll,
  6 clear of the panel's edge, at once, so it never trails the pointer
  (`MarkdownOutlinePanelScroller`); the thumb shows while it moves. The pointer's own row in the panel
  takes the highlight and never scrolls the list.
- **Choosing and closing:** a click on a mark or a row jumps to its heading and the panel stays while
  the pointer is on it. Leaving the rail and the panel closes it after 100 ms, so the trip from one to
  the other never does, in a 90 ms fade; the rail goes back to rest at once.
- **Keys:** with Full Keyboard Access, Tab moves through the marks and Space jumps; the panel's rows
  are not in the key loop, so focus never lands on a row that leaves with the panel.
- **VoiceOver** reads the rail as "Document outline", each mark as "Go to heading: …" with its level
  and line, and the current section as selected.

### 10.6 Terminal panel

The terminal sits on its own card (§10.0), on the document's `surface`. Its header is the card's bar
(`MonknotBar`): 40 tall, 6 padding, no divider. Expand, New Terminal and Hide Terminal Panel are
regular icon buttons 2 apart, set 8 from the session scroller and outside it, so adding a session
never moves them.

**Sessions are tabs** (§10.3, inside a card): 28 tall, hugging the terminal glyph and the session's
number in 13/400, the active one on the `selected` fill. **No session name** — four tabs all reading
"zsh" identify nothing. The number is what tells them apart.

Run state tints the glyph, the only coloured element in the header:
`ok` running · `danger` failed to start or exited non-zero · otherwise the tab's own ink (`ink3` at
rest, `ink` when active or hovered).

Close kills the session: the tab close button takes the glyph's place under the pointer, as on a
file tab. The strip scrolls like the tab strip, mouse wheel included, with the same 24pt fades, to
`surface`; being clipped by the panel edge is correct.

**The screen belongs to the session.** Hiding the panel or switching sessions keeps the scrollback,
the alternate screen, mouse modes and the scroll position exactly as the program left them. A program
that reports the mouse (vim, less, any full-screen program) scrolls as far per wheel flick as plain output does.
The scroll bar is the shared thumb (§5.7) at its resting strength.

The header order is session scroller → fullscreen → new session → close panel, set apart by space.
Fullscreen is the regular button with the diagonal arrows (sized as a picture, §8.2): they point out when docked
and in when expanded. The control temporarily covers the
document area while leaving the titlebar and left sidebar in place. The
document stays mounted, the terminal's divider goes, and the button shows its state by its
arrows alone (§1.3). Restoring returns to the exact pre-expand terminal width. Closing the
panel clears fullscreen, so reopening uses the docked width. ⌃⌘↩ toggles fullscreen; Escape does
not.

### 10.7 Scale table — every box and glyph at 1×

Glyph size and box size are two different numbers and both are fixed. **A glyph is never sized to
fill its box.** Glyphs are given below by the side of their square (§8.2); what is drawn in it spans
about three quarters.

| Region | Metrics |
|---|---|
| Frame | gaps 6 · cards radius 12, `cardring` 1 · card top 8 below the tab chips |
| Titlebar | bar 44 · edges 18 leading (sidebar glyph column), 12 trailing (terminal bar's buttons) · traffic light 12 · icon button 28 box / 19 glyph, no border · segmented 28 outer (24 cells + 2 padding on a track) / 19 glyph · items 2 apart, groups 8 · strip inset 3 · 3 between tabs |
| Tab | 28 · padding-x 10 · kind glyph 18 · gap 8 · label 13/400 · close 12 in 16, in the glyph column on hover (a pinned tab's struck-through pin unpins) · unsaved dot 6 on the glyph · pin or warning badge 13 · max width 220 · no minimum |
| Bar | 40 · padding 6 (10 for a header over a list) · 28 controls 2 apart, groups 8 apart · no rule (terminal, PDF, panel headers, banners) |
| Sidebar | width 240 (196 minimum) · header 40: monogram 18 (radius 6, initial 10.5/600), name 13/600, chevron 13, search and New Markdown 28/19 · row 28 · padding-x 8 · disclosure chevron 13 or file glyph 18 · gap 8 · label 13/400 · indent 14 · list inset 10, top 4 · no gap between rows · Recents header: chevron, group header, count 12 · footer 28 |
| Context menu | width 232, up to 320 (at least its control's) · list inset 6 · row 30, 1 apart · glyph 18 · gap 10 · label 13 `ink` · separator `line2` 4 inside the inset, 6 each side · no shortcuts · radius 12, `e2` · a control's menu 4 below it · a pop-up's check 13 `ink2` at the row's end, its values at most 380 tall, then scrolling under the 4 / 6 thumb in a 9 lane |
| Outline | rail 38, 10 from the scroll lane, centred · slot 12, shrinking to keep it ≤ 380, never under 4 · marks 2 thick, 16 / 12 / 9 / 6 by depth, 24 highlighted · panel 8 left of the rail, 232 – 320 wide, ≤ 380 tall, the 6 inset, rows 30, 14 per depth, current mark 12 × 2 · opens after 200 ms on the rail, closes 100 ms after the pointer leaves |
| Popover | `surf2`, radius 12, `e2`, no arrow · 4 below its control (above where the screen ends) · list: the 6 inset, 6 outside its control · strip: the 6 inset, cells 28, 2 apart, swatches 16, the current one ringed · form: padding 12, rows 10 apart, controls 8 apart · switcher 232, Text Style 248 |
| Sidebar drag | start 4 · source row 35 % · copy 28 tall, ≤ 240, radius 8, `e2`, glyph and name · target region `accsoft`, radius 8 · auto-scroll zone one row, ≤ 12 rows/s · landing tint 900 ms |
| Menus | list inset 6 · row 30 (34 in an overlay), rows 1 apart · glyph 18 · gap 10 · label 13 `ink` · detail 12 `ink3` · group header 12 `ink3` · separator `line2` 4 inside the inset · overlay header 44, an error line 32 |
| Preview editing | format bar: 28 buttons / 19 glyph, 2 between, 4 padding, dividers 1×16, block selector label 13 with a 13 chevron; a callout's title the same · menus: width 272 (232 for Turn Into, callout kinds, table actions and languages), list padding 6, row 30 / 18 glyph (or a 12/600 `H1` tag), gap 10, label 13 on a 1.35 line, hint 12 rounded `ink3`, section header 12 `ink3` sentence case, submenu chevron and check 13, at most 380 tall; a menu of plain names (languages) has no glyph column · handles: + 22×24 and grip 18×24, the + and the grip 16 glyphs (§8.9), radius 6, 1 apart, `ink3` at rest, `hover` fill with `ink` on hover, `press` and `ink` held or while the block menu shows, 6 left of the block (left of the marker for a list item), centred on its first line · drop line 3 tall, radius 2, caret colour at 70 % · tooltip 12 on 1.45, inverted surface, padding 8 × 5, radius 6 · link editor: field 28, width 340 · code language label 22 tall / 12, top-left · all on radius 12 surfaces, rows radius 8 |
| Terminal | the bar (40) · session tabs 28, hugging glyph + number · Expand, New, Hide 28/19 |
| PDF | the bar (40): navigator 28/19, page count 12 tabular · undo, redo · modes segmented · markup actions · style pop-up · zoom pop-up · save with the unsaved dot · navigator: header 40, segmented 28, rows 28, 14 per level |
| Elsewhere | field 28 · push button 28 bars / 30 sheets · small icon button 22/16 · toggle 32×18, knob 14 · stepper 28 · slider track 4 / knob 16 · colour well 44×22 · overlay row 34 · Settings row ≥ 40, padding 12 × 8 |

**Hard ceilings.** No glyph over 19 (§8.2). No square button over 28. No row over 34. The only larger
glyphs anywhere are empty-state illustrations at 44, which are not controls.

### 10.7a PDF and image bar

The PDF's card opens with its bar (`MonknotBar`, 40, no rule): the navigator toggle and the page
count (12 `ink3`, tabular, as wide as any page of the document); Undo and Redo; the tools that stay on
— Select, Draw, Erase, and for an image the area Highlight — as one segmented control; the markup
actions (Highlight, Underline, Strike Through Selection, Add Text Box) as icon buttons; the current
tool's style, a pop-up showing its colour or, for a selected text box, Text Style; then, outside the layouts so they never move, the view's group — a
PDF's page appearance pop-up (below) and the zoom pop-up — and Save, disabled while clean and
carrying the unsaved dot (§1.3) when not. Groups sit 8 apart, nothing is `accent`, and nothing is
ruled.

Narrower, the bar folds rather than wraps: first Undo and Redo move into More (a menu button); then the modes and Add Text Box become one tool pop-up, and Highlight, Underline and Strike
Through Selection join Undo and Redo in More. Under 390 wide the navigator and the pages' appearance
join them and the page count goes; under 262 (a large zoom beside a side pane) the tools do too, so only
More, zoom and Save stand in the bar. No control is ever cut by the card's edge. The pages sit on the card's
surface tinted by the `track`, so a white page stands off it; the navigator sits on the surface, its
divider `line2`, its lists the row primitive in the 10 list inset (selection 10 from the edge, text
18), with the neutral selection.

**Markup style** (`PDFMarkupStyleButton`). The pop-up opens the six colours side by side, the current one
ringed in `ink`, with no names: VoiceOver and the tooltip have them. A click takes one and closes it.
While drawing, the stroke is in the same popover, shown as it draws in the chosen colour beside the
slider that sets it, and choosing a colour leaves it open. One control holds how a mark looks; it never
takes a second popover to reach half of it.

**Page appearance.** The bar's pop-up shows every PDF's pages as the file has them (Original), dimmed
or dark. It shows the current one's glyph — a bright sun, a dim one and a moon — and its menu shows the pages in the row it highlights until it closes, as Settings'
theme preset does (§5.8). View › PDF Pages and Settings › Appearance › PDF pages set the same choice.
Only the screen changes: the window server shows the pages through colour filters, so the file and
every save keep its colours (§16). The filters sit on a lens over the document's scroll view, under
its scroll bars (`PDFPageAppearanceLens`), and act on what is already on screen behind it, so a page
stays as sharp as the original; on PDFKit's own views they would first draw the pages at 1× and blur
them (§16). The lens always fills the scroll view, on every frame of a resize or a pane's animation:
it follows the scroll view's frame itself, because a scroll view never resizes a view added to it.
The lens covers the canvas too, so the canvas is painted in the colour the filters show
as the theme's (`PDFPageColorTransform.preimage`); Dim shows nothing lighter than 80 %, so under Dim a
light theme's canvas shows slightly darker. Dim shows every colour at 80 % of its brightness. Dark flips each colour's
grey level and keeps its hue: white paper takes the theme's darker base colour and black ink its
lighter one (a dark theme's `surface` and `ink`, a light theme's the other way round), and a yellow
highlight stays yellow, only darker. A photo inside a page flips too; Dim is for those. Dark pages
have no shadow, which would show as a glow; they stand off the canvas by tone. A text box being
edited and the navigator's thumbnails take the same filters, the thumbnails' labels drawn in the
theme's opposite appearance, which Dark turns back into the theme's text colour. An image file
always shows as it is.

### 10.8 Images

Raster images (PNG, JPEG, GIF, HEIC, TIFF, WebP, BMP, ICO, AVIF) are workspace documents and open
in the PDF viewer for markup: one page that draws the file's own pixels, never
a recompressed copy. An image opens whole, at no more than its actual size; a Retina screenshot
shows at the point size it was taken at.

The toolbar is the PDF toolbar without what belongs to pages: no page counter, no navigator, no
text-markup buttons. An image has no text to select, so its **highlighter drags out an area**; the
pen, text box, eraser, colours, undo and zoom are the PDF's own.

Until it is saved, markup is kept apart from the file. **⌘S draws it into the image in the image's
own format** (a PNG stays a PNG), and the image reopens from what was written. Formats ImageIO cannot
write (WebP), animations, and images deeper than 8 bits or neither RGB nor gray open read-only: the
tools are disabled, zoom still works. An animation shows its first frame. SVG is source and opens in
the text editor.

### 10.9 Video and audio

Video and audio that AVFoundation plays (MOV, MP4, M4V, MPEG, MP3, M4A, AAC, WAV, AIFF, CAF, FLAC)
are workspace documents, listed by extension and never read until they open. They play in AVKit's
own player with its standard inline controls; Monknot draws no controls of its own. A video keeps
its proportions inside the pane with the theme's `surface` around it, never letterbox bars. Audio
has no picture: the empty-state layout (§5.7) with the `audio` glyph and the file name sits above
AVKit's control bar, 360 × 48 with radius 8.

Nothing plays on its own. Space plays and pauses while the player has focus. The player belongs to
the visible tab: switching or closing the tab, or closing the window, stops playback and releases
the file. A file that is missing or cannot be played shows the empty-state layout (§5.7) with a
warning glyph, the way a damaged PDF or image does, with the buttons of a file that opens elsewhere
(Open in its app, Reveal in Finder) and no bar above it, since nothing in a bar works on it. AVI and other containers AVFoundation does not
reliably play are not listed.

### 10.9a HTML pages

An HTML file in Preview is the page Safari shows for the same file. Nothing of Monknot's stays over it or
is styled into it: its margins, width, colours, background and scroll bar are its own, a page that
names no background is white in a dark window too, and Content Width does not apply (§10.11). It takes
the window's light or dark appearance for `prefers-color-scheme`.

**It zooms on its own** (§9.7), as in a browser: ⌘+ and ⌘− step through 50 to 300 %, ⌘0 is the page's
actual size, and a pinch magnifies what is shown. The zoom shows in a stepper that floats in the bottom
right corner, 20 from the edge so it stays clear of the page's scroll bar: −, the percentage (a click on
it is Actual Size), +. It appears for 1.6 s when the zoom changes and while the pointer is in the corner,
and is otherwise gone: a control that stayed would lie over the page.

**It never flashes.** A page that loads again (the file changed, or typing in Source paused for 0.4 s)
stays on screen until the new one has drawn at the same scroll position. A page that opens shows the
card's `surface` until it has drawn.

**It stays in its tab.** A link opens as one in Markdown Preview does: a workspace file in a tab, a web
address in the browser. A page's messages, file choices and downloads are macOS sheets on the window;
from the second message on, the sheet offers **Stop messages from this page**. The page runs only
while its tab shows: leaving the tab or closing the window ends it, and coming back opens it at the
same scroll position and `#` part.

### 10.10 Editing in Preview

Preview is where most writing happens: an editable Markdown document is edited in place, in the same
rendering PDF export uses, with the same writing assistance as Source (below). Source stays the place
for raw Markdown and for Writing Tools; beside Source the preview is read-only, so one document never
takes typing in two places.

**The Markdown file is the document.** The page is a rendering of it, and every edit on the page —
typing, Return, Delete, a menu, slash command or drag, paste, a checkbox — becomes one text patch on
the source. Nothing is converted back from HTML, so Markdown the editor does not render (HTML, comments,
front matter, unusual syntax) is kept byte for byte, and text outside the patch never changes. A
format applied to a selection rewrites only the markers of the words it touches.

**What the page shows.** Everything in the file is visible and reachable: blank lines beyond the one
that separates blocks are empty lines the caret can sit on; while editing, a divider draws as a `line`
hairline (the read-only preview and PDF export show none);
reference and footnote definitions, and tables with more cells than their header, show as written in a
quiet code-face block. Markers (`**`, `#`, `>`, `- [ ]`) are never shown; typing them still works — `# `,
`- `, `1. `, `[] `, `> `, three backticks and three hyphens turn the line into that block. A
backslash escape shows only its character: `\*` is an asterisk, `1\.` a number and a period. Like a
marker, its backslash is hidden, and typing at the character's start goes before it; Delete, a format
or a copy takes the backslash with the character. A backslash the page shows stays shown: typing it,
typing punctuation after it, or a format, Return, ⇧↩, Delete or join that would put punctuation after
it writes it as `\\`. Typing in Preview never makes an escape; escapes are written in Source. Code
text is literal: removing Inline Code, or turning a code block into text, escapes what would otherwise
read as Markdown, and text turned into a code block goes in as the page showed it. Text an edit moves to
the start of a line — after ↩ or ⇧↩, a deletion, Turn Into, or unwrapping a heading, item, quote or
toggle — keeps reading as the text it was: one backslash goes before whatever would start a list,
heading, quote, divider, code fence, toggle, table of contents or link definition there (`2020\. A
year`).

**Selection and caret.** Typing at the end of bold or italic text continues it, as in every text editor;
typing at the edge of a link does not extend the link. Editable text shows its spaces as typed: a space
at the end of a line draws at once and the caret moves past it, and runs of spaces keep their width
(Markdown would collapse both, so the space key would seem to do nothing). While editing, a heading
keeps spaces typed at its end, and a table cell shows a typed space beyond the one space of padding
before its pipe. Undo restores the selection a change started
from. Switching between Source and Preview keeps the selection, and Preview's undo history survives
the switch; an undo that no longer fits the text (it changed in Source) beeps instead of applying, and
a change from outside the editor (the file changed on disk) clears the history. A click below the last
block puts the caret at the end; a new line appears only once something is typed, so a click never
changes the file.

**Blocks.** Preview offers a block editor's familiar set of blocks, less what a Markdown file cannot
hold (databases, columns, synced blocks, embeds). Every block is plain Markdown that any reader of
CommonMark with tables and task lists renders:

| Block | Markdown | On the page |
|---|---|---|
| Text, Heading 1–3 | paragraph, `#`–`###` | the type scale of §4.3 |
| Bulleted, Numbered, To-do list | `-`, `1.`, `- [ ]` | markers per level (• ◦ ▪, 1. a. i.); every item's text on one edge, a to-do's box (1 em, radius 0.25 em, 1.5 pt ring of `ink` at 42 %; checked: `accent` fill with an `onaccent` tick, text `ink` at 45 %, struck) in the marker's place |
| Toggle list | `<details>` · `<summary>title</summary>` · blank line · body · `</details>` | a triangle in the marker column that turns 90° when open; title and body on the list text edge. Opening is a view state: the file keeps its `open` attribute. A new toggle opens. Without `</details>` it runs to the end, as HTML closes it |
| Callout | `> [!NOTE]` (TIP, IMPORTANT, WARNING, CAUTION) | a 7 % tinted panel, radius 8, its kind as a 0.875 em / 600 title; clicking the title changes the kind |
| Quote | `>` | a 2 pt bar of `ink` at 28 %, no fill |
| Table | pipe table | hairline grid, a `soft` header row on a light page and `soft-strong` on a dark one, no zebra rows |
| Divider | `---` | a `line` hairline while editing; nothing when read-only or exported |
| Code | fenced block | `code-bg` panel, radius 8, no border; language label top-left |
| Page | a new `Name.md` beside this note, linked here as `[Name](Name.md)` | a link |
| Link to page | `[[Title]]` | the wikilink menu |
| Image, Video, Audio, File | `![…](…)` for media, `[…](…)` for a file, through the drop import | an image, a player, a link |
| Alignment | `<div align="center">` or `<div align="right">`, a blank line inside each edge, around paragraphs, headings and media; left has no div | the blocks centred or right-aligned, as any Markdown reader that renders HTML draws them. Consecutive blocks of one alignment share a div; setting another alignment regroups only the blocks from the first to the last it changes, writing only div lines, so taking it away gives back the file |
| Image and video size | a width after a bar at the end of the alt text: `![Chart\|480](chart.png)` (`\|480x270` reads as 480 wide) | the media that many pixels wide, its proportions kept, never wider than the column; a reader that does not know the bar shows it at its own size |
| Web bookmark | `[host/path](url)` | a link |
| Table of contents | `[TOC]` | the top-level h1–h3, indented by level, each scrolling to its heading; redrawn as headings change |
| Date, Emoji | today's date as text; the system character palette | text |

**Surfaces.** All are floating (§2), radius 12 with `e2`, rows radius 8, and never move the text:

| Surface | Appears | Contents |
|---|---|---|
| Format bar | text selected with the pointer or keyboard, centred above the selection (below when there is no room); a selected image, video or audio player has the media bar instead | Turn Into selector (the block's name and a chevron) and the alignment selector (the block's alignment glyph and a chevron, disabled outside paragraphs and headings) · bold, italic, strikethrough, inline code · link |
| Slash menu | `/` at the start of a text block — an empty line, heading or list item. Never after text, in code, a table cell or a toggle title, so a `/` in a sentence stays a slash | the blocks above in four sections (Basic blocks, Media, Advanced blocks, Inline), filtered by what follows the `/`; the Markdown to type instead as a trailing hint |
| Block handles | the pointer over a block, in its left gutter; gone while typing | + (a new line below with the slash menu open on it; ⌥ above; Esc takes the line back) and the grip (drag to move; click for the block menu). A tooltip after 450 ms names both gestures |
| Block menu | a click on the grip, or ⌘/ at the caret | a search field, Turn into ›, Align › (a paragraph, heading or aligned group, its row showing the current alignment's glyph), Duplicate ⌘D, Copy, Move up ⇧⌘↑, Move down ⇧⌘↓, Delete; the block it acts on is tinted with the selection colour while it is open. Typing in the field lists the Turn Into targets and the alignments too |
| Turn Into | the block menu's row (hover, → or ↩) or the format bar's selector | Text, Heading 1–3, the three lists, Toggle list, Code, Quote, Callout, the current one checked; beside the menu, aligned to its row |
| Align | the block menu's row or the format bar's alignment selector, in the same place as Turn Into | Left ⇧⌘L, Center ⇧⌘E, Right ⇧⌘R with their alignment glyphs, the current one checked. From the block menu it aligns the whole block, an aligned group with everything in it; from the format bar, the blocks the selection reaches |
| Media bar | the pointer over an image, video or audio player, or one selected; it waits 250 ms after the pointer leaves, so the pointer can reach it | Align left, Center, Align right, the current one on. Inside a picture's top-right corner, 8 in, when the picture is wider than the bar and three times as tall; above it otherwise, and above an audio player, whose controls fill it. Not shown for media in a list item or table cell, which have no alignment of their own. Choosing keeps the media selected |
| Resize handles | the pointer over an image or video | a 6 wide capsule on each side, 2 in from the edge, 40 % of the media's height between 16 and 48, centred on it, in the tooltip's ink with a 1 pt ring of the page so it reads on any picture; a 14 wide target with the resize cursor |
| Callout kind | a click on a callout's title | Note, Tip, Important, Warning, Caution |
| Wikilink menu | `[[` in text, not in code | the workspace's Markdown notes by title, each with the note glyph, filtered and ordered as Source's ⇥ completion (up to 12); "No matching pages" when none do, closing once the query passes three characters; ↩ or ⇥ replaces `[[` and the query with `[[Title]]` in one patch, caret after it, its own undo step "Insert Link"; `]`, `\|` or moving the caret out closes it |
| Link card | caret inside a link | the address in 12 `ink2`, Open, Edit, Remove |
| Link editor | ⌘K, Link in the format bar or card, Web bookmark, Page | one field (an address, or the new page's name); ↩ applies, Esc cancels and restores the selection |
| Table bar | caret in a table, above it, left-aligned | Row and Column menus, Delete Table |
| Code language | a code block's top-left label, 12 `ink3` | a searchable language list |

A list of values (Turn Into, Align, callout kinds, code languages) checks the current one and keeps
the check's room in every row, so labels and hints never shift. Menus follow the row primitive: the
keyboard and the pointer move one highlight, a `selected` fill with `ink` label and glyph — neutral,
so a menu over selected text never reads as a second selection. ↑/↓ or ⌃P/⌃N move it, ↩ or ⇥
chooses, → opens a submenu and ← or Esc closes it, Esc closes and keeps the typed text. One menu
shows at a time: opening one closes any other (a submenu keeps its parent), and a table's menu
closes with its bar or when the caret moves to another table. The list shows its scroll thumb only
while it scrolls. Section headers are sentence-case captions, not eyebrows. A menu above its anchor
stays attached by its bottom edge while filtering shrinks it; only the list scrolls, never the page.
Buttons and handles never take focus, so the text selection survives every click. The caret's cell
in a table carries an inset `ink3` ring; placeholders are `ink4`: "Type / to insert a block" on the
empty line holding the caret, the heading level on an empty heading, "List", "To-do" and "Toggle" on
empty items and titles, "Empty toggle" in an open toggle with nothing in it.

**Moving blocks.** A handle belongs to a top-level block (a quote, callout, toggle, table or aligned
group moves whole) or to a list item with the items nested under it. Dragging fades the block to
35 %, carries an 80 % copy on the page colour (hairline ring, soft shadow, radius 6, 8 pt beside and
4 pt above and below the block's own edges so its text stays under the pointer) that fades out at
its cut edge only when the block is taller than 160 pt, draws a 3 pt line in the caret's colour at
the nearest gap (between top-level blocks, or between the items of the item's own list) and scrolls
the page near the window edge; Esc cancels. A drop where the block already is does nothing. The move
is one patch and one undo step ("Move"); blocks keep their own lines, a blank line goes on each
side, ordered markers stay in their places, and the moved block flashes the selection tint for
900 ms.

**Keys.** ↩ splits a block or starts the next list item; on an empty item or an empty last quote,
callout or toggle line it leaves the list, quote or toggle. ↩ in a toggle's title goes into its body
when open (onto its empty first line, or a new one) and past the toggle when closed. ⇧↩ breaks the
line inside a paragraph; at its end it starts a new block, as ↩ does. ⌫ at the start of a heading, item or quote removes that formatting first,
then joins with the block above; a nested item steps out a level before it loses its marker, and an
item or heading made into text (by ⌫ or Turn Into) gets a blank line on each side, so Markdown never
reads it as more of the item or paragraph above; at the start of a callout's text it makes the callout a quote; at the
start of a toggle's title it unwraps the toggle into a paragraph followed by its body; at the start
of an aligned group's first block it takes that block's alignment away (a heading loses its level
first), and an aligned group left with only empty lines goes with its line. Text never joins across
a toggle's edge, so its markup cannot break; ⌫ or ⌦ there moves the caret instead. Across an aligned
group's edge text joins as anywhere: ⌫ at the start of the block after it, or ⌦ at the end of its
last block, brings that text into the group's last paragraph or heading; ⌦ right before a group
takes its first block's alignment away first. ↩ at the end of aligned text starts a line with the
same alignment, and the typed line keeps a blank line before `</div>`; ↩ on the group's empty last
line leaves it. ↩ after an aligned image or video that ends its group starts a left-aligned line
after the group, and ↩ with an image, video or audio player selected starts a line after it instead
of replacing it. ⌫ after a divider or table of contents deletes it. ⇥/⇧⇥ indent and outdent list
items, move between table cells (adding a row after the last) and indent code. ⌘↩ leaves a code
block. ⌘/ opens the block menu, ⌘D duplicates the block, ⇧⌘↑/⇧⌘↓ move it. ⌘B ⌘I ⌘E ⇧⌘X ⌘K and ⌥⌘0–6
format; ⇧⌘L, ⇧⌘E and ⇧⌘R align the blocks in the selection left, centre and right: from its first
paragraph or heading, every block it reaches beside it, a list or code between included (no app or
editor shortcut used them). On an empty line they align the line, so the next words are typed
centred or right-aligned; its placeholder starts at the caret in the middle of a centred line and
ends at it on a right-aligned one. ⌘-click opens a link.

**Resizing media.** Dragging a resize handle draws the image or video at its new width on every
move, its width and height in a tooltip centred under it (inside its bottom edge where the window
ends); nothing is written until the handle lets go, and then the width is one patch and one undo
step ("Resize"). A centred one grows from both sides, so the dragged edge stays under the pointer.
The width stays between 80 (or the width the drag started from, if that is narrower) and the column.
Esc while dragging puts the media back; a double-click on a handle takes the width away ("Original
Size").

**Clipboard.** Copy puts the selection's Markdown on the pasteboard as plain text (markers balanced at
cut emphasis) and its rendering as HTML, so a paste into a rich-text app stays formatted and a paste into Source
stays Markdown. Pasted HTML becomes Markdown that reads back as the same text: characters that would
open emphasis, code or a link are escaped, and so is a line start that would begin a block (`2020\. A
year`); parentheses in a link's address are escaped. Pasted code goes in as text; a pasted image is saved
into the workspace and linked.

**Writing assistance.** Typing in Preview gets Source's writing assistance, run by
`MarkdownPreviewFlowCoordinator` on the Markdown source and the caret's source offset: the same
sentence planner, macOS checker, Apple Intelligence models and repair decisions
(`EditorFlowRepairPolicy`), under the same four settings. The app decides; the page draws what it is
sent, inside the text as non-editable spans the caret never enters, and anything taken reaches the file
as one source patch and one undo step, after the app has checked that the text it changes is still the
text it checked. Nothing is inserted that was not on screen. As in Source, nothing is checked, repaired
or completed inside code, link addresses, URLs, HTML, front matter or a table's pipes (a link's text is
prose). Preview also leaves table cells alone: a sentence in a cell starts in another cell, so its
review could not be drawn.

| Case | When | On the page | Keys |
|---|---|---|---|
| Certain fix | a sentence ends (`.` `!` `?` or ↩), the writer pauses for the fix pause (below), and the system spell checker (`NSSpellChecker`) resolves everything it finds in it to exact fixes: its own corrections ("dont" to "don't"), and misspelled words whose only guess is the word AppKit's autocorrection would choose, a slip of one letter from what was typed (a letter missing, added, changed, or two swapped: "seperate" to "separate"; not "graphql" to "graphic" or "ethereum" to "ethereal") | applied at once; the changed words take the mark, rising to its peak in 220 ms and settling over the rest of a second; `⌫ undo` sits at the caret until the next key, click or caret move, except on an empty line (after ↩) | ⌫ takes it back while `⌫ undo` shows ("Accept Flow Correction", or "Fix N Flow Issues"); where it does not show, or the fix can no longer be taken back, ⌫ deletes as usual |
| Reviewed repair | a grammar fix that changes words, a spelling fix that drops letters, a misspelled word with more than one guess (autocorrection's choice first), several misspelled words in one sentence, or Apple Intelligence's repair of the sentence (always reviewed; see How fixes are chosen) | the corrected words in place of the originals, on the mark, the rest of the sentence keeping its formatting; `⇥ apply · → next · Esc dismiss` after the sentence | ⇥ applies once the review has been drawn; → shows the next alternative; Esc dismisses it for that sentence; one space right after the sentence keeps it; any other key drops it |
| Completion | On-device writing assistance and Inline predictions on, the model available, two words or more before the caret, the rest of the line empty, and the sentence checked clean | up to eight words after the caret in `ink` mixed 54 % (light) or 42 % (dark) toward `accent` at 68 %, fading in over 180 ms (the rest of one being typed out stays as it is); `⇥ word · hold for all` after them | a tap on ⇥ takes the next word and the rest stays on screen; ⇥ held 350 ms takes it all, its repeats insert nothing, and the next completion follows as soon as the sentence checks clean; typing what it shows consumes it; Esc or any other key dismisses it ("Accept Flow Word", "Accept Flow Completion") |

**How fixes are chosen.** Apple's checker finds misspelled words and doubtful grammar. For each
misspelled word Flow asks for the word AppKit's autocorrection would choose
(`correction(forWordRange:)`) and Apple's spelling guesses, and puts autocorrection's choice first: the
checker's touch-bar candidates put "carefully" before "careful" for "carefull" and offer completions
("dichotomy" for "dich"), so they are not used. Both are asked in the writer's own variant of the
language, and a word that variant spells that way is not a mistake: the checker identifies English as
"en" and checks it with American spelling even for a writer whose spelling language is British, which
turned "colour", "realise" and "optimise" into fixes. A capitalized word past the start of a sentence
is taken for a name and left alone, and autocorrection's choice that splits a word ("heat map" for
"heatmap") or is further than a slip from it waits for review. With On-device writing assistance on, a
fix that waits for review goes to the model first (`FlowSentenceRepairPrompt`): it reads the sentence
with the checker's flags and suggestions and chooses by context ("asking" for "asing" in "When asing a
new question", where autocorrection chooses "using"; "bus" for "bos" in "wait for a bos"). Its answer
is cut to edits of single words (`EditorFlowModelEditFilter`): a misspelled word changes only to one of
Apple's suggestions where Apple had any, a word Apple accepted only to another form of it ("was" to
"were"), a contraction ("their" to "they're"), "a" and "an", or a word spelled almost the same ("then"
to "than"); a word is split only as Apple suggests ("alot" to "a lot"), a repeated word is removed, and
the first word of the sentence may take a capital. Commas and other punctuation, capitals elsewhere,
added words (unless Apple's grammar check asks for one), British and American spellings, hyphens and
names stay as the writer has them, and an answer that rewrites a phrase, or keeps nothing once these
are left out, is not used at all (the model is not asked about that sentence again for 30 s). When the
model chose among Apple's alternatives the review is Apple's with the model's choice first; when it
keeps the sentence as it is, nothing shows (a word Apple flagged keeps its underline); when it gives
nothing usable, or takes longer than 1.5 s, only the fixes Apple would apply by itself show (its
guesses the model could not confirm, such as "boss" for "jboss", do not). Without the model, a sentence
with several misspelled words is fixed only where a word's one guess is autocorrection's choice.
Measured on public sets of real writing with human corrections (GitHub Typo Corpus, BEA-2019
W&I+LOCNESS, JFLEG, Holbrook, Wikipedia's common misspellings) with `FlowAccuracyEvaluationTests`, the
model's commas, added words, capitals and rewrites matched a human correction 8–32 % of the time. On
640 sentences held out from all tuning, with On-device writing assistance on, Flow now changes 7.7 % of
correct sentences (28 % before these rules), 82 % of the words it changes are changed the same way by a
human (57 %), and 18.5 % of its fixes carry a change no human made (44 %); without the model it changes
5.1 % of correct sentences (8.3 %).

**What a completion knows.** The model reads the note, not only the paragraph it continues
(`EditorFlowProseContextPlanner`, `FlowProseCompletionPrompt`): the note's title (its first `#`
heading, or its file name unless the app named it "Untitled"), the heading of the section the caret is
in, and up to 1,200 characters of the text before the paragraph, nearest first; then the paragraph up
to the caret, each on a labelled line ("Title:", "Section:", "Earlier text:", "Text to continue:").
Lines Flow protects (code, front matter, HTML) are left out, so a comment in a code block is never the
section, and a long note is read only at its start and before the caret. The instructions ask for the
words that most likely come next, up to the end of the clause, on the note's subject and with its names
and facts.
With the paragraph alone, "Hi, I am writing" can go on in any direction; the title "Rental Enquiry"
above it settles which. Measured on 94 held-out real documents (cover letters,
emails and encyclopedia articles) against the words their authors wrote next, reading the note took the
share of a completion's content words the author also wrote from 9 % to 32 % and its first word from
27 % to 44 % right (cover letters 50 % to 89 %, encyclopedia articles only 19 % to 22 %), at the same
median latency, about 0.35 s (`FlowCompletionContextExperimentTests`); a blind judge preferred its
completion in 21 of 30 pairs and the paragraph-only one in 6, two of them because the note-aware one
stated a wrong fact (a physics claim, an invented institution). A completion the model gave in one note
never comes back in another.

**When it runs.** Flow times the writer's own typing (`EditorFlowTypingCadence`): the median gap
between their recent keys sets three pauses, so a fast typist gets answers sooner and a slow one is
not interrupted between keys. The sentence at the caret is checked once a pause reaches 1.25 times the
usual gap (0.1–0.3 s; the checker answers in about 2 ms). The on-device model is asked for a completion
or a repair at 1.5 times (0.14–0.4 s). A fix is applied or shown at 2.5 times (0.3–0.6 s), so an
automatic edit never lands between two keys of one burst. A completion shows the moment it arrives,
about 0.35 s after it is asked for. At the end of a sentence it is asked for alongside the
model's repair and shows as soon as the repair leaves the sentence as it is. While a completion shows,
the one that would follow it is asked for, so taking it whole shows the next at once; text the model
already answered (after ⌫, the caret coming back, or typing the start of an earlier completion) gets
its completion back as soon as the sentence checks clean, with no pause and no model. The model answers one request at a time for the whole
system: a request the writer types past is cancelled, and a session is prewarmed only once the model
has been idle for 5 s.

The mark is `accent` mixed into `surface` at 18 % (24 % dark; 28 % and 34 % with Increase Contrast),
peaking at 34 % (44 % dark), a radius-2 mark reaching 2 pt past the glyphs without moving them. Keys in
a hint are §4.4 key caps on `surf3` in 12 rounded `ink`, with a slimmer 6 × 2 padding inside a text
line, each followed by its action in 12 `ink2`; groups 11 apart, 10 after the text. VoiceOver hears
each suggestion and fix as in Source.

A suggestion shows only for the text, caret and focus it was made for: never while a menu, the link
field or a composition is open, never once the sentence has scrolled out of view (a completion must fit
on screen whole), and it goes with any edit, click or caret move. While a menu or the link field is open
nothing is checked and the models are asked nothing; when it closes without an edit (Esc), the sentence
at the caret is checked again. Tab keeps its own meanings — indent a
list item, move between table cells, choose in a menu — whenever nothing is shown, and an open menu
takes the keys first. Check Spelling While Typing and Check Grammar While Typing also turn WebKit's own
spelling and grammar marks in the page on and off (and set its `spellcheck`), as the text view's are in
Source, so a mistake the writer types past keeps its underline and its suggestions in the context menu;
WebKit's automatic spelling correction stays off, as in Source. Edit › Check Document Now (⌘;) checks the sentence before the caret at once,
as though it were finished; Edit › Show Writing Tools (⌃⌘R) switches to Source and opens them there,
because Writing Tools rewrite text in place and the page changes only through source patches.

System inline predictions stay off in Preview (`WKWebViewConfiguration.allowsInlinePredictions` is
false). The switch is fixed for the web view's life and WebKit then shows and commits predictions
itself, so the editor could keep them neither out of code, links and the other protected Markdown
where Source turns them off, nor out of the way of its own completion. With On-device writing
assistance on, Preview offers its own completion instead; Source never shows the two at once either.

**Performance targets**, measured in WebKit by `MarkdownVisualEditorTests`:

| Measure | Target | Measured |
|---|---|---|
| Keystroke, 50 KB note, handler | p95 ≤ 4 ms | ≤ 1 ms |
| Keystroke, 1 MB document, including layout | p95 ≤ 16 ms (one frame) | median 5–8 ms, p95 8–9 ms (most of it WebKit laying out the caret) |
| Keystroke in a 5,000-paragraph toggle, a 5,000-item list or a long quote, including layout | what a keystroke in a plain paragraph costs | median 1–2 ms, p95 ≤ 2 ms, as in a plain paragraph of the same note; about 0.2 ms re-parsing and under 0.4 ms redrawing (28 ms before, re-rendering the whole container) |
| Source re-parsed per keystroke | the edited blocks only | resynchronises at the next unchanged block, at the top level or inside the toggle body, quote or list holding the edit; only the blocks or items it changed are drawn again. A change that moves where the container ends (a `</details>`, a line losing its `>`, a list's first marker) re-parses the container; a changed link reference renders the document again |
| Render of a 1 MB document | within 10 % of the read-only preview | ~100 ms in JavaScriptCore |
| Opening a 1 MB document editable | ≤ 1 s | 0.6–0.9 s |

**Motion.** A surface the pointer opens (the block menu, Turn Into and Align, the callout and
language menus, the table menus, the format bar after a mouse selection) grows in from its trigger:
scale 0.97 → 1 with opacity over 150 ms, `cubic-bezier(0.23, 1, 0.32, 1)`, origin at the side that
faces the anchor. A surface the keyboard opens (the slash and wikilink menus, ⌘/, ⌘K) appears at
once — typing is never made to wait for an animation. Everything leaves in a 90 ms fade, never a
shrink, as a context menu does. Handles, the media bar and the resize handles fade 120 ms; the
toggle triangle turns in 120 ms ease-out, as a sidebar chevron does; a pressed button or handle
fills with `press` and keeps its size. Only transform, opacity and the 120 ms state colours animate,
with one exception shared with Source: the mark on a fix just applied rises and settles over a
second, and words a completion inserts fade from a tint over 520 ms (a dead key or input method used
meanwhile takes the tint off at once, and nothing drawn changes while it composes). With Reduce
Motion nothing scales, entrances are a 120 ms ease-out fade, the moved-block flash is off, and a
fix's mark holds still at its settled strength. Nothing animates while typing.


### 10.11 The document column

Source and Preview set text in one column, so switching view mode never moves a line sideways. An HTML
file's page lays itself out (§10.9a): only its Source is set in the column.

**Width.** The column is the Content Width setting's share of the pane, up to a comfortable line
length: 640 pt of 13 pt text at the default 88 % (about 80 characters of the code face, 90 of the
14 pt prose), growing with the font size and zoom and scaled by the setting, so on a wide window the
setting chooses the line length and on a narrow one its share of the pane wins. At 100 % there is no
measure: the column fills the pane. `DocumentMeasure` holds the numbers for both modes.

**Edge.** Both modes centre that width: Source's first glyph and Preview's sit on the same x, to
the point. Both keep the text at least 48 × zoom from the pane's edge — the gutter that holds
Preview's block handles (`DocumentMeasure.minimumTextEdgeBase`) — so in a narrow pane the column
still starts at the same x in Source, read-only Preview and editing Preview. The gutters lie outside
the column, never inside it.

**Top and bottom.** Both modes leave 2.5 × the code size (zoom included) above the first line —
33 at 13pt, 74 at 17pt and 175 % zoom — so switching view mode never moves the first line and a
larger text size keeps the page's proportions (`DocumentMeasure.verticalMarginEm`). Source leaves the
same below the last line; Preview leaves twice that or a quarter of the window, whichever is more, so
the last block can be read and written above the window's edge. No margin steps at a width.

**Contents.** Callouts, code blocks and quotes span the column; a table is as wide as its columns
need (6 em at least each), wraps its cells before it grows past the column, and scrolls sideways only
for what cannot wrap. PDF export keeps its own page width.

**Word count.** It sits in the bottom-trailing corner only while the margin beside the column holds
it (112 pt at 1×); a narrower pane hides it rather than letting it cover text.

---

## 11. Motion

Two timings, and a change animates only what it changes. Whatever opens one way closes the same way
in reverse, however it is closed.

- **120ms ease-out** for a control's state change (a list or menu row's is instant, §5.6): hover,
  press, selection and focus fade fill and ink; a mark
  that comes and goes fades (a tab's close button in place of its glyph, a field's focus ring, the
  tab strip's edge shadows, a selected segment's chip, stale search results dimming); a disclosure
  chevron turns a quarter; a switch's knob slides. Only that property animates: controls use
  `monknotStateStyle` and `monknotStateOpacity` (`MonknotMotion.swift`), or `.animation(_:body:)`
  around the one modifier. A control never takes `.animation(_:value:)`, which animates everything
  in it that changes in the same update, frames included: a chevron whose folder opens as its list
  lays out drew one row lower and slid back. `MonknotMotionContractTests` keeps it out, with no
  exception: the outline's panel floats beside its rail, so opening it moves nothing else.
- **240ms on `cubic-bezier(0.3, 0.1, 0.1, 1)`** for every pane movement, from the toolbar, the menu,
  the keyboard or a divider alike, opening and closing alike (`MonknotMotion.paneCurve`): the pane
  answers in the first frame and settles gently. One clock moves every edge
  (`WorkspacePaneContainerView`), and a pane turned round while it moves goes back from where it is.
  Nothing else runs during a movement: the window's views hear about it once, when it is over, so no
  frame waits for them. As the sidebar or terminal
  shows or hides, the pane's content keeps its open width and slides under the window edge, so rows
  never squeeze and the terminal is not resized frame by frame. The document beside it is laid out live, as in a browser:
  its column re-centres and its text rewraps on every frame, the outline rail, word count and scroll
  thumb ride the card's edges, and nothing jumps at the end because the last frame is the final
  layout. Preview's web view cannot follow a moving edge frame by frame (it lays out in another
  process and shows a stale frame at each new size), so it holds still over the card's old and new
  areas while its page reflows inside them (`WebViewPaneTransitionHold`, renderer.js
  `monknotPaneTransition`). Nothing can reflow an HTML file's own page in step, so it takes the wider
  of the card's two widths and rides the card's leading edge: no strip of the card is ever empty. The page first draws itself where it starts, under a picture of the same
  thing; then the panes and the page start together on one wall clock, a few frames after the click.
  In Low Power Mode WebKit draws at 30 fps, so there Preview's reflow steps at 30 fps. The line at the
  top of the window stays put in both modes as the text rewraps. Nothing else moves: the titlebar's
  buttons stay put and the tab strip keeps to the card's leading edge until it meets them.
  The terminal taking the full width and giving it back is one movement run each way: the document's
  card narrows toward the sidebar with its ring and corners intact while the document inside keeps its
  width, and the terminal, laid out once at its full width, slides over it with a 6pt gap on every
  frame.
- **Context menus, popovers and the outline's panel** grow in over 150 ms, a menu from the pointer, a
  popover from its control and the outline's panel from its rail, and leave in 90 ms (§5.8, §5.9,
  §10.5), on one timing (`MonknotMotion.surfaceEntrance`, `surfaceExit`); one opened from the keyboard
  appears at once; a sidebar drag's copy glides back over 240 ms on Esc, and a landed row lets go of
  its tint over 900 ms (§10.4).
- **Marks that come and go fade over 120 ms**: a working spinner, a search's spinner. A dragged tab,
  sidebar row or Preview block fades to 35 % and back. The heading a jump lands on flashes the selection tint and
  lets it go over 900 ms, as a moved block and a landed row do — a fill, never an outline.
- **fadeUp** for toasts: in from 4pt below over 120ms and back out the same way, whether they time
  out or are closed. Palettes and overlays (Quick Open, Go to Symbol, Go to Line, Keyboard
  Shortcuts) appear and leave at once: they are opened from the keyboard, and typing never waits for
  an animation. Preview's editing surfaces
  have their own rule (§10.10): grown from the trigger when the pointer opens them, instant from the
  keyboard.
- Never animate size, position, elevation, border or weight except for the pane transitions above,
  a switch's knob, the toast's 4 pt rise, a disclosure chevron's turn, Preview's grow-in (§10.10), a
  context menu's, a popover's and the outline panel's grow-in (§5.8, §5.9, §10.5) and a dragged row's
  copy gliding back (§10.4). The outline rail's marks change length and ink at once, as a highlight
  does; nothing on the rail animates, and the panel's list scrolls to its heading at once.
- Honour Reduce Motion: entrances become plain fades, side panes show and hide instantly, chevrons
  and switch knobs jump; colour transitions stay.

---

## 12. Settings

**A row is its name and its control.** The name says what the setting does, so most rows have no second
line; one is for what a name cannot hold (what reviewing an outside change means). If a line only says
the name again in other words, the name is wrong or the line is. Groups are told apart by space, 16
between them (`SettingsGroupGap`); a group has a header only where its rows need one to be understood
(the light or dark theme being edited). A page never repeats its name. No field takes the focus when a page opens, so a stray key changes nothing.

Instant apply plus **Revert**, which shows only once there is something to put back. No Save button — a Save button in a preferences window implies the
change has not happened yet, which is false in every macOS app since 10.7.

The window uses the main window's frame (§10.0): categories on `chrome`, the page on a card inset 6
from the trailing and bottom edges. Category rows are the sidebar's rows (§10.4) in the 10 list inset,
12 below the titlebar: 28, an 18 glyph, a 13/400 label at `ink2`, the selected one on the `selected`
fill with its glyph and label in `ink`.

A page pads 20 at the sides, 16 above and 24 below. Groups are the control `track`, radius 12, no
border; a row is at least 40 tall with 12 × 8 padding, its label 13 `ink` with an optional 12 `ink3`
line under it, the control trailing, and a `line2` separator inset 12. Group headers (§4.3) sit 18
below the group before them (none at the top of a page) and 8 above their own group; an accessory such as Revert sits on the
header's line without moving it. The controls are the app's own: segmented control (§5.5), pop-up
(§5.3), toggle, stepper, slider, field and colour well (§5.7), push buttons 28. File › Export PDF uses
the same rows and controls as Settings › Export, at the workspace zoom.

**Workspaces** (`WorkspacesSettingsView`) is the saved folders, 52 a row: a 28 monogram, the name over
its path in 12 `ink3`, and the ⌃⌘ number its place gives it. A row drags to a new place: under the
pointer its monogram turns into a grip, and held it lifts off the list (`surf2`, radius 8, `e2`) while
the others make room at once. A click on the name edits it where it stands, with no field drawn until
then. Remove takes the number's place under the pointer. With Full Keyboard Access the grip takes focus
and ↑ ↓ move the row; VoiceOver has Move Up, Move Down and Remove as actions. Add Workspace… sits under
the list, and Revert, at its other end, undoes every change since the page opened.

The window is 600 × 560 at 100% and scales with workspace zoom, never past the screen's visible area;
its pages scroll vertically inside it. A menu button is as wide as its longest option, so previewing
options never resizes it.

---

## 13. Writing and content

- A banner (`MonknotBanner`: the file changed or removed on disk, the PDF markup hint) is the bar
  across the top of a card: 40, 6 padding, no rule, a glyph in the 18 column under where a bar's first
  button sits, one 13 `ink` line, 28 push buttons 8 apart, on the elevated surface — or `dangersoft`
  when the file is gone. Warnings are soft fills, never danger borders.
- **Say nothing twice.** What a person can see needs no words: a colour is not labelled with its name, a
  list does not say how many rows it has or that ↩ opens one, a title is not repeated over its own page,
  and a control's second line is not its name again. The words go where the screen is silent: the
  tooltip, VoiceOver, and what cannot be seen (why a file is missing, what an action will change on
  disk). When a line can go and nobody would ask, it goes.
- Short captions over before/after grids.
- No emoji in the interface's own words. No decorative gradients. No icon-plus-coloured-left-border cards.
- Copy is matter-of-fact and specific. Say the number, not "optimised spacing".

---

## 14. A theme, worked through

A theme (`AppTheme`; the bundled ones are `MonknotThemeCatalog`) supplies the six inputs of §1.1 and a
few settings. §1.2 derives everything else from them, and nothing else in the app changes with a
theme.

| Theme field | Input or setting |
|---|---|
| `background` | `surface` |
| `foreground` | `ink` |
| `accent` | `accent` |
| `semanticColors.diffAdded` | `ok` |
| `semanticColors.diffRemoved` | `danger` |
| `semanticColors.skill` | `skill` |
| `contrast` | the ink ladder's floors, below |
| `uiFontName` | Preview's prose and its menus, ahead of SF Pro Text; the native chrome stays SF Pro. No bundled theme sets it yet |
| `codeFontName` | Source and code in Preview, ahead of SF Mono. No bundled theme sets it yet |
| `uiFontSize`, `codeFontSize` | the chrome's text (÷ 16, held to 0.875–1.25×; boxes and glyphs do not follow it, §9) and the editor's text size; zoom multiplies both |
| `codeThemeID` | syntax highlighting only; never the chrome |

Light or dark is measured, never declared: `dark = relativeLuminance(surface) < 0.45` (§1.1). The
example below has a surface of luminance 0.946, so it is light.

```
surface #f9f9f7   ink #2d2d2b   accent #cc7d5e   ok #00c853   danger #ff5f38   skill #cc7d5e
```

**`contrast`** (0–100; the bundled themes use 40, 45 or 60, and a theme without one gets 50) scales
the ink ladder's floors: `ink2` starts at
`72% × (0.85 + contrast/100 × 0.375)` and `ink3` at `50% ×` the same factor, and both still rise until
they read (§1.2). `ink`, `ink4` and `surface` never move — contrast adjusts the legibility of secondary
text, it does not push the extremes. At 40 the factor is 1.0 and the ladder is exactly §1.2; Settings
› Appearance › Contrast sets it (`AppTheme.inkLadderContrastFactor`). It also sets Preview's table grid
and fills (`border`, `soft`, `soft-strong`, §1.2).

**Fonts.** A theme's font is a *substitution*, not a redesign. Every size, weight, ratio and metric
in this document stays as it is: a text face with a cap height near SF Pro Text's keeps the
18-glyph-to-13-label ratio. Do **not** re-derive proportions for a new font; the system face
stays at the end of the stack (`MarkdownRenderService.fontStack`), so the page still reads as native
when the font is missing.

### 14.1 Derived tokens for the example

Computed, not chosen — check any implementation against these:

```
bg        #f9f9f7        line      ink @ 12%   rgba(45,45,43,.12)
chrome    #eeeeec        line2     ink @ 8%    rgba(45,45,43,.08)
surf2     #efefed        hover     ink @ 5.5%  rgba(45,45,43,.055)
surf3     #e7e7e5        press     ink @ 10%   rgba(45,45,43,.10)
chip      #f9f9f7        selected  ink @ 9%    rgba(45,45,43,.09)
ink       #2d2d2b
ink2      rgba(45,45,43,.72)      (the floor already reads 4.5:1)
ink3      rgba(45,45,43,.53)      (raised from 50 % to read 3:1 on chrome)
ink4      rgba(45,45,43,.30)
                                  accent    #cc7d5e
ok        #00c853                 onaccent  #101010   (6.0:1, where white gives 3.2:1)
danger    #ff5f38                 sel       #f0e0d8
skill     #cc7d5e                 accsoft   rgba(204,125,94,.14)

shadowHue #3d3530   = mix(ink → accent, 10%)

e1     inset ring rgba(45,45,43,.12)
e2     inset ring rgba(61,53,48,.08) + 0 4px 12px rgba(61,53,48,.08), 0 1px 3px rgba(61,53,48,.05)
e3     inset ring rgba(61,53,48,.08) + 0 16px 40px rgba(61,53,48,.14), 0 4px 10px rgba(61,53,48,.06)
```

Three things to expect from this theme specifically. Its accent is mid-luminance, so a primary
button labels it in near-black, not white (§1.2 `onaccent`). The warm terracotta accent puts `sel` at
`#f0e0d8` — a tinted surface, not a grey. That is correct: text selection and search matches carry
the theme's hue, while a selected row keeps the neutral `selected` fill (§1.4). And because it is a
**light** theme, the chip's `chipseat` is live and `e1` is a ring with no shadow.

---

## 15. Review checklist

Before calling any UI work done:

- [ ] Every colour traces to the §1.2 derivation. No hand-picked values.
- [ ] Accent clears 4.5:1 against `onaccent`; `ink2` clears 4.5:1 and `ink3` 3:1 on `chrome` and
      `surface` (the derived ladder, §1.2).
- [ ] Accent, `ok` and `danger` appear only where §1.3 lists them; no panel toggle lights up.
- [ ] No shadow on anything docked or at rest (the chip's seat and a knob's are the two one-point
      exceptions). Floating things cast in both modes.
- [ ] The frame is one `chrome` tone with no lines; the document, terminal and Settings pages sit on
      radius-12 cards with a `cardring` hairline, 6 from the window's trailing and bottom edges, from
      the sidebar and from each other; the top meets the titlebar.
- [ ] No button, segmented control, pop-up or tab has a border; fields keep their `line`; the one
      chip (active tab on the chrome, selected segment) has its `chipring`.
- [ ] Selection is the neutral `selected` fill, never an accent tint.
- [ ] `line2` only inside containers.
- [ ] One ring per boundary. No separate border on top of an elevation token.
- [ ] Active buttons have fill + glyph colour only, no accent ring; search options use the documented
      accent-glyph-only exception.
- [ ] Only weights 400 and 600. Nothing bolder when hovered, selected or focused.
- [ ] Radii are only 2/6/8/12/16/capsule. Child = parent − 4.
- [ ] Declared box sizes are outer sizes: a 28 button measures 28.
- [ ] Push buttons are 28 (bars) or 30 (sheets). No third height.
- [ ] Rows that hold the same kind of thing use identical numbers.
- [ ] Every glyph is a `MonknotIcon` drawn by `MonknotGlyph` or `MonknotRowGlyph`; no SF Symbol in a
      view (§8).
- [ ] Icon buttons are 28/19 in bars and 22/16 in rows and fields; no third size.
- [ ] No words repeat what is on screen (§13): no name beside a colour, no count over a list, no second
      line that says the name again.
- [ ] A new glyph is on the keylines with one line, one wash and at most one solid detail, and was
      looked at in its place at 1×, light and dark (§8.1, §8.10).
- [ ] A file shows its kind's glyph in its kind's colour (`WorkspaceFileGlyph`, §1.5); only a Markdown
      note shows `note`, and nothing but a file shows a file's colour.
- [ ] Every bar below the titlebar is 40 with items 2 apart and groups 8 apart, and no rule.
- [ ] One scroll thumb (§5.7) on every surface: check documents with "Show scroll bars: Always",
      where WebKit would otherwise draw its own 17pt bar.
- [ ] Every glyph takes a `MonknotGlyphSize`, never a hand-picked size (§8.2). No square button over 28
      (§10.7).
- [ ] Every metric derives from the workspace zoom through `MonknotMetrics` (§9.3). No `.scaleEffect`
      for zoom (§9.2); only a surface's grow-in scales.
      Nothing clamped but the UI-font factor.
- [ ] Hairlines, shadows and focus rings do not scale.
- [ ] Tabs hug to 220 and scroll; fades appear only where content actually overflows.
- [ ] Terminal sessions are tabs showing glyph + number, never a session name.
- [ ] A divider's handle is `ink` 28 % / 42 %, never accent; the sidebar's thumb stands 2.5 from
      the document's card and takes no width; other chrome lists show a thumb only while they scroll.
- [ ] Hover animates colour only, 120ms; a list or menu row highlights at once (§5.6).
- [ ] Every control comes from the shared components; nothing on the screen is a local copy of one.
- [ ] No `.animation(_:value:)` on a control; a state change animates only what it changes (§11).
- [ ] Stacked edges measured, not eyeballed: the titlebar's on the sidebar's glyph column and the
      terminal bar's buttons, a header's title on its rows' text edge.
- [ ] Seen in light and dark, at zoom 0.8, 1.0 and 2.0, and in a narrow window (Workflow, step 4).
- [ ] Anything that moves recorded frame by frame: nothing jumps, flashes or settles, and it closes
      the way it opened. Reduce Motion makes it instant or a fade; colours still fade.
- [ ] A value the page and the chrome share (a token, a metric) is written once, in Swift.
- [ ] A right-click in the chrome, a pop-up and a menu button open Monknot's menu (§5.8), its
      commands from `MonknotMenuCommand`; only text and media keep the system's.
- [ ] A popover is Monknot's surface (§5.9): no arrow, 4 below its control, which shows open; Esc and
      a click outside close it, and focus goes back where it was. A list takes the menu keys with Full
      Keyboard Access off.
- [ ] A drag shows where it lands with a fill (`accsoft`), never an outline; Esc and a drop on no
      target return the item; the result is shown where it landed.
- [ ] Every menu has one highlight, moved by the pointer and the keys, at once (§5.6); a current item
      is a glyph or ink, not a second fill.
- [ ] A long list never covers the page: the outline rail stays a bounded column whose every heading
      can be pointed at, and its panel and every menu stop at 380 and scroll, keeping the highlighted
      row in view (§10.5).
- [ ] Every state of a control you touched — rest, hover, press, open, on, selected, disabled — is
      the shared component's, and fades 120 ms ease-out on the page as in the chrome.

---

## 16. Failure modes to check for by name

These are the mistakes this design language is most often broken by. Each has a specific visible
symptom, so they are worth checking deliberately rather than hoping to notice.

1. **`line2` used for a structural seam** — the edge disappears into the surface; a field or a
   grouped container takes `line`, and the frame takes none (§10.0).
2. **Inner box sizing on a bordered control** — 28 plus a 1px border renders 30, and the toolbar
   cluster stops reading as a set.
3. **A fixed width on a tab or pill** — it can no longer hug, so the cap and the truncation rules
   never engage.
4. **A fade with nothing behind it** — when strip content is narrower than its container, the fade
   advertises overflow that is not happening. Whenever you change an item's size, re-check content
   width against container width.
5. **Framework tail truncation over app-computed middle elision** — two ellipses, extension lost.
6. **A weight other than 400 or 600 surviving somewhere** — most often in a state style rather than
   the base style, so it only appears on hover or selection.
7. **Documentation describing a mechanism that no longer exists** — when you change a component,
   sweep for the *vocabulary* of the old model (its numbers, its part names), not just the phrase
   you remember writing.
8. **Fixing one instance and missing its siblings** — the same component usually appears in several
   places. Sweep by pattern, never by location.
9. **A rule promising a state nothing renders**, or a rendered state no rule covers — spec and
   implementation must agree in both directions.
10. **`.scaleEffect` for zoom** — soft text, smudged hairlines, hit rectangles in the wrong place.
11. **A value-keyed animation on a control** — `.animation(_:value:)` also animates any frame that
    moves in the same update: a sidebar chevron drew one row lower and slid back as its folder
    opened. Animate only the property that changes (§11); `MonknotMotionContractTests` guards it.
12. **A transition that runs one way** — a pane that animates open and snaps shut reads as broken.
    Opening and closing are one transition run in opposite directions, at the same duration.
13. **An edge almost on its column** — an edge 4 pt off the column under it looks worse than one
    clearly elsewhere. Derive the edge from the column (`MonknotMetrics.titlebarLeadingInset`, a
    bar's list inset) and measure the rendered window.
14. **A web control sized in `em`** — `<input>` and `<button>` keep WebKit's own small font, so an
    `em` size stays put at every zoom (a task's checkbox and a toggle's triangle did). Give the
    control `font-size: inherit`, or size it from `--mk-z`, and look at zoom 2.0.
15. **A size rounded more than once** — a 24 cell rounded plus two 2 paddings rounded is not 28
    rounded: the segmented control missed 28 at five zoom levels. Round the outer box once and derive
    the parts from it (§9.3).
16. **One value written in two places** — a token in CSS and in Swift, a metric in two components:
    they drift apart. Keep one source; the page takes its values from Swift.
17. **An outline as a drop target** — a 2 pt accent ring, a dashed border: an outline is a control
    nobody can press, and a dashed one is a placeholder. A drag's target is a fill (§10.4).
18. **The system's menu in the chrome** — a native context menu or pop-up list beside Monknot's rows
    reads as a second app (a translucent zoom list next to More's opaque one), and shows shortcuts
    that act on something else. Build it from `MonknotMenuCommand` or `MonknotPopUpButton` and let
    `MonknotContextMenuController` draw it (§5.8).
19. **A glyph from another set** — one SF Symbol among Monknot's glyphs, or one drawn off the keylines:
    its line and its size differ a little, and the whole bar looks assembled. Draw it into the set (§8.10).
20. **Two highlights in one menu** — a hover fill beside the keyboard's row, or a current item with
    its own fill: the eye cannot tell which row ↩ will choose. One highlight (§5.6).
21. **The system's popover in the chrome** — an arrow, a material and a spring beside Monknot's menus
    read as a second app. Attach `View.monknotPopover` (§5.9).
22. **A navigator that grows with the document** — a rail of marks or a list of headings as tall as
    the outline is long: in a long document it covers the page, and the headings past its end can only
    be reached by scrolling it first. Bound it, shrink the slots, and scroll a bounded list with its
    highlight kept in view (§10.5).
23. **A glyph scaled with its line** — a small chevron drawn as a shrunken large one has a thinner line
    than the glyph beside it. The line is 1.25 in every place (§8.2); only the drawing scales.
24. **One glyph for every file** — a `.txt`, a `.json` and a `.swift` wearing the Markdown note's page
    read as notes. Give each kind its glyph (`WorkspaceFileGlyph`, §8.7).
25. **A view setting drawn into the document** — PDFKit draws a page the same way to save it as to
    show it, so a page appearance drawn into the page is saved into the file. Change only what the
    screen composites (§10.7a).
26. **A filter on PDFKit's views** — PDFKit's pages draw at 1× and leave the screen's resolution to
    the window server, so a filter on its views, which draws them offscreen first, blurs every page
    on a 2× screen. Filter what is on screen behind a view above them (`PDFPageAppearanceLens`,
    §10.7a).
