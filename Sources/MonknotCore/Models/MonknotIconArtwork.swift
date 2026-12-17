import CoreGraphics
import Foundation

/// How each `MonknotIcon` is drawn (design.md §8): on a 20 × 20 grid, with one line, one soft wash of
/// the same colour inside a closed shape and, where the sign needs it, one solid detail. Where one
/// thing lies over another, the one below stops short of it, as a strand does in a drawing of a knot.
///
/// The line's width is not part of the drawing: it is the same in points wherever a glyph sits, so a
/// large and a small glyph side by side read as one weight.
public enum MonknotIconArtwork {
    /// The grid's side. Shapes sit on shared keylines so that they read as one size: a square is 15
    /// wide with its line, a circle 16, a page 13 × 16.4 and a folder 16.8 × 14.2.
    public static let gridSize: CGFloat = 20

    public enum Layer: Sendable {
        /// A fill at the wash's opacity.
        case wash(String)
        /// A stroke of the glyph's line; `weight` multiplies it, for the letters B I U S.
        case line(String, weight: CGFloat = 1)
        /// A fill at full strength, its corners rounded a little.
        case solid(String)
        /// Takes away what is drawn so far along a path: `width` of it in grid units, or the line's
        /// width and its clearance.
        case gap(String, width: CGFloat? = nil)
        /// Takes away what is drawn so far inside a path.
        case hole(String)
    }

