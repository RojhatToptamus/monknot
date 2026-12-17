import Foundation
import XCTest

final class WorkflowPolicyTests: RepositoryContractTestCase {
    func testReleaseWorkflowPublishesAtomicSparkleUpdates() throws {
        let root = repositoryRoot
        let workflowURL = root.appendingPathComponent(".github/workflows/release.yml")
        let workflow = try String(contentsOf: workflowURL, encoding: .utf8)

        XCTAssertTrue(workflow.contains("release tag must point to a commit reachable from origin/main"))
        XCTAssertTrue(workflow.contains("manual release dry-runs must use the main branch"))
        XCTAssertTrue(workflow.contains("manual release dry-run commit must equal the current origin/main tip"))
        XCTAssertTrue(workflow.contains("script/test_suite.sh"), "Nothing is released untested")
        XCTAssertTrue(workflow.contains("environment: release"))
        XCTAssertTrue(workflow.contains("script/verify_release_artifact.sh"))
        XCTAssertTrue(workflow.contains("script/release_preflight.sh --allow-missing-identity"))
        XCTAssertTrue(workflow.contains("MACOS_CERTIFICATE_P12"))
        XCTAssertTrue(workflow.contains("MACOS_CERTIFICATE_PASSWORD"))
        XCTAssertTrue(workflow.contains("APPLE_API_KEY_P8"))
        XCTAssertTrue(workflow.contains("APPLE_API_KEY_ID"))
        XCTAssertTrue(workflow.contains("APPLE_API_ISSUER_ID"))
        XCTAssertTrue(workflow.contains("security create-keychain"))
        XCTAssertTrue(workflow.contains("security delete-keychain"))
        XCTAssertTrue(workflow.contains("security set-key-partition-list"))
        XCTAssertTrue(workflow.contains("xcrun notarytool submit"))
        XCTAssertTrue(workflow.contains("--no-wait"))
        XCTAssertTrue(workflow.contains("xcrun notarytool wait"))
        XCTAssertTrue(workflow.contains("notary_status\" != \"Accepted"))
        XCTAssertTrue(workflow.contains("xcrun stapler staple"))
        XCTAssertTrue(workflow.contains("xcrun stapler validate"))
        XCTAssertTrue(workflow.contains("spctl --assess"))
        XCTAssertTrue(workflow.contains("gh release create"))
        XCTAssertTrue(workflow.contains("inputs.publish_prerelease"))
        XCTAssertTrue(workflow.contains("BUILD_NUMBER must increase exactly once"))
        XCTAssertTrue(workflow.contains("No tag or GitHub Release was created."))
        XCTAssertTrue(workflow.contains("SPARKLE_ED25519_PRIVATE_KEY: ${{ secrets.SPARKLE_ED25519_PRIVATE_KEY }}"))
        XCTAssertTrue(workflow.contains("script/generate_appcast.sh"))
        XCTAssertTrue(workflow.contains("script/verify_appcast.sh"))
        XCTAssertTrue(workflow.contains("--notes-file"))
        XCTAssertFalse(workflow.contains("--generate-notes"))
        XCTAssertTrue(workflow.contains("--draft"))
        XCTAssertFalse(workflow.contains("--adhoc"))
        XCTAssertTrue(workflow.contains("gh release download"))
        XCTAssertTrue(workflow.contains("cmp \"$RELEASE_APPCAST\""))
        XCTAssertTrue(workflow.contains("gh release edit \"$tag\" --draft=false --latest"))
        XCTAssertTrue(workflow.contains("persist-credentials: false"))

        let publishMarker = "\n  publish:\n"
        let publishRange = try XCTUnwrap(workflow.range(of: publishMarker))
        let signingWorkflow = String(workflow[..<publishRange.lowerBound])
        let publishWorkflow = String(workflow[publishRange.lowerBound...])
        let certificateImport = try XCTUnwrap(signingWorkflow.range(of: "security import \"$certificate_path\""))
        let certificateCleanup = try XCTUnwrap(
            signingWorkflow.range(of: "rm -f \"$certificate_path\"\n          unset MACOS_CERTIFICATE_P12 MACOS_CERTIFICATE_PASSWORD")
        )
        let releasePackaging = try XCTUnwrap(signingWorkflow.range(of: "script/release_package.sh"))
        XCTAssertLessThan(certificateImport.lowerBound, certificateCleanup.lowerBound)
        XCTAssertLessThan(certificateCleanup.lowerBound, releasePackaging.lowerBound)
        XCTAssertTrue(signingWorkflow.contains("contents: read"))
        XCTAssertFalse(signingWorkflow.contains("contents: write"))
        XCTAssertTrue(signingWorkflow.contains("SPARKLE_ED25519_PRIVATE_KEY"))
        XCTAssertTrue(publishWorkflow.contains("contents: write"))
        XCTAssertTrue(publishWorkflow.contains("sha256sum --check"))
        XCTAssertFalse(publishWorkflow.contains("environment: release"))
        XCTAssertFalse(publishWorkflow.contains("MACOS_CERTIFICATE_P12"))
        XCTAssertFalse(publishWorkflow.contains("MACOS_CERTIFICATE_PASSWORD"))
        XCTAssertFalse(publishWorkflow.contains("APPLE_API_KEY_P8"))
        XCTAssertFalse(publishWorkflow.contains("APPLE_API_KEY_ID"))
        XCTAssertFalse(publishWorkflow.contains("APPLE_API_ISSUER_ID"))
        XCTAssertFalse(publishWorkflow.contains("SPARKLE_ED25519_PRIVATE_KEY"))
    }

