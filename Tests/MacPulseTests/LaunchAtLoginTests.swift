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
        XCTAssertEqual(plist["AssociatedBundleIdentifiers"] as? [String], ["com.diegomadariaga.macpulse.test"])
        XCTAssertEqual(service.registeredBundlePath, "/Applications/MacPulse.app")

        try service.unregister()
        XCTAssertEqual(service.currentStatus, .notRegistered)
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.plistURL.path))
    }

    @MainActor
    func testSyncRegistrationUpdatesMovedAppPathAndSkipsTranslocationOrTrash() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-launchagent-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bundleID = "com.diegomadariaga.macpulse.sync"
        let oldService = LaunchAgentLoginService(
            bundleURL: URL(fileURLWithPath: "/Users/test/Downloads/MacPulse.app"),
            bundleIdentifier: bundleID,
            launchAgentsDirectory: tempDir
        )
        try oldService.register()
        XCTAssertEqual(oldService.registeredBundlePath, "/Users/test/Downloads/MacPulse.app")

        // App movida a /Applications -> refresh() debe sincronizar el plist automáticamente
        let movedService = LaunchAgentLoginService(
            bundleURL: URL(fileURLWithPath: "/Applications/MacPulse.app"),
            bundleIdentifier: bundleID,
            launchAgentsDirectory: tempDir
        )
        let controller = LaunchAtLoginController(service: movedService)
        XCTAssertEqual(controller.status, .enabled)
        XCTAssertEqual(movedService.registeredBundlePath, "/Applications/MacPulse.app")

        // App ejecutándose desde AppTranslocation o Papelera -> no debe sobreescribir el plist
        let translocated = LaunchAgentLoginService(
            bundleURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/123/d/MacPulse.app"),
            bundleIdentifier: bundleID,
            launchAgentsDirectory: tempDir
        )
        translocated.syncRegistrationIfNeeded()
        XCTAssertEqual(movedService.registeredBundlePath, "/Applications/MacPulse.app")

        let trashed = LaunchAgentLoginService(
            bundleURL: URL(fileURLWithPath: "/Users/test/.Trash/MacPulse.app"),
            bundleIdentifier: bundleID,
            launchAgentsDirectory: tempDir
        )
        trashed.syncRegistrationIfNeeded()
        XCTAssertEqual(movedService.registeredBundlePath, "/Applications/MacPulse.app")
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