    public static func layers(for icon: MonknotIcon) -> [Layer] {
        switch icon {
        // MARK: Files
        case .note:
            return page + [.solid(pageFold), .line("M7.3 10.6h5.4M7.3 13.8h3.2")]
        case .page:
            return page + [.solid(pageFold)]
        case .pdf:
            return page + [.solid(pageFold), .solid(pageFoot), .gap(pdfLetters, width: 0.85)]
        case .plainText:
            let sheet = rect(4.2, 2.5, 11.6, 15, 3)
            return [.wash(sheet), .line(sheet), .line("M7.3 6.6h5.4M7.3 10h5.4M7.3 13.4h3.2")]
        case .webPage:
            let globe = circle(10, 10, 7.3)
            return [
                .wash(globe), .line(globe),
                .line("M2.7 10h14.6M10 2.7c2 2.1 3 4.5 3 7.3s-1 5.2-3 7.3c-2-2.1-3-4.5-3-7.3s1-5.2 3-7.3z")
            ]
        case .code:
            return tile + [.line("M8.3 7.2 5.7 10l2.6 2.8M11.7 7.2l2.6 2.8-2.6 2.8")]
        case .data:
            return tile + [.line(
                "M8.6 6.4c-1.4 0-1.9.6-1.9 1.7v.5c0 .9-.4 1.4-1.2 1.4.8 0 1.2.5 1.2 1.4v.5c0 1.1.5 1.7 1.9 1.7"
                    + "M11.4 6.4c1.4 0 1.9.6 1.9 1.7v.5c0 .9.4 1.4 1.2 1.4-.8 0-1.2.5-1.2 1.4v.5c0 1.1-.5 1.7-1.9 1.7"
            )]
        case .table:
            return tile + [
                .wash("M3.2 7.9V6.8a3.6 3.6 0 0 1 3.6-3.6h6.4a3.6 3.6 0 0 1 3.6 3.6v1.1z"),
                .line("M3.2 7.9h13.6M3.2 12.3h13.6M8.6 7.9v8.9")
            ]
        case .image:
            return tile + [
                .solid(circle(7.3, 7.3, 1.3)),
                .line("M3.6 14.6l3-2.9c.7-.6 1.6-.6 2.3 0l1 .9 2-2c.7-.7 1.7-.7 2.3 0l2.5 2.4")
            ]
        case .video:
            return tile + [.solid("M8.2 7.3v5.4c0 .7.7 1.1 1.3.7l4.1-2.7c.5-.3.5-1.1 0-1.4L9.5 6.6c-.6-.4-1.3 0-1.3.7z")]
        case .audio:
            return tile + [.line("M6.5 9v2M8.9 6.7v6.6M11.2 8.2v3.6M13.6 9.2v1.6")]

        // MARK: Folders
        case .folder:
            return [.wash(folder), .line(folder)]
        case .folderPlus:
            return [.wash(folder), .line(folder), .hole(circle(14.8, 14.4, 4.4)), .line("M14.8 11.7v5.4M12.1 14.4h5.4")]
        case .revealInFinder:
            return [.wash(folder), .line(folder), .line("M7.9 13.1l4-4M8.6 8.9H12v3.4")]

        // MARK: The window
        case .sidebar:
            return window + [.solid(rect(4.7, 6, 2.8, 8, 1))]
        case .terminalPanel:
            return window + [.solid(rect(12.5, 6, 2.8, 8, 1))]
        case .pageStrip:
            return [
                .solid(rect(4.2, 3, 11.6, 5.6, 1.8)), .line(rect(4.2, 3, 11.6, 5.6, 1.8)),
                .wash(rect(4.2, 11.4, 11.6, 5.6, 1.8)), .line(rect(4.2, 11.4, 11.6, 5.6, 1.8))
            ]
        case .back:
            return [.line("M16.4 10H3.8M8.8 4.8 3.6 10l5.2 5.2")]
        case .forward:
            return [.line("M3.6 10h12.6M11.2 4.8l5.2 5.2-5.2 5.2")]
        case .search:
            return [.wash(circle(8.8, 8.8, 5.8)), .line(circle(8.8, 8.8, 5.8)), .line("M13.1 13.1l3.9 3.9")]
        case .settings:
            return [.wash(gear), .hole(circle(10, 10, 2.4)), .line(gear), .line(circle(10, 10, 2.4))]
        case .terminal:
            return tile + [.line("M6.5 7.3 9.2 10l-2.7 2.7M11 12.8h2.7")]
        case .expand:
            return [.line("M11.6 8.4l4.9-4.9M12 3.4h4.6V8M8.4 11.6l-4.9 4.9M8 16.6H3.4V12")]
        case .contract:
            return [.line("M16.6 3.4l-4.9 4.9M16 8.4h-4.4V4M3.4 16.6l4.9-4.9M4 11.6h4.4V16")]
        case .outline:
            return [
                .line("M3.4 4.6h10.2M7.8 10h8.8M7.8 15.4h6"),
                .solid(circle(4.2, 10, 1.2)), .solid(circle(4.2, 15.4, 1.2))
            ]
        case .goToLine:
            return [
                .solid("M3 7.5v5c0 .6.6.9 1 .5l2.9-2.5c.3-.3.3-.7 0-1L4 7c-.4-.4-1-.1-1 .5z"),
                .line("M10 10h6.6M3.4 4h13.2M3.4 16h13.2")
            ]
        case .source:
            return codeSign
        case .preview:
            let eye = "M1.9 10c1.5-3.3 4.5-5.4 8.1-5.4s6.6 2.1 8.1 5.4c-1.5 3.3-4.5 5.4-8.1 5.4s-6.6-2.1-8.1-5.4z"
            return [.wash(eye), .line(eye), .solid(circle(10, 10, 2.5))]

        // MARK: Marks
        case .close:
            return [.line("M5.2 5.2l9.6 9.6M14.8 5.2l-9.6 9.6")]
        case .plus:
            return [.line("M10 3.8v12.4M3.8 10h12.4")]
        case .minus:
            return [.line("M3.8 10h12.4")]
        case .check:
            return [.line("M4 10.7l3.9 3.9L16 5.8")]
        case .more:
            return [.solid(circle(4.2, 10, 1.45)), .solid(circle(10, 10, 1.45)), .solid(circle(15.8, 10, 1.45))]
        case .chevronUp:
            return [.line("M5 12.4l5-5 5 5")]
        case .chevronDown:
            return [.line("M5 7.6l5 5 5-5")]
        case .chevronRight:
            return [.line("M7.6 5l5 5-5 5")]
        case .arrowUp:
            return [.line("M10 16.4V3.8M4.8 8.8L10 3.6l5.2 5.2")]
        case .arrowDown:
            return [.line("M10 3.6v12.6M4.8 11.2l5.2 5.2 5.2-5.2")]

        // MARK: Commands
        case .compose:
            return [
                .wash(tilePath),
                .line("M10.2 3.6H6.8a3.6 3.6 0 0 0-3.6 3.6v6.2a3.6 3.6 0 0 0 3.6 3.6H13a3.6 3.6 0 0 0 3.6-3.6V10"),
                .gap(pencil), .hole(pencil), .solid(pencil)
            ]
        case .rename:
            return [
                .wash("M9.4 5.8H5.4a2.6 2.6 0 0 0-2.6 2.6v3.2a2.6 2.6 0 0 0 2.6 2.6h4z"),
                .line("M9 5.8H5.4a2.6 2.6 0 0 0-2.6 2.6v3.2a2.6 2.6 0 0 0 2.6 2.6H9M15.8 5.9a2.6 2.6 0 0 1 1.6 2.4v3.4a2.6 2.6 0 0 1-1.6 2.4"),
                .line("M10.5 3.2c1.1 0 1.9.7 1.9 1.7v10.2c0 1-.8 1.7-1.9 1.7M14.3 3.2c-1.1 0-1.9.7-1.9 1.7M14.3 16.8c-1.1 0-1.9-.7-1.9-1.7")
            ]
        case .copy:
            return sheets
        case .duplicate:
            return sheets + [.line("M12.1 9.7v4.8M9.7 12.1h4.8")]
        case .cut:
            return [
                .line("M7.9 12.9 16.4 4"),
                .gap("M10.1 9.4l1.4 1.5"),
                .line("M7.9 7.1 16.4 16"),
                .wash(circle(6.1, 5.3, 2.5)), .line(circle(6.1, 5.3, 2.5)),
                .wash(circle(6.1, 14.7, 2.5)), .line(circle(6.1, 14.7, 2.5))
            ]
        case .paste:
            let board = rect(4.2, 3.8, 11.6, 13.6, 3)
            let clip = rect(7.2, 2.3, 5.6, 3.4, 1.4)
            return [.wash(board), .line(board), .gap(clip), .solid(clip)]
        case .trash:
            let can = "M4.8 5.6l.7 8.7a3.1 3.1 0 0 0 3.1 2.9h2.8a3.1 3.1 0 0 0 3.1-2.9l.7-8.7z"
            return [
                .wash(can),
                .line("M4.8 5.6l.7 8.7a3.1 3.1 0 0 0 3.1 2.9h2.8a3.1 3.1 0 0 0 3.1-2.9l.7-8.7"),
                .line("M3.2 5.6h13.6M7.5 5.4v-.8a1.8 1.8 0 0 1 1.8-1.8h1.4a1.8 1.8 0 0 1 1.8 1.8v.8")
            ]
        case .link:
            return chain
        case .unlink:
            return [
                .line("M11.7 13.3l-1.9 1.9a3.6 3.6 0 0 1-5-5l1.9-1.9"),
                .line("M8.3 6.7l1.9-1.9a3.6 3.6 0 0 1 5 5l-1.9 1.9"),
                .line("M3 6.4l1.7.5M6.4 3l.5 1.7M17 13.6l-1.7-.5M13.6 17l-.5-1.7")
            ]
        case .relativePath:
            return [
                .solid(circle(4.6, 4.8, 1.7)),
                .line("M8.2 4.8h4.2a2.6 2.6 0 0 1 0 5.2H7.6a2.6 2.6 0 0 0 0 5.2h4.2"),
                .wash(circle(15.2, 15.2, 1.9)), .line(circle(15.2, 15.2, 1.9))
            ]
        case .openLink:
            return [
                .wash(tilePath),
                .line("M9.2 3.6H6.8a3.6 3.6 0 0 0-3.6 3.6v6a3.6 3.6 0 0 0 3.6 3.6h6a3.6 3.6 0 0 0 3.6-3.6v-2.4"),
                .gap("M12.4 3.2h4.4v4.4M16.6 3.4l-6.8 6.8"),
                .line("M12.4 3.2h4.4v4.4M16.6 3.4l-6.8 6.8")
            ]
        case .save:
            return [
                .wash(disk),
                .line(disk),
                .line("M6.9 3.2v2.6a.8.8 0 0 0 .8.8h3.8a.8.8 0 0 0 .8-.8V3.2"),
                .line("M6.2 16.8v-4.2a1 1 0 0 1 1-1h5.6a1 1 0 0 1 1 1v4.2")
            ]
        case .share:
            return [
                .wash("M3.2 11.4v2.2a3.4 3.4 0 0 0 3.4 3.4h6.8a3.4 3.4 0 0 0 3.4-3.4v-2.2z"),
                .line("M3.2 11.4v2.2a3.4 3.4 0 0 0 3.4 3.4h6.8a3.4 3.4 0 0 0 3.4-3.4v-2.2"),
                .line("M10 11.8V3.2M6.2 6.8L10 3l3.8 3.8")
            ]
        case .exportPDF:
            return page + [.solid(pageFold), .line("M10 8.8v5.2M7.6 11.8l2.4 2.4 2.4-2.4")]
        case .undo:
            return [.line("M4 7.4h8.2a4.5 4.5 0 0 1 0 9H8.6M7.6 3.6 3.8 7.4l3.8 3.8")]
        case .redo:
            return [.line("M16 7.4H7.8a4.5 4.5 0 0 0 0 9h3.6M12.4 3.6l3.8 3.8-3.8 3.8")]
        case .reload:
            return [.line("M16.6 10.6a6.7 6.7 0 1 1-1.5-4.9l1.2 1.4M16.5 3.2v4h-4")]
        case .turnInto:
            return [
                .line("M3.5 9.4a6.6 6.6 0 0 1 11.6-3.7l1 1.2M16.3 3v4h-4"),
                .line("M16.5 10.6a6.6 6.6 0 0 1-11.6 3.7l-1-1.2M3.7 17v-4h4")
            ]
        case .collapseAll:
            return [.line("M3.4 10h13.2M10 2.4v4.2M7.4 4.6 10 7.2l2.6-2.6M10 17.6v-4.2M7.4 15.4l2.6-2.6 2.6 2.6")]
        case .pin:
            return [.wash(pinHead), .line(pinHead), .line("M10 12.6v4.8")]
        case .pinned:
            return [.solid(pinHead), .line(pinHead), .line("M10 12.6v4.8")]
        case .unpin:
            return [.wash(pinHead), .line(pinHead), .line("M10 12.6v4.8"), .gap("M3.6 3.6l12.8 12.8"), .line("M3.6 3.6l12.8 12.8")]
        case .closeOthers:
            return window + [.line("M7.8 7.8l4.4 4.4M12.2 7.8l-4.4 4.4")]
        case .matchCase:
            return [.line("M2.4 15.2 6.2 5l3.8 10.2M3.7 11.8h5"), .line(circle(14.2, 12.2, 2.8)), .line("M17 9.2v6")]
        case .wholeWord:
            return [
                .line(circle(6.2, 8.8, 2.2)), .line("M8.5 6.4v4.8"),
                .line(circle(13.8, 8.8, 2.2)), .line("M11.5 3.8v7.4"),
                .line("M2.8 13.6v1.2a1.6 1.6 0 0 0 1.6 1.6h11.2a1.6 1.6 0 0 0 1.6-1.6v-1.2")
            ]

        case .replace:
            return [.line("M3.8 6.8h11.4M12 3.4l3.4 3.4L12 10.2M16.2 13.2H4.8M8 9.8l-3.4 3.4L8 16.6")]

        // MARK: State
        case .info:
            return [.wash(disc), .line(disc), .solid(circle(10, 6.7, 1)), .line("M10 9.8v3.7")]
        case .tip:
            let bulb = "M7.2 13.5c0-1.2-.7-1.9-1.3-2.7a5.2 5.2 0 1 1 8.2 0c-.6.8-1.3 1.5-1.3 2.7z"
            return [.wash(bulb), .line(bulb), .line("M8 16.8h4")]
        case .important:
            return bubble + [.line("M10 6.2v2.6"), .solid(circle(10, 11.6, 0.95))]
        case .warning:
            return [.wash(triangle), .line(triangle), .line("M10 8v3"), .solid(circle(10, 13.7, 0.95))]
        case .warningFilled:
            return [.solid(triangle), .line(triangle), .hole("M9.2 7.6h1.6l-.3 3.8h-1z"), .hole(circle(10, 13.6, 0.95))]
        case .caution:
            let sign = "M7.3 2.9h5.4a2 2 0 0 1 1.4.6l2.4 2.4a2 2 0 0 1 .6 1.4v5.4a2 2 0 0 1-.6 1.4l-2.4 2.4a2 2 0 0 1-1.4.6H7.3a2 2 0 0 1-1.4-.6l-2.4-2.4a2 2 0 0 1-.6-1.4V7.3a2 2 0 0 1 .6-1.4l2.4-2.4a2 2 0 0 1 1.4-.6z"
            return [.wash(sign), .line(sign), .line("M10 6.5v3.7"), .solid(circle(10, 13.3, 1))]
        case .success:
            return [.wash(disc), .line(disc), .line("M6.8 10.3l2.2 2.2 4.2-4.6")]
        case .ambiguous:
            return [
                .line("M10 17V12.6c0-2.4-1.4-3.4-3.2-4.2C5 7.6 4.2 6.6 4.2 4.6M10 12.6c0-2.4 1.4-3.4 3.2-4.2 1.8-.8 2.6-1.8 2.6-3.8"),
                .solid(circle(4.2, 4.2, 1.5)), .solid(circle(15.8, 4.2, 1.5))
            ]
        case .leadsTo:
            return [.line("M4 3.6v4.8A3.6 3.6 0 0 0 7.6 12h8.2M12.2 8l4 4-4 4")]

        // MARK: Blocks and text
        case .textStyle:
            return [.line("M4 6.4V5a1.4 1.4 0 0 1 1.4-1.4h9.2A1.4 1.4 0 0 1 16 5v1.4M10 3.6v12.8M7.6 16.4h4.8")]
        case .bulletedList:
            return [.solid(circle(4, 4.6, 1.3)), .solid(circle(4, 10, 1.3)), .solid(circle(4, 15.4, 1.3)), .line("M8 4.6h8.6M8 10h8.6M8 15.4h5.6")]
        case .numberedList:
            return [.line("M3 4.3l1.4-1v5M2.9 12.7a1.4 1.4 0 1 1 2.5 1L2.9 16.7h2.8", weight: 0.85), .line("M9 5.8h7.6M9 14.6h7.6")]
        case .checklist:
            return [.line("M2.6 5.7l1.5 1.5L6.8 4"), .wash(circle(4.7, 14.3, 1.9)), .line(circle(4.7, 14.3, 1.9)), .line("M10 5.7h6.6M10 14.3h6.6")]
        case .toggleList:
            return [.solid("M3.2 4v4.2c0 .6.7.9 1.1.5l2.5-2.1c.3-.3.3-.7 0-1L4.3 3.5c-.4-.4-1.1-.1-1.1.5z"), .line("M10 6.1h6.6M10 11h6.6M10 15.9h3.8")]
        case .callout:
            return bubble + [.line("M6.8 7.2h6.4M6.8 10.6h3.8")]
        case .quote:
            return [.line("M4 4.2v11.6", weight: 1.5), .line("M8.6 5.4h8M8.6 10h8M8.6 14.6h4.6")]
        case .divider:
            return [.wash(rect(4, 3, 12, 4, 1.4)), .wash(rect(4, 13, 12, 4, 1.4)), .line("M3 10h14")]
        case .pageLink:
            return page + [.solid(pageFold), .line("M7.6 14l4.4-4.4M8.6 9.4h3.6V13")]
        case .sound:
            let speaker = "M2.8 8.4v3.2A1.6 1.6 0 0 0 4.4 13.2h1.5l2.9 2.6c.7.6 1.7.1 1.7-.8V5c0-.9-1-1.4-1.7-.8L5.9 6.8H4.4a1.6 1.6 0 0 0-1.6 1.6z"
            return [.wash(speaker), .line(speaker), .line("M13.3 7.6a3.8 3.8 0 0 1 0 4.8M15.7 5a7.6 7.6 0 0 1 0 10")]
        case .attachment:
            return [.line("M16.3 9.8l-6.1 6.1a3.9 3.9 0 0 1-5.5-5.5l6.4-6.4a2.6 2.6 0 0 1 3.7 3.7l-6.3 6.3a1.3 1.3 0 0 1-1.85-1.85l5.5-5.5")]
        case .bookmark:
            let ribbon = "M5 5.8a3 3 0 0 1 3-3h4a3 3 0 0 1 3 3v10.3c0 .9-1 1.4-1.7.9L10 14.7 6.7 17c-.7.5-1.7 0-1.7-.9z"
            return [.wash(ribbon), .line(ribbon)]
        case .contents:
            return tile + [.solid(circle(6.6, 7.3, 1)), .solid(circle(6.6, 10, 1)), .solid(circle(6.6, 12.7, 1)), .line("M9.3 7.3h4.3M9.3 10h4.3M9.3 12.7h2.4")]
        case .calendar:
            let sheet = rect(3.2, 4, 13.6, 13, 3.4)
            return [.wash(sheet), .line(sheet), .line("M3.2 8.4h13.6M6.8 2.6v2.6M13.2 2.6v2.6"), .solid(circle(12.9, 12.9, 1.3))]
        case .emoji:
            return [.wash(disc), .line(disc), .solid(circle(7.5, 8.2, 1.05)), .solid(circle(12.5, 8.2, 1.05)), .line("M6.7 11.9c.8 1.2 1.9 1.8 3.3 1.8s2.5-.6 3.3-1.8")]
        case .bold:
            return [.line("M5.8 3.8h4.7a3.05 3.05 0 0 1 0 6.1H5.8zM5.8 9.9h5.5a3.15 3.15 0 0 1 0 6.3H5.8z", weight: 1.6)]
        case .italic:
            return [.line("M8.6 3.8h5.6M5.8 16.2h5.6M11.7 3.8 8.3 16.2", weight: 1.15)]
        case .underline:
            return [.line("M5.6 3.2v5.2a4.4 4.4 0 0 0 8.8 0V3.2M4.4 16.8h11.2", weight: 1.15)]
        case .strikethrough:
            return [.line("M14 6c-.5-1.6-1.9-2.6-4-2.6-2.4 0-4 1.2-4 3.1 0 1.6 1 2.6 3 3.2M6 14c.5 1.6 2 2.6 4.1 2.6 2.5 0 4.1-1.2 4.1-3.2 0-.8-.2-1.4-.6-1.9M3 10h14", weight: 1.15)]
        case .inlineCode:
            return codeSign
        case .alignLeft:
            return [.line("M3.4 4h13.2M3.4 8h7.6M3.4 12h13.2M3.4 16h7.6")]
        case .alignCenter:
            return [.line("M3.4 4h13.2M6.2 8h7.6M3.4 12h13.2M6.2 16h7.6")]
        case .alignRight:
            return [.line("M3.4 4h13.2M9 8h7.6M3.4 12h13.2M9 16h7.6")]
        case .rowAbove:
            return [.wash(rect(3.2, 11.2, 13.6, 5.6, 2)), .line(rect(3.2, 11.2, 13.6, 5.6, 2)), .line("M10 2.6v5.6M7.2 5.4h5.6")]
        case .rowBelow:
            return [.wash(rect(3.2, 3.2, 13.6, 5.6, 2)), .line(rect(3.2, 3.2, 13.6, 5.6, 2)), .line("M10 11.8v5.6M7.2 14.6h5.6")]
        case .columnLeft:
            return [.wash(rect(11.2, 3.2, 5.6, 13.6, 2)), .line(rect(11.2, 3.2, 5.6, 13.6, 2)), .line("M2.6 10h5.6M5.4 7.2v5.6")]
        case .columnRight:
            return [.wash(rect(3.2, 3.2, 5.6, 13.6, 2)), .line(rect(3.2, 3.2, 5.6, 13.6, 2)), .line("M11.8 10h5.6M14.6 7.2v5.6")]

        // MARK: PDF and image tools
        case .select:
            let arrow = "M4.3 4.9l3.6 10.8c.3.9 1.5.9 1.9.1l1.8-3.9c.1-.2.2-.3.4-.4l3.9-1.8c.8-.4.8-1.6-.1-1.9L5.5 3.9c-.8-.3-1.5.3-1.2 1z"
            return [.wash(arrow), .line(arrow)]
        case .highlighter:
            let barrel = "M8.2 9.8l5.3-6.1a1.5 1.5 0 0 1 2.2-.1l1.3 1.3a1.5 1.5 0 0 1-.1 2.2l-6.1 5.3z"
            return [
                .wash(barrel), .line(barrel),
                .solid("M7.4 10.3l2.9 2.9-1.5 1.6c-.3.3-.6.4-1 .4H5.6c-.6 0-.8-.6-.5-1l.5-.6v-1c0-.4.1-.7.4-1z"),
                .line("M3.2 17.4h13.6")
            ]
        case .pen:
            let barrel = "M3.5 16.5l.8-3.6c.1-.4.3-.7.6-1l8-8a2.15 2.15 0 0 1 3.1 3.1l-8 8c-.3.3-.6.5-1 .6z"
            return [
                .wash(barrel), .line(barrel), .line("M11.2 5.6l3.1 3.1M12 16.6h4.6"),
                .solid("M3.5 16.5l.6-2.8 2.2 2.2z")
            ]
        case .eraser:
            let block = "M3.5 11.5l7.3-7.3a2.3 2.3 0 0 1 3.2 0l2.3 2.3a2.3 2.3 0 0 1 0 3.2l-6.6 6.6H7.5l-4-4a.57.57 0 0 1 0-.8z"
            return [
                .wash(block),
                .solid("M7.4 7.6l5.5 5.5-3.2 3.2H7.5l-4-4a.57.57 0 0 1 0-.8z"),
                .line(block), .line("M9.7 16.3h7")
            ]
        case .textBox:
            return [.wash(tilePath), .line(tilePath), .line("M6.8 7.6V6.8h6.4v.8M10 6.8v6.5M8.7 13.3h2.6")]
        case .textCursor:
            return [.line("M7.4 3c1.5 0 2.6.9 2.6 2.2v9.6c0 1.3-1.1 2.2-2.6 2.2M12.6 3c-1.5 0-2.6.9-2.6 2.2M12.6 17c-1.5 0-2.6-.9-2.6-2.2M8.2 10h3.6")]
        case .pages:
            return [.wash(rect(3.2, 8, 13.6, 9, 2.8)), .line(rect(3.2, 8, 13.6, 9, 2.8)), .line("M5 5.3h10M7 2.7h6")]
        case .comments:
            let sheet = "M6.8 3.2h6.4a3.6 3.6 0 0 1 3.6 3.6v4.8l-5.2 5.2H6.8a3.6 3.6 0 0 1-3.6-3.6V6.8a3.6 3.6 0 0 1 3.6-3.6z"
            return [
                .wash(sheet), .line(sheet),
                .solid("M11.4 16.6v-2.6a2.6 2.6 0 0 1 2.6-2.6h2.6z"),
                .line("M6.8 7.3h6.4M6.8 10.5h2.8")
            ]
        case .brightPage:
            return [.wash(circle(10, 10, 3.2)), .line(circle(10, 10, 3.2)), .line(sunRays(from: 5.9, to: 7.7))]
        case .dimPage:
            return [.wash(circle(10, 10, 3.2)), .line(circle(10, 10, 3.2)), .line(sunRays(from: 6.3, to: 6.35))]
        case .darkPage:
            let moon = "M16.7 11.7a7 7 0 1 1-8.4-8.4c.6-.1.9.5.6 1a5.3 5.3 0 0 0 6.8 6.8c.5-.3 1.1 0 1 .6z"
            return [.wash(moon), .line(moon)]

        // MARK: Settings
        case .appearance:
            return [.line(disc), .solid("M10 2.7a7.3 7.3 0 0 1 0 14.6z")]
        case .keyboard:
            let board = rect(2.2, 4.6, 15.6, 10.8, 3)
            return [
                .wash(board), .line(board),
                .solid(circle(5.8, 8.3, 0.9)), .solid(circle(8.6, 8.3, 0.9)), .solid(circle(11.4, 8.3, 0.9)), .solid(circle(14.2, 8.3, 0.9)),
                .line("M7 11.9h6")
            ]
        case .grip:
            return [4.8, 10, 15.2].flatMap { y in [Layer.solid(circle(7.1, y, 1.3)), .solid(circle(12.9, y, 1.3))] }
        case .tabKey:
            return [.line("M2.8 10h11M9.4 5.6l4.4 4.4-4.4 4.4M17.2 4.8v10.4")]
        case .deleteKey:
            return [.line(deleteKey), .line("M9.2 7.6l4.8 4.8M14 7.6l-4.8 4.8")]
        case .disclosure:
            return [.solid("M5.8 5.1v9.8c0 1.1 1.2 1.7 2.1 1l6.3-4.9a1.27 1.27 0 0 0 0-2L7.9 4.1c-.9-.7-2.1-.1-2.1 1z")]
        }
    }

