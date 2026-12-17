import Foundation
import XCTest

final class ReleaseScriptContractTests: RepositoryContractTestCase {
    func testTheBuildSignsWithTheIdentityItIsGiven() throws {
        let root = repositoryRoot
        let script = try String(contentsOf: root.appendingPathComponent("script/build_and_run.sh"), encoding: .utf8)

        XCTAssertTrue(script.contains("MONKNOT_SIGNING_MODE"))
        XCTAssertTrue(script.contains("MONKNOT_DEVELOPMENT_IDENTITY"))
        XCTAssertTrue(script.contains("MONKNOT_DEVELOPMENT_TEAM_ID"))
        XCTAssertTrue(script.contains("ZD35XP4V7D"))
        XCTAssertTrue(script.contains("security find-identity -v -p codesigning"))
        XCTAssertTrue(script.contains("codesign --force --sign \"$SIGN_IDENTITY\""))
        XCTAssertTrue(script.contains("rm -f \"$APP_CONTENTS/embedded.provisionprofile\""))
        XCTAssertTrue(script.contains("codesign --verify --deep --strict"))
    }

    func testThePreflightChecksSigningEntitlementsAndSecrets() throws {
        let root = repositoryRoot
        let scriptURL = root.appendingPathComponent("script/release_preflight.sh")
        let script = try String(contentsOf: scriptURL, encoding: .utf8)

        XCTAssertTrue(script.contains("Developer ID Application"))
        XCTAssertTrue(script.contains("--adhoc"))
        XCTAssertTrue(script.contains("--allow-missing-identity"))
        XCTAssertTrue(script.contains("Signature=adhoc"))
        XCTAssertTrue(script.contains("Developer ID Application: rojhat toptamus (ZD35XP4V7D)"))
        XCTAssertTrue(script.contains("SECRET_PATTERN"))
        XCTAssertTrue(script.contains("git ls-files --others --exclude-standard -z"))
        XCTAssertTrue(script.contains("git rev-list --all"))
        XCTAssertTrue(script.contains("reachable Git history"))
        XCTAssertTrue(script.contains("third-party resource hash"))
        XCTAssertTrue(script.contains("bundle contains no code-signing entitlements"))
        XCTAssertTrue(script.contains("bundle contains no provisioning profile"))
        XCTAssertTrue(script.contains("bundle signature has a secure timestamp"))
        XCTAssertTrue(script.contains("Mach-O signature has a secure timestamp"))
        XCTAssertTrue(script.contains("unused Sparkle XPC services are absent"))
        XCTAssertTrue(script.contains("SUVerifyUpdateBeforeExtraction"))
    }

    func testThePackageIsSignedInsideOutNotarizedAndStapled() throws {
        let root = repositoryRoot
        let scriptURL = root.appendingPathComponent("script/release_package.sh")
        let script = try String(contentsOf: scriptURL, encoding: .utf8)

        XCTAssertTrue(script.contains("MONKNOT_SIGNING_MODE=adhoc"))
        XCTAssertTrue(script.contains("Developer ID Application"))
        XCTAssertTrue(script.contains("codesign --force --options runtime --timestamp --sign"))
        XCTAssertTrue(script.contains("application signature is missing a secure timestamp"))
        XCTAssertTrue(script.contains("xcrun notarytool submit"))
        XCTAssertTrue(script.contains("xcrun stapler staple"))
        XCTAssertTrue(script.contains("spctl --assess"))
        XCTAssertTrue(script.contains("--adhoc"))
        XCTAssertTrue(script.contains("--skip-notarize"))
        XCTAssertTrue(script.contains("shasum -a 256"))
        XCTAssertTrue(script.contains("sign_code \"$SPARKLE_AUTOUPDATE\""))
        XCTAssertTrue(script.contains("sign_code \"$SPARKLE_UPDATER_APP\""))
        XCTAssertTrue(script.contains("sign_code \"$SPARKLE_FRAMEWORK\""))
        XCTAssertTrue(script.contains("sign_code \"$MONKNOT_CORE\""))
        XCTAssertTrue(script.contains("sign_code \"$APP_BUNDLE\""))
    }

    func testTheVerifierChecksTheSignaturesOfTheFinishedDiskImage() throws {
        let root = repositoryRoot
        let scriptURL = root.appendingPathComponent("script/verify_release_artifact.sh")
        let script = try String(contentsOf: scriptURL, encoding: .utf8)

        XCTAssertTrue(script.contains("hdiutil verify"))
        XCTAssertTrue(script.contains("shasum -a 256 -c"))
        XCTAssertTrue(script.contains("Developer ID Application: rojhat toptamus (ZD35XP4V7D)"))
        XCTAssertTrue(script.contains("spctl --assess --type execute -vv"))
        XCTAssertTrue(script.contains("unexpectedly contains code-signing entitlements"))
        XCTAssertTrue(script.contains("DMG signature is missing a secure timestamp"))
        XCTAssertTrue(script.contains("Mach-O file is missing a secure timestamp"))
        XCTAssertTrue(script.contains("codesign --verify --deep --strict"))
        XCTAssertTrue(script.contains("unused Sparkle XPC services"))
        XCTAssertTrue(script.contains("@rpath/Sparkle.framework/Versions/B/Sparkle"))
    }
}
