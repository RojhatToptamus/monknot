import AppKit
import PDFKit
import XCTest
@testable import MonknotApp

@MainActor
class WorkspaceStorePDFTestCase: WorkspaceStoreTestCase {

    func makePDFData(annotationText: String) throws -> Data {
        let image = NSImage(size: NSSize(width: 240, height: 240))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 240, height: 240).fill()
        image.unlockFocus()

        guard let page = PDFPage(image: image) else {
            throw NSError(domain: "WorkspaceStorePDFAnnotationExportTests", code: 1)
        }

        let annotation = PDFAnnotation(bounds: CGRect(x: 20, y: 120, width: 120, height: 18), forType: .highlight, withProperties: nil)
        annotation.contents = annotationText
        annotation.color = .yellow
        page.addAnnotation(annotation)

        let document = PDFDocument()
        document.insert(page, at: 0)

        guard let data = document.dataRepresentation() else {
            throw NSError(domain: "WorkspaceStorePDFAnnotationExportTests", code: 2)
        }
        return data
    }
}