    // MARK: - For the page

    /// The glyph as a CSS image, its line `lineWidth` wide in grid units, for what Preview's stylesheet
    /// draws itself: the block handles, a toggle's triangle, a task's tick. For a glyph without gaps or
    /// holes. The SVG namespace is a name, not an address; its colon is percent-encoded so the page holds
    /// no `http:` at all (the preview loads nothing from the network).
    public static func cssImage(_ icon: MonknotIcon, lineWidth: CGFloat, color: String = "#000000") -> String {
        let shapes = layers(for: icon).map { layer -> String in
            switch layer {
            case .wash(let data):
                return "<path d='\(data)' fill-opacity='.2' stroke='none'/>"
            case .line(let data, let weight):
                return "<path d='\(data)' fill='none' stroke-width='\(lineWidth * weight)'/>"
            case .solid(let data):
                return "<path d='\(data)' stroke-width='.5'/>"
            case .gap, .hole:
                assertionFailure("\(icon) has parts taken away, which this image leaves in")
                return ""
            }
        }.joined()
        let color = color.replacingOccurrences(of: "#", with: "%23")
        return "url(\"data:image/svg+xml;charset=utf-8,<svg xmlns='http%3A//www.w3.org/2000/svg' viewBox='0 0 20 20' "
            + "fill='\(color)' stroke='\(color)' stroke-linecap='round' stroke-linejoin='round'>\(shapes)</svg>\")"
    }

