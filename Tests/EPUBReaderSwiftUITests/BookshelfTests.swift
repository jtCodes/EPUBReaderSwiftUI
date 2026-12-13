import SwiftUI
import XCTest
@testable import EPUBReaderSwiftUI

final class BookshelfTests: XCTestCase {
    @MainActor func testBookChangesStayWithTheirID() throws {
        let first = EPUBSource.fileURL(URL(fileURLWithPath: "/one.epub"))
        let second = EPUBSource.remoteURL("https://example.com/two.epub")
        var saved: [String: EPUBReadingState] = [:]
        let states = Binding(get: { saved }, set: { saved = $0 })
        let shelf = EPUBBookshelf(books: [first, second], source: { $0 }) { _ in EmptyView() }
            .readingStates(states)
        let one = shelf.state(for: first.id)
        let two = shelf.state(for: second.id)
        XCTAssertTrue(saved.isEmpty)
        one.wrappedValue.preferences.textAlignment = .left
        two.wrappedValue.preferences.fontSize = 1.5
        one.wrappedValue.preferences.fontSize = 1.25
        let reordered = EPUBBookshelf(books: [second, first], source: { $0 }) { _ in EmptyView() }
            .readingStates(states)
        XCTAssertEqual(reordered.state(for: first.id).wrappedValue.preferences,
                       .init(fontSize: 1.25, textAlignment: .left))
        XCTAssertEqual(reordered.state(for: second.id).wrappedValue.preferences, .init(fontSize: 1.5))
    }

    func testReadingStateRoundTrip() throws {
        let locator = try XCTUnwrap(EPUBReaderSwiftUILocator(jsonString:
            #"{"href":"part1.xhtml","type":"application/xhtml+xml","locations":{"progression":0.25}}"#))
        let state = EPUBReadingState(
            locator: locator, preferences: .init(fontSize: 1.25, textAlignment: .right),
            bookmarks: [EPUBBookmark(locator: locator, title: "First chapter")],
            highlights: [EPUBHighlight(locator: locator, style: .underline, note: "Revisit")]
        )
        let saved = ["first": state, "unopened": EPUBReadingState()]
        let data = try JSONEncoder().encode(saved)
        XCTAssertEqual(try JSONDecoder().decode([String: EPUBReadingState].self, from: data), saved)
    }
}
