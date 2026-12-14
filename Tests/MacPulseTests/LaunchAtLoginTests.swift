import XCTest
@testable import MacPulseCore

private final class MockLaunchAtLoginService: LaunchAtLoginService, @unchecked Sendable {
    var status: LaunchAtLoginStatus
    var registerError: Error?
    var unregisterError: Error?

    init(status: LaunchAtLoginStatus = .notRegistered) {
        self.status = status
    }

    var currentStatus: LaunchAtLoginStatus { status }

    func register() throws {
        if let registerError {
            throw registerError
        }
        status = .enabled
    }

    func unregister() throws {
        if let unregisterError {
            throw unregisterError
        }
        status = .notRegistered
    }
}

final class LaunchAtLoginTests: XCTestCase {
    @MainActor
    func testEnableAndDisableFlow() {
        let mock = MockLaunchAtLoginService(status: .notRegistered)
        let controller = LaunchAtLoginController(service: mock)

        XCTAssertFalse(controller.isEnabled)
        XCTAssertTrue(controller.isAvailable)
        XCTAssertNil(controller.errorMessage)

        controller.setEnabled(true)
        XCTAssertEqual(controller.status, .enabled)
        XCTAssertTrue(controller.isEnabled)
        XCTAssertNil(controller.errorMessage)

        controller.setEnabled(false)
        XCTAssertEqual(controller.status, .notRegistered)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertNil(controller.errorMessage)
    }

    @MainActor
    func testErrorIsExposedWhenRegisterFails() {
        let mock = MockLaunchAtLoginService(status: .notRegistered)
        mock.registerError = NSError(domain: "test", code: 2, userInfo: [NSLocalizedDescriptionKey: "Error de prueba"])

        let controller = LaunchAtLoginController(service: mock)
        controller.setEnabled(true)

        XCTAssertEqual(controller.status, .notRegistered)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertEqual(controller.errorMessage, "Error de prueba")

        controller.refresh()
        XCTAssertNil(controller.errorMessage)
    }

    func testLaunchAgentServiceCreatesAndRemovesPlist() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-launchagent-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = LaunchAgentLoginService(
            bundleURL: URL(fileURLWithPath: "/Applications/MacPulse.app"),
            bundleIdentifier: "com.diegomadariaga.macpulse.test",
            launchAgentsDirectory: tempDir
        )

        XCTAssertEqual(service.currentStatus, .notRegistered)

        try service.register()
        XCTAssertEqual(service.currentStatus, .enabled)
        XCTAssertTrue(FileManager.default.fileExists(atPath: service.plistURL.path))

        let data = try Data(contentsOf: service.plistURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        )
        XCTAssertEqual(plist["Label"] as? String, "com.diegomadariaga.macpulse.test")
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plist["ProgramArguments"] as? [String], ["/usr/bin/open", "-a", "/Applications/MacPulse.app"])

        try service.unregister()
        XCTAssertEqual(service.currentStatus, .notRegistered)
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.plistURL.path))
    }

    func testNonAppBundleIsUnavailable() {
        let tempDir = FileManager.default.temporaryDirectory
        let service = LaunchAgentLoginService(
            bundleURL: URL(fileURLWithPath: "/tmp/MacPulse"),
            launchAgentsDirectory: tempDir
        )
        XCTAssertEqual(service.currentStatus, .unavailable)
        XCTAssertThrowsError(try service.register())
    }
}
