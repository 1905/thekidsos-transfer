import XCTest
@testable import TheKidsTransfer

final class HillClimbRegressionTests: XCTestCase {

    // MARK: - SafeLocalFileTransfer (Critical data-loss & collision guards)

    func testDownloadRejectsDirectoryCollisionAndPreservesExistingFolder() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("tkos-collision-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Existing Mac directory with a precious user file inside.
        let existingDir = tmp.appendingPathComponent("DogMan.pdf")
        try FileManager.default.createDirectory(at: existingDir, withIntermediateDirectories: true)
        let preciousFile = existingDir.appendingPathComponent("important.txt")
        try Data("do not delete".utf8).write(to: preciousFile)

        XCTAssertThrowsError(
            try SafeLocalFileTransfer.prepareStagedFile(in: tmp, filename: "DogMan.pdf")
        ) { err in
            XCTAssertEqual(err as? TransportError, .directoryCollision("DogMan.pdf"))
        }

        // Verify the existing directory and its contents are completely intact.
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: existingDir.path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
        XCTAssertEqual(try String(contentsOf: preciousFile, encoding: .utf8), "do not delete")
    }

    func testStagedFileCommitSetsPermissionsMtimeAndReplacesAtomically() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("tkos-stage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let target = tmp.appendingPathComponent("Book.pdf")
        try Data("old version".utf8).write(to: target)

        let staged = try SafeLocalFileTransfer.prepareStagedFile(in: tmp, filename: "Book.pdf")
        XCTAssertNotEqual(staged.tempURL, staged.finalURL)
        try Data("new version".utf8).write(to: staged.tempURL)

        let expectedDate = Date(timeIntervalSince1970: 1_700_000_000)
        try SafeLocalFileTransfer.commitStagedFile(staged, modificationDate: expectedDate)

        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "new version")
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.tempURL.path))

        let attrs = try FileManager.default.attributesOfItem(atPath: target.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o644)
        let mod = attrs[.modificationDate] as? Date
        XCTAssertEqual(mod?.timeIntervalSince1970 ?? 0, expectedDate.timeIntervalSince1970, accuracy: 2.0)
    }

    func testFailedStagedCleanupLeavesExistingFileIntact() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("tkos-cleanup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let target = tmp.appendingPathComponent("KeepMe.pdf")
        try Data("original good copy".utf8).write(to: target)

        let staged = try SafeLocalFileTransfer.prepareStagedFile(in: tmp, filename: "KeepMe.pdf")
        try Data("partial".utf8).write(to: staged.tempURL)
        SafeLocalFileTransfer.cleanupTempFile(staged.tempURL)

        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.tempURL.path))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "original good copy")
    }

    // MARK: - USBWatcher Peripheral Exclusion

    func testUSBWatcherExcludesNonTabletPeripheralsAndDetectsTablets() {
        // Samsung T7 SSD (Mass Storage 0x08 only) -> excluded
        XCTAssertFalse(
            USBWatcher.isEligibleTablet(
                deviceClass: 0,
                interfaceClasses: [0x08],
                vendorID: 0x04E8,
                vendorName: "Samsung",
                productName: "Portable SSD T7"
            )
        )
        // Lenovo USB-C Dock (Hub/Audio/HID/CDC) -> excluded
        XCTAssertFalse(
            USBWatcher.isEligibleTablet(
                deviceClass: 0,
                interfaceClasses: [0x01, 0x02, 0x03, 0x0A],
                vendorID: 0x17EF,
                vendorName: "Lenovo",
                productName: "ThinkPad USB-C Dock"
            )
        )
        // Google Titan Security Key (HID 0x03 / SmartCard 0x0B) -> excluded
        XCTAssertFalse(
            USBWatcher.isEligibleTablet(
                deviceClass: 0,
                interfaceClasses: [0x03, 0x0B],
                vendorID: 0x18D1,
                vendorName: "Google",
                productName: "Titan Security Key"
            )
        )
        // USB Hub (bDeviceClass 0x09) -> excluded
        XCTAssertFalse(
            USBWatcher.isEligibleTablet(
                deviceClass: 0x09,
                interfaceClasses: [],
                vendorID: 0x17EF,
                vendorName: "Lenovo",
                productName: "USB3 Hub"
            )
        )

        // Redmi Pad 2 in MTP+ADB mode (0x06 Still Imaging + 0xFF Vendor Specific) -> detected
        XCTAssertTrue(
            USBWatcher.isEligibleTablet(
                deviceClass: 0,
                interfaceClasses: [0x06, 0xFF],
                vendorID: 0x2717,
                vendorName: "Xiaomi",
                productName: "REDMI Pad 2 9.7"
            )
        )
        // Redmi Pad 2 in Charging+ADB mode (0xFF) -> detected
        XCTAssertTrue(
            USBWatcher.isEligibleTablet(
                deviceClass: 0,
                interfaceClasses: [0xFF],
                vendorID: 0x2717,
                vendorName: "Xiaomi",
                productName: "REDMI Pad 2 9.7"
            )
        )
        // Pure Charging-only Android tablet (0 active data interfaces) -> detected
        XCTAssertTrue(
            USBWatcher.isEligibleTablet(
                deviceClass: 0,
                interfaceClasses: [],
                vendorID: 0x2717,
                vendorName: "Xiaomi",
                productName: "REDMI Pad 2 9.7"
            )
        )
    }

    // MARK: - ADB Network Serial Guard

    func testADBNetworkSerialDetection() {
        XCTAssertTrue(ADBBackend.isNetworkSerial("192.168.1.50:5555"))
        XCTAssertTrue(ADBBackend.isNetworkSerial("adb-ac8a20b1-xyz._adb-tls-connect._tcp"))
        XCTAssertTrue(ADBBackend.isNetworkSerial("emulator-5554"))
        XCTAssertFalse(ADBBackend.isNetworkSerial("ac8a20b1"))
        XCTAssertFalse(ADBBackend.isNetworkSerial("2604ERP4DG"))
    }

    // MARK: - Upload & New Folder Visibility Consistency

    func testUploadAndNewFolderMatchBrowserVisibilityRules() {
        XCTAssertTrue(
            StorageFilter.shouldSkipOnUpload(
                url: URL(fileURLWithPath: "/tmp/Android"),
                isDirectory: true,
                destinationParentPath: "/"
            )
        )
        XCTAssertFalse(
            StorageFilter.shouldSkipOnUpload(
                url: URL(fileURLWithPath: "/tmp/Android"),
                isDirectory: true,
                destinationParentPath: "/Books"
            )
        )
        XCTAssertTrue(
            StorageFilter.shouldSkipOnUpload(
                url: URL(fileURLWithPath: "/tmp/book.part"),
                isDirectory: false,
                destinationParentPath: "/Books"
            )
        )
        XCTAssertTrue(
            StorageFilter.shouldSkipOnUpload(
                url: URL(fileURLWithPath: "/tmp/installer.apk"),
                isDirectory: false,
                destinationParentPath: "/Download"
            )
        )
        XCTAssertFalse(
            StorageFilter.shouldSkipOnUpload(
                url: URL(fileURLWithPath: "/tmp/Dog Man.pdf"),
                isDirectory: false,
                destinationParentPath: "/Books"
            )
        )

        XCTAssertFalse(StorageFilter.isAllowedNewFolderName("Android", in: "/"))
        XCTAssertFalse(StorageFilter.isAllowedNewFolderName(".secret", in: "/Books"))
        XCTAssertFalse(StorageFilter.isAllowedNewFolderName("com.xiaomi.cache", in: "/Books"))
        XCTAssertTrue(StorageFilter.isAllowedNewFolderName("Dog Man", in: "/Books"))
    }

    // MARK: - Search Selection Intersection & UInt64 Clamping

    func testSelectedItemsRespectsSearchFilter() {
        let vm = TransferViewModel()
        let a = TabletItem(id: "1", name: "Alpha.pdf", path: "/Books/Alpha.pdf", size: 100, isFolder: false, modificationDate: nil, mtpObjectId: 1, storageId: 1)
        let b = TabletItem(id: "2", name: "Beta.pdf", path: "/Books/Beta.pdf", size: 200, isFolder: false, modificationDate: nil, mtpObjectId: 2, storageId: 1)
        vm.items = [a, b]
        vm.selection = ["1", "2"]
        XCTAssertEqual(vm.selectedItems.map(\.id), ["1", "2"])

        vm.searchQuery = "Alpha"
        XCTAssertEqual(vm.selectedItems.map(\.id), ["1"])
        XCTAssertEqual(vm.selection, ["1"])
    }

    func testMaxUInt64SizesDoNotTrap() {
        let hugeItem = TabletItem(id: "h", name: "Huge.bin", path: "/Huge.bin", size: UInt64.max, isFolder: false, modificationDate: nil, mtpObjectId: 9, storageId: 1)
        XCTAssertFalse(hugeItem.sizeString.isEmpty)

        let hugeVol = StorageVolume(id: 1, name: "Storage", capacityBytes: UInt64.max, freeBytes: UInt64.max)
        XCTAssertFalse(hugeVol.freeString.isEmpty)
        XCTAssertFalse(hugeVol.capacityString.isEmpty)

        let hugeProgress = TransferProgressInfo(title: "Copying", currentFilename: "Huge.bin", itemIndex: 1, itemCount: 1, bytesSent: UInt64.max, bytesTotal: UInt64.max)
        XCTAssertNotNil(hugeProgress.byteDetail)
    }
}