    // MARK: - Shapes several glyphs share

    /// A floppy disk, its corner cut: what Save has looked like since it was one.
    private static let disk = "M5.8 3.2h6.7a2 2 0 0 1 1.4.6l2.3 2.3a2 2 0 0 1 .6 1.4v6.7a2.6 2.6 0 0 1-2.6 2.6H5.8a2.6 2.6 0 0 1-2.6-2.6V5.8a2.6 2.6 0 0 1 2.6-2.6z"

    /// The delete key's cap, pointing at what it removes.
    private static let deleteKey = "M7.4 3.6h8.6a2.2 2.2 0 0 1 2.2 2.2v8.4a2.2 2.2 0 0 1-2.2 2.2H7.4a2.2 2.2 0 0 1-1.7-.8L1.9 10l3.8-5.6A2.2 2.2 0 0 1 7.4 3.6z"

    private static let pagePath = "M11.4 2.5H7.2a3 3 0 0 0-3 3v9a3 3 0 0 0 3 3h5.6a3 3 0 0 0 3-3V6.9z"
    private static let page: [Layer] = [.wash(pagePath), .line(pagePath)]
    private static let pageFold = "M11.2 2.7v2.4a2 2 0 0 0 2 2h2.4z"
    private static let pageFoot = "M4.2 9.6h11.6v4.9a3 3 0 0 1-3 3H7.2a3 3 0 0 1-3-3z"
    private static let pdfLetters = "M5.9 15.6v-4.2h1a1.2 1.2 0 0 1 0 2.4h-1M9.2 11.4v4.2h.5a1.5 1.5 0 0 0 1.5-1.5v-1.2a1.5 1.5 0 0 0-1.5-1.5zM14.5 11.4h-1.7v4.2M12.8 13.5h1.5"
    private static let tilePath = rect(3.2, 3.2, 13.6, 13.6, 3.6)
    private static let tile: [Layer] = [.wash(tilePath), .line(tilePath)]
    private static let disc = circle(10, 10, 7.3)
    private static let windowPath = rect(2.4, 3.8, 15.2, 12.4, 3.4)
    private static let window: [Layer] = [.wash(windowPath), .line(windowPath)]
    private static let folder = "M2.3 6.6a2.8 2.8 0 0 1 2.8-2.8h2c.8 0 1.5.3 2 .9l.6.7c.4.4.9.6 1.5.6h3.7a2.8 2.8 0 0 1 2.8 2.8v4.6a2.8 2.8 0 0 1-2.8 2.8H5.1a2.8 2.8 0 0 1-2.8-2.8z"
    private static let pencil = "M9.2 8.5l5.7-5.7a1.65 1.65 0 0 1 2.3 2.3l-5.7 5.7c-.2.2-.4.3-.6.4l-2.2.6c-.3.1-.6-.2-.5-.5l.6-2.2c.1-.2.2-.4.4-.6z"
    private static let triangle = "M8.4 3.7a1.85 1.85 0 0 1 3.2 0l5.8 10.3a1.85 1.85 0 0 1-1.6 2.8H4.2a1.85 1.85 0 0 1-1.6-2.8z"
    private static let pinHead = "M7.3 2.7h5.4v4.7c0 .6.2 1.1.6 1.5l1.6 1.8c.7.7.2 1.9-.8 1.9H5.9c-1 0-1.5-1.2-.8-1.9l1.6-1.8c.4-.4.6-.9.6-1.5z"
    private static let bubble: [Layer] = {
        let path = "M6.2 3h7.6a3.4 3.4 0 0 1 3.4 3.4v4.8a3.4 3.4 0 0 1-3.4 3.4h-3.4l-3.3 2.6c-.5.4-1.2 0-1.2-.6v-2a3.4 3.4 0 0 1-3.1-3.4V6.4A3.4 3.4 0 0 1 6.2 3z"
        return [.wash(path), .line(path)]
    }()
    private static let sheets: [Layer] = [
        .line("M13.2 4.8A2.6 2.6 0 0 0 10.8 3.2H5.8a2.6 2.6 0 0 0-2.6 2.6v5a2.6 2.6 0 0 0 1.6 2.4"),
        .wash(rect(7.2, 7.2, 9.8, 9.8, 2.8)), .line(rect(7.2, 7.2, 9.8, 9.8, 2.8))
    ]
    /// Two links through each other: each passes over the other once.
    private static let chain: [Layer] = [
        .line("M8.7 11.3a3.6 3.6 0 0 0 5.1 0l2.1-2.1a3.6 3.6 0 0 0-5.1-5.1l-1 1"),
        .line("M11.3 8.7a3.6 3.6 0 0 0-5.1 0l-2.1 2.1a3.6 3.6 0 0 0 5.1 5.1l1-1")
    ]

