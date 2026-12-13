import SwiftUI
import XCTest
import EPUBReaderSwiftUI

final class DismissActionTests: XCTestCase {
    @MainActor func testDismissBeforePublicationOpensPreservesPositionAndPreferences() throws {
        let saved = try XCTUnwrap(EPUBReaderSwiftUILocator(jsonString:
            #"{"href":"part1.xhtml","type":"application/xhtml+xml","locations":{"progression":0.42}}"#))
        let preferences = EPUBReaderSwiftUIPreferences(fontSize: 1.25, textAlignment: .left)
        var closeCount = 0
        let action = EPUBReaderDismissAction()
        action.dismiss() // No pending request should reach the next reader.
        let view = EPUBReaderView(
            url: URL(fileURLWithPath: "/missing.epub"),
            initialLocator: saved,
            initialPreferences: preferences
        ) { locator, settings in
            closeCount += 1
            XCTAssertEqual(locator, saved)
            XCTAssertEqual(settings, preferences)
        }
        .epubReaderDismissAction(action)

        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        XCTAssertEqual(closeCount, 0)
        action.dismiss()
        XCTAssertEqual(closeCount, 1)
    }
}
