import CoreText
import Foundation

/// How a list shortens a name that does not fit (design.md §10.4).
public enum FileNameElision {
    /// `name`, or its start, an ellipsis and, for a file, its extension: `Weekly plan for the n…md`.
    /// The start is what tells siblings apart (a number, a date), and while the width changes only the
    /// letter before the ellipsis does. A space or a mark before the ellipsis is dropped, so the two
    /// never run together.
    public static func elided(_ name: String, toFit width: CGFloat, font: CTFont) -> String {
        guard self.width(of: name, font: font) > width else { return name }
        let pathExtension = (name as NSString).pathExtension
        let isFile = !pathExtension.isEmpty && WorkspaceDocumentSupport.isKnownFileExtension(pathExtension)
        let stem = isFile ? String(name.dropLast(pathExtension.count + 1)) : name
        let tail = "\u{2026}" + (isFile ? pathExtension : "")
        let count = CTTypesetterSuggestClusterBreak(
            CTTypesetterCreateWithAttributedString(attributed(stem, font: font)),
            0,
            Double(max(0, width - self.width(of: tail, font: font)))
        )
        var start = Substring((stem as NSString).substring(to: min(count, (stem as NSString).length)))
        func isWhole(_ start: Substring) -> Bool {
            guard let last = start.last else { return true }
            // Letters from another font measure a little wider beside the ellipsis than alone.
            return !last.isWhitespace && !last.isPunctuation && self.width(of: start + tail, font: font) <= width
        }
        while !isWhole(start) { start.removeLast() }
        return start + tail
    }

    private static func attributed(_ text: String, font: CTFont) -> CFAttributedString {
        NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
    }

    private static func width(of text: String, font: CTFont) -> CGFloat {
        CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed(text, font: font)), nil, nil, nil)
    }
}
