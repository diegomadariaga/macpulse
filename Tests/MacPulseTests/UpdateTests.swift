import XCTest
@testable import MacPulseCore

final class UpdateTests: XCTestCase {
    func testSemVerParsingAndComparison() {
        XCTAssertEqual(SemVer("v1.2.3"), SemVer(major: 1, minor: 2, patch: 3))
        XCTAssertEqual(SemVer("1.2.3+build.9"), SemVer(major: 1, minor: 2, patch: 3))
        XCTAssertNil(SemVer("invalid"))
        XCTAssertNil(SemVer("1.2"))

        XCTAssertLessThan(SemVer("1.0.0")!, SemVer("1.0.1")!)
        XCTAssertLessThan(SemVer("1.0.9")!, SemVer("1.1.0")!)
        XCTAssertLessThan(SemVer("1.9.9")!, SemVer("2.0.0")!)
        XCTAssertLessThan(SemVer("1.2.0-beta.1")!, SemVer("1.2.0")!)
        XCTAssertLessThan(SemVer("1.2.0-beta.1")!, SemVer("1.2.0-beta.2")!)
        XCTAssertLessThan(SemVer("1.2.0-alpha.9")!, SemVer("1.2.0-beta.1")!)
    }

    func testParseGitHubReleasePrefersZipAndMatchesSha() throws {
        let json = """
        {
          "tag_name": "v1.3.0",
          "name": "MacPulse v1.3.0",
          "body": "Mejoras de rendimiento",
          "html_url": "https://github.com/diegomadariaga/macpulse/releases/tag/v1.3.0",
          "draft": false,
          "published_at": "2026-12-09T14:00:00Z",
          "assets": [
            {
              "name": "MacPulse.dmg",
              "browser_download_url": "https://example.com/MacPulse.dmg"
            },
            {
              "name": "MacPulse.dmg.sha256",
              "browser_download_url": "https://example.com/MacPulse.dmg.sha256"
            },
            {
              "name": "MacPulse.zip",
              "browser_download_url": "https://example.com/MacPulse.zip"
            },
            {
              "name": "MacPulse.zip.sha256",
              "browser_download_url": "https://example.com/MacPulse.zip.sha256"
            }
          ]
        }
        """

        let release = try UpdateService.parseGitHubReleaseJSON(Data(json.utf8))
        XCTAssertEqual(release.version, SemVer("1.3.0"))
        XCTAssertEqual(release.assetKind, .zip)
        XCTAssertEqual(release.assetName, "MacPulse.zip")
        XCTAssertEqual(release.sha256URL?.absoluteString, "https://example.com/MacPulse.zip.sha256")
    }

    func testParseGitHubReleaseFallsBackToDmg() throws {
        let json = """
        {
          "tag_name": "v1.1.0",
          "name": "MacPulse v1.1.0",
          "body": "",
          "html_url": "https://github.com/diegomadariaga/macpulse/releases/tag/v1.1.0",
          "draft": false,
          "assets": [
            {
              "name": "MacPulse.dmg",
              "browser_download_url": "https://example.com/MacPulse.dmg"
            },
            {
              "name": "MacPulse.dmg.sha256",
              "browser_download_url": "https://example.com/MacPulse.dmg.sha256"
            }
          ]
        }
        """

        let release = try UpdateService.parseGitHubReleaseJSON(Data(json.utf8))
        XCTAssertEqual(release.assetKind, .dmg)
        XCTAssertEqual(release.assetName, "MacPulse.dmg")
        XCTAssertEqual(release.sha256URL?.absoluteString, "https://example.com/MacPulse.dmg.sha256")
    }

    func testSHA256TextParsing() {
        let validHash = String(repeating: "a", count: 64)
        XCTAssertEqual(UpdateService.parseSHA256Text("\(validHash)  MacPulse.zip\n"), validHash)
        XCTAssertEqual(UpdateService.parseSHA256Text(validHash.uppercased()), validHash)
        XCTAssertNil(UpdateService.parseSHA256Text("not-a-hash"))
    }

    func testInstallTargetValidationRejectsNonAppAndTranslocation() {
        let cliBinary = URL(fileURLWithPath: "/Users/test/.build/debug/MacPulse")
        if case .success = UpdateService.validateInstallTarget(bundleURL: cliBinary) {
            XCTFail("Expected non-.app path to be rejected")
        }

        let translocated = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/1234/d/MacPulse.app")
        if case .success = UpdateService.validateInstallTarget(bundleURL: translocated) {
            XCTFail("Expected translocated path to be rejected")
        }
    }
}
