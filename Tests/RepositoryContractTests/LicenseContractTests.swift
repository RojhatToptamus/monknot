import Foundation
import XCTest

final class LicenseContractTests: RepositoryContractTestCase {
    func testTheProjectIsMITAndNamesWhatOthersWrote() throws {
        func text(_ path: String) throws -> String {
            try String(contentsOf: repositoryRoot.appendingPathComponent(path), encoding: .utf8)
        }
        let license = try text("LICENSE")
        XCTAssertTrue(license.hasPrefix("MIT License\n\nCopyright (c) 2026 "))
        XCTAssertTrue(license.contains("Permission is hereby granted, free of charge"))
        let readme = try text("README.md")
        XCTAssertTrue(readme.contains("[MIT License](LICENSE)"))
        XCTAssertTrue(readme.contains("[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)"))

        for file in try FileManager.default.contentsOfDirectory(atPath: repositoryRoot.appendingPathComponent("ThirdPartyLicenses").path) {
            XCTAssertTrue(
                try text("ThirdPartyLicenses/\(file)").contains("Permission is hereby granted, free of charge"),
                "\(file) holds no licence text"
            )
        }
        let notices = try text("THIRD_PARTY_NOTICES.md")
        for component in ["@xterm/xterm", "@xterm/addon-fit", "@xterm/addon-search", "Sparkle"] {
            XCTAssertTrue(notices.contains(component), "The notices do not name \(component)")
        }

        // Every theme's palette has a source the audit accounts for.
        let catalog = try text("Sources/MonknotCore/Models/MonknotThemeCatalog.swift")
        let audit = try text("LICENSE_AUDIT.md")
        let names = catalog.components(separatedBy: "name: \"").dropFirst().compactMap { $0.split(separator: "\"").first.map(String.init) }
        XCTAssertFalse(names.isEmpty)
        for name in Set(names) {
            XCTAssertTrue(audit.contains(name), "LICENSE_AUDIT.md does not classify the \(name) theme")
        }
    }
}
