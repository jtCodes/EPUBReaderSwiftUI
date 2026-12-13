import XCTest
import EPUBReaderSwiftUI

final class ReaderInterfaceTests: XCTestCase {
    func testChapterNavigationIncludesNestedSectionsInReadingOrder() throws {
        let chapters = EPUBChapterRow.flatten([
            .init(href: "intro.xhtml", title: "Introduction"),
            .init(href: "book.xhtml", title: "Book", children: [
                .init(href: "book.xhtml#one", title: "One", children: [
                    .init(href: "book.xhtml#detail", title: "Detail")
                ]),
                .init(href: "book.xhtml#two", title: "Two")
            ])
        ])
        XCTAssertEqual(chapters.map(\.depth), [0, 0, 1, 2, 1])
        let location = try XCTUnwrap(EPUBReaderSwiftUILocator(jsonString:
            #"{"href":"book.xhtml","type":"application/xhtml+xml","title":"Detail"}"#))
        XCTAssertEqual(EPUBChapterRow.currentIndex(in: chapters, locator: location), 3)
        XCTAssertNil(EPUBChapterRow.currentIndex(in: chapters, locator: nil))
    }

    @MainActor func testPublicChapterRowsDistinguishHeadingsAndRepeatedLinks() throws {
        let reader = EPUBReaderViewModel()
        reader.tableOfContents = [
            .init(href: "#", title: "Part", children: [
                .init(href: "book.xhtml", title: "First"),
                .init(href: "book.xhtml", title: "Second")
            ]),
            .init(href: "  ", title: "Notes")
        ]
        let rows = reader.chapterRows
        XCTAssertEqual(rows.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 1, 0])
        XCTAssertEqual(rows.map(\.hasDestination), [false, true, true, false])
        XCTAssertEqual(rows[1].link.title, "First")
        let location = try XCTUnwrap(EPUBReaderSwiftUILocator(jsonString:
            #"{"href":"book.xhtml","type":"application/xhtml+xml","title":"Second"}"#))
        XCTAssertEqual(EPUBChapterRow.currentIndex(in: rows, locator: location, seekIndex: reader.seekIndex), 2)
        XCTAssertNil(reader.currentChapterIndex)
        reader.tableOfContents = []
        XCTAssertTrue(reader.chapterRows.isEmpty)
    }

    func testLegacyReadingPreferencesAndThemeRoundTrip() throws {
        let data = Data(#"{"fontSize":1.5,"textAlignment":"left"}"#.utf8)
        var prefs = try JSONDecoder().decode(EPUBReaderSwiftUIPreferences.self, from: data)
        XCTAssertEqual(prefs, .init(fontSize: 1.5, textAlignment: .left, theme: .light))
        for theme in EPUBReaderTheme.allCases {
            prefs.theme = theme
            let encoded = try JSONEncoder().encode(prefs)
            XCTAssertEqual(try JSONDecoder().decode(EPUBReaderSwiftUIPreferences.self, from: encoded), prefs)
        }
    }
}