    private static let codeSign: [Layer] = [.line("M6.2 5.4 2.4 10l3.8 4.6M13.8 5.4 17.6 10l-3.8 4.6M11.6 3.8 8.4 16.2")]

    private static let gear = gearPath(teeth: 8, outer: 7.7, inner: 5.9)

    // MARK: - Building paths

    static func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> String {
        "M\(x - radius) \(y)a\(radius) \(radius) 0 1 1 \(radius * 2) 0a\(radius) \(radius) 0 1 1 \(-radius * 2) 0z"
    }

    static func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> String {
        let r = radius
        return "M\(x + r) \(y)h\(width - 2 * r)a\(r) \(r) 0 0 1 \(r) \(r)v\(height - 2 * r)a\(r) \(r) 0 0 1 \(-r) \(r)"
            + "h\(2 * r - width)a\(r) \(r) 0 0 1 \(-r) \(-r)v\(2 * r - height)a\(r) \(r) 0 0 1 \(r) \(-r)z"
    }

    private static func sunRays(from inner: CGFloat, to outer: CGFloat) -> String {
        (0..<8).map { index in
            let angle = CGFloat(index) * .pi / 4
            return "M\(10 + cos(angle) * inner) \(10 + sin(angle) * inner)L\(10 + cos(angle) * outer) \(10 + sin(angle) * outer)"
        }.joined()
    }

