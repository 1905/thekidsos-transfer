import AppKit
import SwiftUI
import XCTest
@testable import TheKidsTransfer

/// Opt-in hardware verification suite against a physically connected USB tablet.
/// Skipped during standard `xcodebuild test` unless `THEKIDS_LIVE_HARDWARE_TEST=1`.
final class LiveHardwareTests: XCTestCase {

    private func requireHardwareTest() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["THEKIDS_LIVE_HARDWARE_TEST"] == "1",
            "Set THEKIDS_LIVE_HARDWARE_TEST=1 to run live USB hardware tests."
        )
    }

    func testLiveMTPRoundTripAndOverwriteAndRecursiveDelete() throws {
        try requireHardwareTest()

        let outcome = MTPBackend.openFirstAvailable()
        guard case .connected(let mtp) = outcome else {
            XCTFail("Expected live MTP tablet connection, got: \(outcome)")
            return
        }
        defer { mtp.close() }

        print("MTP connected: \(mtp.deviceName)")
        let volume = try mtp.storageVolume()
        XCTAssertNotNil(volume)
        XCTAssertGreaterThan(volume?.capacityBytes ?? 0, 0)

        // 1. Safe root listing hides Android/MIUI/dotfiles and shows Books.
        let rootItems = try mtp.listDirectory(path: "/")
        let rootNames = Set(rootItems.map(\.name))
        XCTAssertTrue(rootNames.contains("Books"), "Expected /Books in safe root listing, got: \(rootNames)")
        XCTAssertFalse(rootNames.contains("Android"))
        XCTAssertFalse(rootNames.contains("MIUI"))
        XCTAssertFalse(rootNames.contains { $0.hasPrefix(".") })

        // 2. Upload -> list -> overwrite -> download -> verify bytes -> delete round-trip.
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("tkos-live-mtp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let testName = "TheKidsTransferLiveTest.pdf"
        let localV1 = scratch.appendingPathComponent(testName)
        let payloadV1 = Data(("%PDF-1.4\n% TheKids Transfer v1 " + String(repeating: "A", count: 4096) + "\n%%EOF\n").utf8)
        try payloadV1.write(to: localV1)

        mtp.beginBatchTransfer()
        try mtp.uploadFile(localURL: localV1, toDirectoryPath: "/Books") { _, _ in true }

        // Overwrite with v2 payload using safe temp+rename replacement.
        let payloadV2 = Data(("%PDF-1.4\n% TheKids Transfer v2 " + String(repeating: "B", count: 6144) + "\n%%EOF\n").utf8)
        try payloadV2.write(to: localV1)
        try mtp.uploadFile(localURL: localV1, toDirectoryPath: "/Books") { _, _ in true }
        mtp.endBatchTransfer()

        let booksItems = try mtp.listDirectory(path: "/Books")
        guard let remoteItem = booksItems.first(where: { $0.name == testName }) else {
            XCTFail("Uploaded file \(testName) not found in /Books")
            return
        }
        XCTAssertEqual(remoteItem.size, UInt64(payloadV2.count))

        // Download to Mac and verify bytes + 0644 permissions.
        let dlDir = scratch.appendingPathComponent("download")
        try mtp.downloadItem(remoteItem, toLocalDirectory: dlDir) { _, _ in true }
        let downloaded = dlDir.appendingPathComponent(testName)
        XCTAssertEqual(try Data(contentsOf: downloaded), payloadV2)
        let attrs = try FileManager.default.attributesOfItem(atPath: downloaded.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o644)

        // Verify directory collision on download does NOT delete existing folder.
        let collideDir = scratch.appendingPathComponent("collide")
        let collidingFolder = collideDir.appendingPathComponent(testName)
        try FileManager.default.createDirectory(at: collidingFolder, withIntermediateDirectories: true)
        let sentinel = collidingFolder.appendingPathComponent("keep.txt")
        try Data("safe".utf8).write(to: sentinel)
        XCTAssertThrowsError(try mtp.downloadItem(remoteItem, toLocalDirectory: collideDir) { _, _ in true })
        XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "safe")

        // Delete test PDF and verify it is gone.
        try mtp.deleteItem(remoteItem)
        let booksAfter = try mtp.listDirectory(path: "/Books")
        XCTAssertFalse(booksAfter.contains(where: { $0.name == testName }))

        // 3. Nested folder create + upload + recursive bottom-up delete.
        let nestedDir = "/Books/TKOS_LiveTestFolder"
        try mtp.ensureFolder(path: "\(nestedDir)/Sub")
        try mtp.uploadFile(localURL: localV1, toDirectoryPath: "\(nestedDir)/Sub") { _, _ in true }
        let booksWithFolder = try mtp.listDirectory(path: "/Books")
        guard let folderItem = booksWithFolder.first(where: { $0.name == "TKOS_LiveTestFolder" && $0.isFolder }) else {
            XCTFail("Created folder not found in /Books")
            return
        }
        try mtp.deleteItem(folderItem)
        let booksFinal = try mtp.listDirectory(path: "/Books")
        XCTAssertFalse(booksFinal.contains(where: { $0.name == "TKOS_LiveTestFolder" }))
    }

    func testLiveADBFallbackRoundTrip() throws {
        try requireHardwareTest()
        guard let adb = ADBBackend.openFirstAvailable() else {
            throw XCTSkip("No USB ADB device available for fallback test.")
        }
        defer { adb.close() }

        XCTAssertTrue(adb.isAlive())
        let vol = try adb.storageVolume()
        XCTAssertGreaterThan(vol?.capacityBytes ?? 0, 0)

        // Missing folder must raise TransportError.notFound (verifies remote exit 44 parsing!).
        XCTAssertThrowsError(try adb.listDirectory(path: "/__DefinitelyDoesNotExist_TKOS__")) { err in
            XCTAssertEqual(err as? TransportError, .notFound("/__DefinitelyDoesNotExist_TKOS__"))
        }

        let root = try adb.listDirectory(path: "/")
        XCTAssertTrue(root.contains(where: { $0.name == "Books" }))
        XCTAssertFalse(root.contains(where: { $0.name == "Android" }))

        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("tkos-live-adb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let testName = "TheKidsTransferADBTest.pdf"
        let src = scratch.appendingPathComponent(testName)
        let payload = Data("%PDF-1.4\n% ADB fallback check\n%%EOF\n".utf8)
        try payload.write(to: src)

        try adb.uploadFile(localURL: src, toDirectoryPath: "/Books") { _, _ in true }
        let listed = try adb.listDirectory(path: "/Books")
        guard let item = listed.first(where: { $0.name == testName }) else {
            XCTFail("ADB uploaded file not found in /Books")
            return
        }

        let dlDir = scratch.appendingPathComponent("dl")
        try adb.downloadItem(item, toLocalDirectory: dlDir) { _, _ in true }
        XCTAssertEqual(try Data(contentsOf: dlDir.appendingPathComponent(testName)), payload)

        try adb.deleteItem(item)
        let after = try adb.listDirectory(path: "/Books")
        XCTAssertFalse(after.contains(where: { $0.name == testName }))
    }

    @MainActor
    func testCaptureLiveWindowScreenshot() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["THEKIDS_LIVE_SCREENSHOT_TEST"] == "1",
            "Set THEKIDS_LIVE_SCREENSHOT_TEST=1 to capture live app screenshot."
        )
        guard let outPath = ProcessInfo.processInfo.environment["THEKIDS_SCREENSHOT_PATH"], !outPath.isEmpty else {
            throw XCTSkip("THEKIDS_SCREENSHOT_PATH not set.")
        }

        // Wait up to 8 seconds for the host app window to connect and load /Books.
        let deadline = Date().addingTimeInterval(8.0)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }

        guard let window = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width >= 700 }) else {
            XCTFail("Could not locate live app window for screenshot")
            return
        }

        window.setContentSize(NSSize(width: 1020, height: 660))
        window.appearance = NSAppearance(named: .darkAqua)
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        guard let contentView = window.contentView else {
            XCTFail("Window has no contentView")
            return
        }
        let bounds = contentView.bounds
        let scale: CGFloat = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(bounds.width * scale),
            pixelsHigh: Int(bounds.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            XCTFail("Failed to allocate bitmap rep")
            return
        }
        rep.size = bounds.size
        contentView.cacheDisplay(in: bounds, to: rep)

        guard let png = rep.representation(using: .png, properties: [:]) else {
            XCTFail("Failed to encode PNG")
            return
        }
        let outURL = URL(fileURLWithPath: outPath)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: outURL)
        print("Saved live screenshot to \(outPath) (\(png.count) bytes)")
    }
}
