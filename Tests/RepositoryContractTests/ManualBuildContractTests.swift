import Foundation
import XCTest

final class ManualBuildContractTests: RepositoryContractTestCase {
    func testManualBuildScriptListsAllSwiftSources() throws {
        let root = repositoryRoot
        let script = try String(contentsOf: root.appendingPathComponent("script/build_and_run.sh"), encoding: .utf8)

        let coreSources = try sourceEntries(named: "CORE_SOURCES", in: script)
        let appSources = try sourceEntries(named: "APP_SOURCES", in: script)

        XCTAssertEqual(
            coreSources,
            try swiftSources(under: root.appendingPathComponent("Sources/MonknotCore")),
            "script/build_and_run.sh CORE_SOURCES must stay in sync with Sources/MonknotCore"
        )
        XCTAssertEqual(
            appSources,
            try swiftSources(under: root.appendingPathComponent("Sources/Monknot")),
            "script/build_and_run.sh APP_SOURCES must stay in sync with Sources/Monknot"
        )
    }

    /// The app is built from a list of files, so a resource or licence nobody added to it is missing
    /// only in the app people download.
    func testManualBuildScriptCopiesEveryResourceAndLicense() throws {
        let root = repositoryRoot
        let script = try String(contentsOf: root.appendingPathComponent("script/build_and_run.sh"), encoding: .utf8)
        func files(in folder: String) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)
                .filter { !$0.hasPrefix(".") }
                .map { "\(folder)/\($0)" }
        }
        let resources = try files(in: "Sources/MonknotCore/Resources") + files(in: "Sources/Monknot/Resources") + ["LICENSE", "THIRD_PARTY_NOTICES.md"]
        for resource in resources {
            XCTAssertTrue(script.contains(resource), "script/build_and_run.sh does not copy \(resource)")
        }
        for license in try files(in: "ThirdPartyLicenses") {
            XCTAssertTrue(script.contains((license as NSString).lastPathComponent), "script/build_and_run.sh does not copy \(license)")
        }
    }

    func testManualBundleDeclaresOpenableFilesAndFolders() throws {
        let root = repositoryRoot
        let script = try String(contentsOf: root.appendingPathComponent("script/build_and_run.sh"), encoding: .utf8)

        XCTAssertTrue(script.contains("<key>CFBundleURLTypes</key>"))
        XCTAssertTrue(script.contains("<string>monknot</string>"))
        XCTAssertTrue(script.contains("<key>CFBundleDocumentTypes</key>"))
        XCTAssertTrue(script.contains("<string>public.folder</string>"))
        XCTAssertTrue(script.contains("<string>net.daringfireball.markdown</string>"))
        // A public.data claim makes LaunchServices treat the app as a wildcard handler, which keeps it
        // out of Finder's Open With menu for every specific file type.
        XCTAssertFalse(script.contains("<string>public.data</string>"))
        XCTAssertTrue(script.contains("<string>openInMonknot</string>"))
        XCTAssertTrue(script.contains("<key>LSSupportsOpeningDocumentsInPlace</key>"))

        // Video and audio open in the player, from Open With and from the Services menu alike. The
        // claims name the formats AVFoundation plays rather than public.movie or public.audio.
        XCTAssertTrue(script.contains("<string>Video or Audio</string>"))
        XCTAssertFalse(script.contains("<string>public.movie</string>"))
        XCTAssertFalse(script.contains("<string>public.audio</string>"))
        for mediaType in [
            "com.apple.quicktime-movie", "public.mpeg-4", "com.apple.m4v-video", "public.mpeg",
            "public.mp3", "com.apple.m4a-audio", "public.aac-audio", "com.microsoft.waveform-audio",
            "public.aiff-audio", "com.apple.coreaudio-format", "org.xiph.flac",
        ] {
            XCTAssertEqual(
                script.components(separatedBy: "<string>\(mediaType)</string>").count - 1,
                2,
                "\(mediaType) must be both an openable document type and a Services file type"
            )
        }
    }
}