    /// Every shard the runner defines runs in CI, and the check `main` requires passes only when all of
    /// them do. The runner sends a class to a shard by the start of its name, so a prefix that no class
    /// has any more tests nothing.
    func testEveryTestRunsInAShardThatTheRequiredCheckNeeds() throws {
        let workflow = try String(contentsOf: repositoryRoot.appendingPathComponent(".github/workflows/ci.yml"), encoding: .utf8)
        let runner = try String(contentsOf: repositoryRoot.appendingPathComponent("script/test_suite.sh"), encoding: .utf8)
        let shards = runner.components(separatedBy: "\n")
            .compactMap { $0.hasPrefix("    ") && $0.hasSuffix(")") ? $0.dropFirst(4).dropLast() : nil }
            .filter { $0.allSatisfy(\.isLetter) && $0 != "all" }
        XCTAssertEqual(shards, ["editor", "workspace", "app"])
        XCTAssertTrue(workflow.contains("shard: [\(shards.joined(separator: ", "))]"))
        XCTAssertTrue(workflow.contains("script/test_suite.sh \"${{ matrix.shard }}\""))
        XCTAssertTrue(workflow.contains("needs: test\n    if: always()"))
        XCTAssertTrue(workflow.contains("test \"$SHARDS\" = \"success\""))

        let tests = repositoryRoot.appendingPathComponent("Tests/MonknotAppTests")
        let classes = try FileManager.default.contentsOfDirectory(atPath: tests.path).filter { $0.hasSuffix(".swift") }.flatMap { file in
            try String(contentsOf: tests.appendingPathComponent(file), encoding: .utf8).components(separatedBy: "final class ").dropFirst()
                .compactMap { $0.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first.map(String.init) }
        }
        let filters = runner.components(separatedBy: "MonknotAppTests\\.(").dropFirst().compactMap { $0.split(separator: ")").first }
        XCTAssertGreaterThanOrEqual(filters.count, 2)
        for prefix in filters.flatMap({ $0.split(separator: "|") }) {
            XCTAssertTrue(classes.contains { $0.hasPrefix(prefix) && $0.hasSuffix("Tests") }, "script/test_suite.sh names \(prefix), which no test class starts with")
        }
    }

    func testGitHubActionsUseImmutableCommitPins() throws {
        let root = repositoryRoot
        let workflowDirectory = root.appendingPathComponent(".github/workflows", isDirectory: true)
        let workflows = try FileManager.default.contentsOfDirectory(
            at: workflowDirectory,
            includingPropertiesForKeys: nil
        ).filter { ["yml", "yaml"].contains($0.pathExtension) }

        XCTAssertFalse(workflows.isEmpty)
        let dependabot = try String(contentsOf: root.appendingPathComponent(".github/dependabot.yml"), encoding: .utf8)
        XCTAssertTrue(dependabot.contains("package-ecosystem: github-actions"), "A pinned action gets its updates from Dependabot")
        for workflowURL in workflows {
            let workflow = try String(contentsOf: workflowURL, encoding: .utf8)
            for line in workflow.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("uses:") else { continue }
                XCTAssertNotNil(
                    trimmed.range(
                        of: #"^uses:\s+[^@\s]+@[0-9a-f]{40}(?:\s+#.*)?$"#,
                        options: .regularExpression
                    ),
                    "\(workflowURL.lastPathComponent) contains a mutable or malformed action reference: \(trimmed)"
                )
            }
        }
    }
}
