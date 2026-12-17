import CoreGraphics
import XCTest
@testable import MonknotCore

final class MonknotIconArtworkTests: XCTestCase {
    /// Every drawing is valid path data, stays inside its square with its line, and sits in the middle
    /// of it, so glyphs line up in a column whatever they show.
    func testEveryIconIsDrawnInsideItsSquareAndCentred() throws {
        let line: CGFloat = 1.4
        for icon in MonknotIcon.allCases {
            var ink = CGRect.null
            for layer in MonknotIconArtwork.layers(for: icon) {
                let data: String, reach: CGFloat, draws: Bool
                switch layer {
                case .wash(let path), .solid(let path): (data, reach, draws) = (path, 0, true)
                case .line(let path, let weight): (data, reach, draws) = (path, line * weight / 2, true)
                case .gap(let path, _), .hole(let path): (data, reach, draws) = (path, 0, false)
                }
                let path = try XCTUnwrap(SVGPathData.path(data), "\(icon): \(data)")
                if draws { ink = ink.union(path.boundingBoxOfPath.insetBy(dx: -reach, dy: -reach)) }
            }
            let square = CGRect(x: 0, y: 0, width: MonknotIconArtwork.gridSize, height: MonknotIconArtwork.gridSize)
            XCTAssertTrue(square.insetBy(dx: 1, dy: 1).contains(ink), "\(icon) draws to \(ink)")
            XCTAssertEqual(ink.midX, square.midX, accuracy: 0.65, "\(icon) is off centre")
            XCTAssertEqual(ink.midY, square.midY, accuracy: 0.65, "\(icon) is off centre")
        }
    }

    func testPathDataReadsEveryCommandItIsGiven() throws {
        // Numbers run together, a move's further pairs are lines, and arcs end where they say.
        let triangle = try XCTUnwrap(SVGPathData.path("M1-2 3.5.5-1 0z"))
        XCTAssertEqual(triangle.boundingBoxOfPath, CGRect(x: -1, y: -2, width: 4.5, height: 2.5))
        let box = try XCTUnwrap(SVGPathData.path("m2 2h6v4H2V2"))
        XCTAssertEqual(box.boundingBoxOfPath, CGRect(x: 2, y: 2, width: 6, height: 4))
        let circle = try XCTUnwrap(SVGPathData.path("M5 10a5 5 0 1 1 10 0a5 5 0 1110 0")).boundingBoxOfPath
        XCTAssertEqual(circle.minY, 5, accuracy: 0.01)
        XCTAssertEqual(circle.maxX, 25, accuracy: 0.01)
        XCTAssertEqual(circle.maxY, 10, accuracy: 0.01, "Both halves sweep over the top")
        // A smooth curve mirrors the control point before it.
        let smooth = try XCTUnwrap(SVGPathData.path("M0 0C0 4 4 4 4 0S8-4 8 0"))
        let mirrored = try XCTUnwrap(SVGPathData.path("M0 0C0 4 4 4 4 0C4-4 8-4 8 0"))
        XCTAssertEqual(smooth, mirrored)

        for broken in ["", "10 10", "M1", "M1 1L", "M0 0X3 3", "M0 0A1 1 0 2 0 3 3", "M0 0Z5 5"] {
            XCTAssertNil(SVGPathData.path(broken), broken)
        }
    }
}
