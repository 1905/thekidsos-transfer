import XCTest
@testable import TheKidsTransfer

final class StorageFilterTests: XCTestCase {
    func testHidesSystemFoldersAtRoot() {
        for folder in ["Android", "MIUI", "LOST.DIR", "Alarms", "Notifications", "Ringtones", "com.xiaomi.cache"] {
            XCTAssertFalse(
                StorageFilter.isVisible(name: folder, isFolder: true, parentPath: "/"),
                "Expected system folder \(folder) to be hidden at root"
            )
        }
    }

    func testShowsCuratedUserFoldersAtRoot() {
        for folder in ["Books", "Movies", "Music", "Pictures", "Documents", "Download", "DCIM", "Audiobooks", "My Folder"] {
            XCTAssertTrue(
                StorageFilter.isVisible(name: folder, isFolder: true, parentPath: "/"),
                "Expected user folder \(folder) to be visible at root"
            )
        }
    }

    func testHidesDotfilesAndSystemJunkEverywhere() {
        for name in [".Trash", ".thumbnails", ".DS_Store", "._Book.pdf", ".nomedia", "__MACOSX", "Thumbs.db"] {
            XCTAssertFalse(StorageFilter.isVisible(name: name, isFolder: false, parentPath: "/Books"))
            XCTAssertFalse(StorageFilter.isVisible(name: name, isFolder: true, parentPath: "/Books"))
        }
    }

    func testHidesStrayRootDebugXmlDumpsButAllowsBooksAtRoot() {
        XCTAssertFalse(StorageFilter.isVisible(name: "window.xml", isFolder: false, parentPath: "/"))
        XCTAssertFalse(StorageFilter.isVisible(name: "_usb_install.xml", isFolder: false, parentPath: "/"))
        XCTAssertFalse(StorageFilter.isVisible(name: "app.apk", isFolder: false, parentPath: "/Download"))
        XCTAssertFalse(StorageFilter.isVisible(name: "download.part", isFolder: false, parentPath: "/Books"))

        XCTAssertTrue(StorageFilter.isVisible(name: "Space Dino.pdf", isFolder: false, parentPath: "/"))
        XCTAssertTrue(StorageFilter.isVisible(name: "Dog Man.epub", isFolder: false, parentPath: "/Books"))
        XCTAssertTrue(StorageFilter.isVisible(name: "Comic.cbz", isFolder: false, parentPath: "/Books/Comics"))
    }

    func testSkipsMacOSJunkOnUpload() {
        XCTAssertTrue(StorageFilter.shouldSkipOnUpload(url: URL(fileURLWithPath: "/tmp/.DS_Store")))
        XCTAssertTrue(StorageFilter.shouldSkipOnUpload(url: URL(fileURLWithPath: "/tmp/._DogMan.pdf")))
        XCTAssertTrue(StorageFilter.shouldSkipOnUpload(url: URL(fileURLWithPath: "/tmp/__MACOSX")))
        XCTAssertFalse(StorageFilter.shouldSkipOnUpload(url: URL(fileURLWithPath: "/tmp/DogMan.pdf")))
    }

    func testProtectsCoreRootFoldersFromDeletion() {
        XCTAssertTrue(StorageFilter.isProtectedFolder(path: "/"))
        XCTAssertTrue(StorageFilter.isProtectedFolder(path: "/Books"))
        XCTAssertTrue(StorageFilter.isProtectedFolder(path: "/Movies"))
        XCTAssertTrue(StorageFilter.isProtectedFolder(path: "/Download"))
        XCTAssertFalse(StorageFilter.isProtectedFolder(path: "/Books/Dog Man"))
        XCTAssertFalse(StorageFilter.isProtectedFolder(path: "/CustomFolder"))
    }

    func testRecognizesReadMeBookFormats() {
        XCTAssertTrue(StorageFilter.isSupportedBook(filename: "Story.pdf"))
        XCTAssertTrue(StorageFilter.isSupportedBook(filename: "Novel.EPUB"))
        XCTAssertTrue(StorageFilter.isSupportedBook(filename: "Comic.cbz"))
        XCTAssertFalse(StorageFilter.isSupportedBook(filename: "Movie.mp4"))
        XCTAssertFalse(StorageFilter.isSupportedBook(filename: "Photo.jpg"))
    }
}
