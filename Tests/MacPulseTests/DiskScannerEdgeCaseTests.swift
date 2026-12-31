import Darwin
import Foundation
import XCTest
@testable import MacPulseCore

final class DiskScannerEdgeCaseTests: XCTestCase {
    func testScanHandlesMissingRootGracefully() async throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-does-not-exist-\(UUID().uuidString)", isDirectory: true)
        let scanner = DiskScanner()
        let result = try await scanner.scan(rootURL: missing) { _ in }
        XCTAssertEqual(result.root.sizeBytes, 0)
        XCTAssertEqual(result.scannedItems, 0)
        XCTAssertEqual(result.skippedProtectedCount, 1)
    }

    func testScanIgnoresSymlinksToExternalDirectoriesAndFiles() async throws {
        let fm = FileManager.default
        let baseDir = fm.temporaryDirectory
            .appendingPathComponent("macpulse-symlink-edge-\(UUID().uuidString)", isDirectory: true)
        let externalDir = fm.temporaryDirectory
            .appendingPathComponent("macpulse-symlink-ext-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: baseDir)
            try? fm.removeItem(at: externalDir)
        }

        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: externalDir, withIntermediateDirectories: true)

        let extFile = externalDir.appendingPathComponent("external.bin")
        try Data(repeating: 0xAA, count: 128 * 1024).write(to: extFile)
        try Data(repeating: 0xBB, count: 4 * 1024).write(to: baseDir.appendingPathComponent("local.bin"))
        try fm.createSymbolicLink(at: baseDir.appendingPathComponent("dir-link"), withDestinationURL: externalDir)
        try fm.createSymbolicLink(at: baseDir.appendingPathComponent("file-link"), withDestinationURL: extFile)

        let scanner = DiskScanner()
        let result = try await scanner.scan(rootURL: baseDir) { _ in }
        XCTAssertEqual(result.scannedItems, 1)
        XCTAssertLessThan(result.root.sizeBytes, 64 * 1024)
    }

    func testScanSkipsUnreadableDirectoryAndContinues() async throws {
        if geteuid() == 0 {
            throw XCTSkip("El proceso corre como root y no aplica restricción chmod 000")
        }

        let fm = FileManager.default
        let baseDir = fm.temporaryDirectory
            .appendingPathComponent("macpulse-perms-edge-\(UUID().uuidString)", isDirectory: true)
        let blockedDir = baseDir.appendingPathComponent("blocked", isDirectory: true)
        let readableDir = baseDir.appendingPathComponent("readable", isDirectory: true)
        defer {
            _ = chmod(blockedDir.path, 0o755)
            try? fm.removeItem(at: baseDir)
        }

        try fm.createDirectory(at: blockedDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: readableDir, withIntermediateDirectories: true)
        try Data(repeating: 0x11, count: 8 * 1024).write(to: readableDir.appendingPathComponent("ok.bin"))
        try Data(repeating: 0x22, count: 8 * 1024).write(to: blockedDir.appendingPathComponent("secret.bin"))

        guard chmod(blockedDir.path, 0o000) == 0 else {
            throw XCTSkip("No se pudo aplicar chmod 000 en este volumen")
        }

        let scanner = DiskScanner()
        let result = try await scanner.scan(rootURL: baseDir) { _ in }
        XCTAssertGreaterThanOrEqual(result.skippedProtectedCount, 1)
        XCTAssertTrue(result.root.children.contains(where: { $0.name == "readable" }))
        XCTAssertGreaterThanOrEqual(result.root.sizeBytes, 8 * 1024)
    }

    func testScanCancellationPropagatesCancellationError() async throws {
        let fm = FileManager.default
        let baseDir = fm.temporaryDirectory
            .appendingPathComponent("macpulse-cancel-edge-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: baseDir) }

        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        for i in 0..<25 {
            let sub = baseDir.appendingPathComponent("dir-\(i)", isDirectory: true)
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            try Data(repeating: UInt8(i), count: 1024).write(to: sub.appendingPathComponent("file.bin"))
        }

        let scanner = DiskScanner()
        let task = Task {
            try await scanner.scan(rootURL: baseDir) { _ in }
        }
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Se esperaba CancellationError al cancelar durante el escaneo")
        } catch is CancellationError {
            // Comportamiento esperado
        }
    }
}
