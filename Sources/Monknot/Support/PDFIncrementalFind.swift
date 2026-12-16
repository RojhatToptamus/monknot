import MonknotCore
import PDFKit

/// Finds text in a long PDF a few pages at a time on the main thread. The first search of a document
/// has PDFKit read the text of every page, which holds the window for seconds when it is done at once.
final class PDFIncrementalFind: NSObject, PDFDocumentDelegate {
    /// PDFKit reads the pages of a shorter document in a few frames.
    static let minimumPageCount = 24
    private static let reportInterval: TimeInterval = 0.15

    private weak var document: PDFDocument?
    private let report: (_ found: [PDFSelection], _ isFinished: Bool) -> Void
    private var found: [PDFSelection] = []
    private var lastReportTime = -TimeInterval.infinity

    /// `report` gets the first match as it is found, then the ones since the last report.
    init(
        _ query: String,
        options: MonknotSearchOptions,
        in document: PDFDocument,
        report: @escaping (_ found: [PDFSelection], _ isFinished: Bool) -> Void
    ) {
        self.document = document
        self.report = report
        super.init()
        document.cancelFindString()
        document.delegate = self
        document.beginFindString(query, withOptions: options.comparisonOptions)
    }

    func cancel() {
        guard let document, document.delegate === self else { return }
        document.delegate = nil
        document.cancelFindString()
    }

    func didMatchString(_ match: PDFSelection) {
        found.append(match)
        guard ProcessInfo.processInfo.systemUptime - lastReportTime >= Self.reportInterval else { return }
        sendReport(isFinished: false)
    }

    func documentDidEndDocumentFind(_ notification: Notification) {
        document?.delegate = nil
        sendReport(isFinished: true)
    }

    private func sendReport(isFinished: Bool) {
        let matches = found
        found = []
        report(matches, isFinished)
        lastReportTime = ProcessInfo.processInfo.systemUptime
    }
}