    /// A gear whose corners are all rounded by a third of their shorter side.
    private static func gearPath(teeth: Int, outer: CGFloat, inner: CGFloat) -> String {
        let step = 2 * CGFloat.pi / CGFloat(teeth)
        var corners: [CGPoint] = []
        for tooth in 0..<teeth {
            let middle = CGFloat(tooth) * step - .pi / 2
            for (radius, offset) in [(inner, -0.31), (outer, -0.17), (outer, 0.17), (inner, 0.31)] {
                let angle = middle + step * CGFloat(offset)
                corners.append(CGPoint(x: 10 + cos(angle) * radius, y: 10 + sin(angle) * radius))
            }
        }
        var path = ""
        for index in corners.indices {
            let corner = corners[index]
            let before = corners[(index + corners.count - 1) % corners.count]
            let after = corners[(index + 1) % corners.count]
            func toward(_ other: CGPoint) -> CGPoint {
                let length = hypot(other.x - corner.x, other.y - corner.y)
                let share = min(0.45, 0.8 / length)
                return CGPoint(x: corner.x + (other.x - corner.x) * share, y: corner.y + (other.y - corner.y) * share)
            }
            let start = toward(before), end = toward(after)
            path += "\(index == 0 ? "M" : "L")\(start.x) \(start.y)Q\(corner.x) \(corner.y) \(end.x) \(end.y)"
        }
        return path + "Z"
    }
}
