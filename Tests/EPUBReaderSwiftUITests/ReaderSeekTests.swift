import XCTest
@testable import EPUBReaderSwiftUI

final class ReaderSeekTests: XCTestCase {
    private func position(_ href: String, _ number: Int, _ progression: Double) throws -> EPUBReaderSwiftUILocator {
        try XCTUnwrap(EPUBReaderSwiftUILocator(json: [
            "href": href, "type": "application/xhtml+xml",
            "locations": ["position": number, "totalProgression": progression] as [String: Any]
        ]))
    }

    func testPreviewAndJumpAgreeAcrossChaptersAndSplitResources() throws {
        let index = try EPUBSeekIndex(positions: [
            [position("a.xhtml", 1, 0), position("a.xhtml", 2, 0.25)],
            [], [position("continued.xhtml", 3, 0.5)], [position("b.xhtml", 4, 0.75)]
        ], chapters: EPUBChapterRow.flatten([
            .init(href: "a.xhtml#one", title: "One", children: [.init(href: "b.xhtml#two", title: "Two")])
        ]))

        XCTAssertEqual(index.preview(at: 0)?.position, 1)
        XCTAssertEqual(index.preview(at: 0.25)?.position, 2)
        XCTAssertEqual(index.preview(at: 0.749)?.chapterTitle, "One")
        XCTAssertEqual(index.preview(at: 0.75)?.chapterTitle, "Two")
        XCTAssertEqual(index.preview(at: 1)?.position, 4)
        XCTAssertEqual(index.preview(at: 1)?.positionCount, 4)
        XCTAssertEqual(index.locator(at: 0.375)?.locations.progression, 0.75)
        XCTAssertEqual(index.locator(at: 0.75)?.locations.progression, 0)
        XCTAssertEqual(index.locator(at: 1)?.locations.progression, 1)
        for target in stride(from: 0.0, through: 1.0, by: 0.001) {
            let locator = try XCTUnwrap(index.locator(at: target))
            XCTAssertEqual(locator.locations.position, index.preview(at: target)?.position)
            XCTAssertEqual(locator.locations.totalProgression, target)
        }
    }

    func testChapterStartsAndSelectionUseTheAvailableBookStructure() throws {
        let rows = EPUBChapterRow.flatten([
            .init(href: "", title: "Part I", children: [
                .init(href: "first.xhtml#start", title: "First"),
                .init(href: "first.xhtml#next", title: "Next")
            ]),
            .init(href: "second.xhtml", title: "Second")
        ])
        let continuation = try position("continued.xhtml", 2, 0.33)
        let index = try EPUBSeekIndex(positions: [
            [position("first.xhtml", 1, 0)], [continuation], [position("second.xhtml", 3, 0.66)]
        ], chapters: rows)
        XCTAssertFalse(rows[0].hasDestination)
        XCTAssertEqual(rows.map { index.startPosition(for: $0.link) }, [nil, 1, nil, 3])
        XCTAssertEqual(EPUBChapterRow.currentIndex(in: rows, locator: continuation, seekIndex: index), 1)
        var location = try position("first.xhtml", 1, 0)
        location.locations.fragments = ["next"]
        location.title = "First"
        XCTAssertEqual(EPUBChapterRow.currentIndex(in: rows, locator: location, seekIndex: index), 2)
    }

    func testFixedPageAndMissingMetadata() throws {
        let index = try EPUBSeekIndex(positions: [
            [position("page1.xhtml", 1, 0)], [position("page2.xhtml", 2, 0.5)]
        ], isFixedLayout: true)
        XCTAssertNil(index.preview(at: 0.5)?.chapterTitle)
        XCTAssertEqual(index.preview(at: 0.5)?.isFixedLayout, true)
        XCTAssertEqual(index.locator(at: 1)?.locations.position, 2)
        XCTAssertEqual(index.locator(at: 1)?.locations.progression, 0)
        XCTAssertNil(index.preview(at: .nan))
        XCTAssertNil(index.locator(at: -1))
        XCTAssertNil(index.locator(at: 1.1))
        XCTAssertNil(EPUBSeekIndex().preview(at: 0))
    }
}
