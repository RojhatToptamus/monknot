import CoreGraphics
import Foundation

/// Reads SVG path data (the `d` attribute: M L H V C S Q A Z, absolute or relative) into a `CGPath`.
/// `MonknotIconArtwork` writes its drawings in it.
/// https://www.w3.org/TR/SVG11/paths.html
public enum SVGPathData {
    /// The path, or nil when `data` is not path data.
    public static func path(_ data: String) -> CGPath? {
        var reader = Reader(data)
        let path = CGMutablePath()
        var command: Character?
        var current = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?

        while !reader.isAtEnd {
            if let next = reader.readCommand() {
                command = next
            } else if command == nil || command == "Z" || command == "z" {
                return nil
            }
            guard let active = command else { return nil }
            let isRelative = active.isLowercase
            func point() -> CGPoint? {
                guard let x = reader.readNumber(), let y = reader.readNumber() else { return nil }
                return isRelative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            }
            var control: CGPoint?
            switch active.uppercased() {
            case "M":
                guard let next = point() else { return nil }
                path.move(to: next)
                current = next
                start = next
                // Further pairs after a move are lines.
                command = isRelative ? "l" : "L"
            case "L":
                guard let next = point() else { return nil }
                path.addLine(to: next)
                current = next
            case "H":
                guard let x = reader.readNumber() else { return nil }
                current.x = isRelative ? current.x + x : x
                path.addLine(to: current)
            case "V":
                guard let y = reader.readNumber() else { return nil }
                current.y = isRelative ? current.y + y : y
                path.addLine(to: current)
            case "C":
                guard let first = point(), let second = point(), let next = point() else { return nil }
                path.addCurve(to: next, control1: first, control2: second)
                control = second
                current = next
            case "S":
                guard let second = point(), let next = point() else { return nil }
                let first = lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                path.addCurve(to: next, control1: first, control2: second)
                control = second
                current = next
            case "Q":
                guard let middle = point(), let next = point() else { return nil }
                path.addQuadCurve(to: next, control: middle)
                current = next
            case "A":
                guard let radiusX = reader.readNumber(), let radiusY = reader.readNumber(),
                      let rotation = reader.readNumber(),
                      let isLarge = reader.readFlag(), let sweeps = reader.readFlag(),
                      let next = point()
                else { return nil }
                addArc(to: path, from: current, to: next, radii: CGSize(width: radiusX, height: radiusY),
                       rotation: rotation * .pi / 180, isLarge: isLarge, sweeps: sweeps)
                current = next
            case "Z":
                path.closeSubpath()
                current = start
            default:
                return nil
            }
            lastControl = control
        }
        return path.isEmpty ? nil : path
    }

    /// An elliptical arc between two points, as curves of at most a quarter turn each.
    /// https://www.w3.org/TR/SVG11/implnote.html#ArcConversionEndpointToCenter
    private static func addArc(
        to path: CGMutablePath, from start: CGPoint, to end: CGPoint, radii: CGSize,
        rotation: CGFloat, isLarge: Bool, sweeps: Bool
    ) {
        var rx = abs(radii.width), ry = abs(radii.height)
        guard start != end else { return }
        guard rx > 0, ry > 0 else {
            path.addLine(to: end)
            return
        }
        let cosine = cos(rotation), sine = sin(rotation)
        let dx = (start.x - end.x) / 2, dy = (start.y - end.y) / 2
        let x = cosine * dx + sine * dy, y = -sine * dx + cosine * dy
        let reach = (x * x) / (rx * rx) + (y * y) / (ry * ry)
        if reach > 1 {
            rx *= sqrt(reach)
            ry *= sqrt(reach)
        }
        let below = rx * rx * y * y + ry * ry * x * x
        let factor = sqrt(max(0, (rx * rx * ry * ry - below) / below)) * (isLarge == sweeps ? -1 : 1)
        let centerX = factor * rx * y / ry, centerY = -factor * ry * x / rx
        let center = CGPoint(
            x: cosine * centerX - sine * centerY + (start.x + end.x) / 2,
            y: sine * centerX + cosine * centerY + (start.y + end.y) / 2
        )
        let from = atan2((y - centerY) / ry, (x - centerX) / rx)
        let to = atan2((-y - centerY) / ry, (-x - centerX) / rx)
        var turn = to - from
        if sweeps, turn < 0 { turn += 2 * .pi }
        if !sweeps, turn > 0 { turn -= 2 * .pi }

        let pieces = max(1, Int(ceil(abs(turn) / (.pi / 2) - 0.0001)))
        let step = turn / CGFloat(pieces)
        let reachOfControl = 4 / 3 * tan(step / 4)
        func place(_ unitX: CGFloat, _ unitY: CGFloat) -> CGPoint {
            CGPoint(
                x: center.x + cosine * rx * unitX - sine * ry * unitY,
                y: center.y + sine * rx * unitX + cosine * ry * unitY
            )
        }
        for piece in 0..<pieces {
            let a = from + CGFloat(piece) * step, b = a + step
            path.addCurve(
                to: piece == pieces - 1 ? end : place(cos(b), sin(b)),
                control1: place(cos(a) - reachOfControl * sin(a), sin(a) + reachOfControl * cos(a)),
                control2: place(cos(b) + reachOfControl * sin(b), sin(b) - reachOfControl * cos(b))
            )
        }
    }

    /// Path data's grammar: numbers run together where nothing is ambiguous ("1-2", ".5.5", "0 01").
    private struct Reader {
        private let bytes: [UInt8]
        private var index = 0

        init(_ text: String) {
            bytes = Array(text.utf8)
            skipSeparators()
        }

        var isAtEnd: Bool { index >= bytes.count }

        private mutating func skipSeparators() {
            while index < bytes.count, bytes[index] == 0x2C || bytes[index] <= 0x20 { index += 1 }
        }

        mutating func readCommand() -> Character? {
            guard index < bytes.count else { return nil }
            let letter = Character(UnicodeScalar(bytes[index]))
            guard letter.isLetter, letter != "e", letter != "E" else { return nil }
            index += 1
            skipSeparators()
            return letter
        }

        mutating func readFlag() -> Bool? {
            guard index < bytes.count, bytes[index] == 0x30 || bytes[index] == 0x31 else { return nil }
            defer { skipSeparators() }
            index += 1
            return bytes[index - 1] == 0x31
        }

        mutating func readNumber() -> CGFloat? {
            let start = index
            func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }
            if index < bytes.count, bytes[index] == 0x2D || bytes[index] == 0x2B { index += 1 }
            var hasPoint = false
            while index < bytes.count {
                if isDigit(bytes[index]) {
                    index += 1
                } else if bytes[index] == 0x2E, !hasPoint {
                    hasPoint = true
                    index += 1
                } else if bytes[index] == 0x65 || bytes[index] == 0x45, index > start {
                    index += 1
                    if index < bytes.count, bytes[index] == 0x2D || bytes[index] == 0x2B { index += 1 }
                } else {
                    break
                }
            }
            guard let value = Double(String(decoding: bytes[start..<index], as: UTF8.self)) else {
                index = start
                return nil
            }
            skipSeparators()
            return CGFloat(value)
        }
    }
}
