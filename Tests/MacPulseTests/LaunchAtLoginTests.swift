import XCTest
@testable import MacPulseCore

private final class MockLaunchAtLoginService: LaunchAtLoginService, @unchecked Sendable {
    var status: LaunchAtLoginStatus
    var registerError: Error?
    var unregisterError: Error?
    var statusAfterRegister: LaunchAtLoginStatus?
    var statusAfterUnregister: LaunchAtLoginStatus?
    var openedSettingsCount = 0

    init(status: LaunchAtLoginStatus = .notRegistered) {
        self.status = status
    }

    var currentStatus: LaunchAtLoginStatus { status }

    func register() throws {
        if let next = statusAfterRegister {
            status = next
        }
        if let registerError {
            throw registerError
        }
        if statusAfterRegister == nil {
            status = .enabled
        }
    }

    func unregister() throws {
        if let next = statusAfterUnregister {
            status = next
        }
        if let unregisterError {
            throw unregisterError
        }
        if statusAfterUnregister == nil {
            status = .notRegistered
        }
    }

    func openSystemSettings() {
        openedSettingsCount += 1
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
    func testRequiresApprovalSuppressesErrorOnEnable() {
        let mock = MockLaunchAtLoginService(status: .notRegistered)
        mock.statusAfterRegister = .requiresApproval
        mock.registerError = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Operation not permitted"])

        let controller = LaunchAtLoginController(service: mock)
        controller.setEnabled(true)

        XCTAssertEqual(controller.status, .requiresApproval)
        XCTAssertTrue(controller.isEnabled)
        XCTAssertTrue(controller.requiresApproval)
        XCTAssertNil(controller.errorMessage)

        controller.openSystemSettings()
        XCTAssertEqual(mock.openedSettingsCount, 1)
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

    func testNonAppBundleIsUnavailable() {
        let service = SystemLaunchAtLoginService(bundleURL: URL(fileURLWithPath: "/tmp/MacPulse"))
        XCTAssertEqual(service.currentStatus, .unavailable)
        XCTAssertThrowsError(try service.register())
        XCTAssertThrowsError(try service.unregister())
    }
}
