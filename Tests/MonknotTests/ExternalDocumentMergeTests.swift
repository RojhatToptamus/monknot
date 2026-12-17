import Foundation
import XCTest
@testable import MonknotCore

final class ExternalDocumentMergeTests: XCTestCase {
    func testEditsThatDoNotOverlapAreCombined() {
        for (name, baseline, local, disk, merged) in [
            ("only the file changed", "alpha\nbeta\n", "alpha\nbeta\n", "alpha\ndisk\n", "alpha\ndisk\n"),
            ("one edit each", "😀 alpha\nbeta\ngamma\n", "😀 local\nbeta\ngamma\n", "😀 alpha\nbeta\ndisk\n", "😀 local\nbeta\ndisk\n"),
            ("edits around the other's", "a\nb\nc\nd\ne\n", "A\nb\nc\nd\nE\n", "a\nb\nC\nd\ne\n", "A\nb\nC\nd\nE\n"),
            ("several each, in turn", "a\nb\nc\nd\ne\nf\ng\n", "A\nb\nc\nd\nE\nf\ng\n", "a\nb\nC\nd\ne\nf\nG\n", "A\nb\nC\nd\nE\nf\nG\n"),
            ("one edit made by both", "a\nb\nc\n", "A\nb\nC\n", "A\nB\nc\n", "A\nB\nC\n"),
            ("CRLF lines", "a\r\nb\r\nc\r\nd\r\ne\r\n", "A\r\nb\r\nc\r\nd\r\nE\r\n", "a\r\nb\r\nC\r\nd\r\ne\r\n", "A\r\nb\r\nC\r\nd\r\nE\r\n"),
            ("half of an emoji's code units in common", "😀a", "😁a", "😀b", "😁b"),
            ("an insertion beside a replacement", "abc", "aXbc", "aBc", "aXBc"),
        ] {
            XCTAssertEqual(ExternalDocumentReconciliationService.merge(baseline: baseline, local: local, disk: disk), merged, name)
        }
    }

    /// Nothing is guessed, and no conflict markers are written.
    func testEditsThatOverlapAreNotMerged() {
        for (name, baseline, local, disk) in [
            ("the same word", "one two three", "one LOCAL three", "one DISK three"),
            ("an insertion inside a deletion", "abcde", "abXcde", "ae"),
            ("two insertions at one place", "abc", "aXbc", "aYbc"),
            ("two deletions that meet", "abcdef", "abef", "abcf"),
        ] {
            XCTAssertNil(ExternalDocumentReconciliationService.merge(baseline: baseline, local: local, disk: disk), name)
        }
    }
}
