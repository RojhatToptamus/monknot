import Foundation
import XCTest
@testable import MonknotCore

class MarkdownWorkspaceLinkTestCase: XCTestCase {

    let parser = MarkdownWorkspaceLinkParser()
    let resolver = MarkdownWorkspaceLinkResolver()

    func creationURL(
        _ markdown: String,
        source: WorkspaceDocument,
        root: URL,
        documents: [WorkspaceDocument]
    ) throws -> URL? {
        let link = try XCTUnwrap(parser.links(in: markdown).first, "No link in \(markdown)")
        return resolver.missingWikilinkCreationURL(
            link,
            sourceDocument: source,
            workspaceRootURL: root,
            documents: documents
        )
    }

    func resolve(
        _ markdown: String,
        source: WorkspaceDocument,
        root: URL,
        documents: [WorkspaceDocument]
    ) throws -> MarkdownWorkspaceLinkResolution {
        let link = try XCTUnwrap(parser.links(in: markdown).first, "No link in \(markdown)")
        return resolver.resolve(
            link,
            sourceDocument: source,
            workspaceRootURL: root,
            documents: documents
        )
    }
}
