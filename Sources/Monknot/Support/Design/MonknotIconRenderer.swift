import AppKit
import MonknotCore

/// Draws a `MonknotIcon` into any context, and keeps the images the chrome shows. Every glyph is one
/// template image: its line and its wash differ only in opacity, so one colour tints all of it.
enum MonknotIconRenderer {
    /// The fill inside a closed shape, as a share of the glyph's own colour.
    static let washOpacity: CGFloat = 0.2
    /// What a line keeps clear of the line under it, as a share of the grid.
    private static let clearance: CGFloat = 1.1

    /// A glyph in a square `side` points wide with a line `lineWidth` points thick.
    static func image(_ icon: MonknotIcon, side: CGFloat, lineWidth: CGFloat) -> NSImage {
        let key = Key(icon: icon, side: side, lineWidth: lineWidth)
        if let cached = cache.object(forKey: key) { return cached }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(icon, in: bounds, lineWidth: lineWidth, context: context)
            return true
        }
        image.isTemplate = true
        cache.setObject(image, forKey: key)
        return image
    }

    /// Draws in `bounds` of a context whose y axis points down.
    static func draw(
        _ icon: MonknotIcon, in bounds: CGRect, lineWidth: CGFloat, color: CGColor = .black, context: CGContext
    ) {
        let scale = bounds.width / MonknotIconArtwork.gridSize
        guard scale > 0 else { return }
        let line = lineWidth / scale
        context.saveGState()
        context.translateBy(x: bounds.minX, y: bounds.minY)
        context.scaleBy(x: scale, y: scale)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setFillColor(color)
        context.setStrokeColor(color)
        for layer in MonknotIconArtwork.layers(for: icon) {
            switch layer {
            case .wash(let data):
                fill(data, alpha: washOpacity, in: context)
            case .line(let data, let weight):
                stroke(data, width: line * weight, in: context)
            case .solid(let data):
                fill(data, alpha: 1, in: context)
                stroke(data, width: 0.5, in: context)
            case .gap(let data, let width):
                context.setBlendMode(.clear)
                stroke(data, width: width ?? line + 2 * clearance, in: context)
                context.setBlendMode(.normal)
            case .hole(let data):
                context.setBlendMode(.clear)
                fill(data, alpha: 1, in: context)
                context.setBlendMode(.normal)
            }
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private static func fill(_ data: String, alpha: CGFloat, in context: CGContext) {
        guard let path = paths.path(data) else { return }
        context.saveGState()
        context.setAlpha(alpha)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
    }

    private static func stroke(_ data: String, width: CGFloat, in context: CGContext) {
        guard let path = paths.path(data) else { return }
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
    }

    private final class Key: NSObject {
        let icon: MonknotIcon
        let side: CGFloat
        let lineWidth: CGFloat

        init(icon: MonknotIcon, side: CGFloat, lineWidth: CGFloat) {
            self.icon = icon
            self.side = side
            self.lineWidth = lineWidth
        }

        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(icon)
            hasher.combine(side)
            hasher.combine(lineWidth)
            return hasher.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? Key else { return false }
            return icon == other.icon && side == other.side && lineWidth == other.lineWidth
        }
    }

    private static let cache: NSCache<Key, NSImage> = {
        let cache = NSCache<Key, NSImage>()
        cache.countLimit = 600
        return cache
    }()
    private static let paths = PathCache()

    /// Parsed drawings. A glyph is drawn off the main thread when AppKit renders an image there.
    private final class PathCache: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String: CGPath] = [:]

        func path(_ data: String) -> CGPath? {
            lock.lock()
            defer { lock.unlock() }
            if let path = paths[data] { return path }
            let path = SVGPathData.path(data)
            assert(path != nil, "Not path data: \(data)")
            paths[data] = path
            return path
        }
    }
}
