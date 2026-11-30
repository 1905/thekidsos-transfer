import XCTest
@testable import TheKidsTransfer

final class TabletItemTests: XCTestCase {
    func testPathNormalizationPreventsTraversal() {
        XCTAssertEqual(TabletItem.normalizePath(""), "/")
        XCTAssertEqual(TabletItem.normalizePath("/"), "/")
        XCTAssertEqual(TabletItem.normalizePath("//Books//Dog Man/"), "/Books/Dog Man")
        XCTAssertEqual(TabletItem.normalizePath("/Books/../etc/passwd"), "/Books/etc/passwd")
        XCTAssertEqual(TabletItem.joinPath("/", "Books"), "/Books")
        XCTAssertEqual(TabletItem.joinPath("/Books", "Dog Man.pdf"), "/Books/Dog Man.pdf")
    }

    func testBookDetectionAndLabels() {
        let pdf = TabletItem(
            id: "mtp:1",
            name: "Space Adventure.pdf",
            path: "/Books/Space Adventure.pdf",
            size: 2_048_000,
            isFolder: false,
            modificationDate: nil,
            mtpObjectId: 1,
            storageId: 1
        )
        XCTAssertTrue(pdf.isSupportedBook)
        XCTAssertEqual(pdf.kindLabel, "PDF Book")
        XCTAssertFalse(pdf.isProtectedRootFolder)

        let booksDir = TabletItem(
            id: "mtp:2",
            name: "Books",
            path: "/Books",
            size: 0,
            isFolder: true,
            modificationDate: nil,
            mtpObjectId: 2,
            storageId: 1
        )
        XCTAssertFalse(booksDir.isSupportedBook)
        XCTAssertTrue(booksDir.isProtectedRootFolder)
        XCTAssertEqual(booksDir.sizeString, "—")
    }
}
