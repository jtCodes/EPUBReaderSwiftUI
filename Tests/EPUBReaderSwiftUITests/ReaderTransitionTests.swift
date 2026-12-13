import SwiftUI
import UIKit
import XCTest
@testable import EPUBReaderSwiftUI

final class ReaderTransitionTests: XCTestCase {
    @MainActor func testInitialPaperUsesBookThemeInBothSystemAppearances() {
        let themes: [(EPUBReaderTheme, ColorScheme, UIColor)] = [
            (.light, .light, UIColor(red: 1, green: 1, blue: 1, alpha: 1)),
            (.dark, .dark, UIColor(red: 0, green: 0, blue: 0, alpha: 1)),
            (.sepia, .light, UIColor(red: 250 / 255, green: 244 / 255, blue: 232 / 255, alpha: 1))
        ]
        for (theme, scheme, paper) in themes {
            XCTAssertEqual(theme.readerColorScheme, scheme)
            for style: UIUserInterfaceStyle in [.dark, .light] {
                let traits = UITraitCollection(userInterfaceStyle: style)
                XCTAssertEqual(theme.pageBackground.resolvedColor(with: traits), paper)
            }
        }
    }

    func testBookCanOpenFromCoverButtonOrBookmark() throws {
        let locator = try XCTUnwrap(EPUBReaderSwiftUILocator(jsonString:
            #"{"href":"chapter.xhtml","type":"application/xhtml+xml"}"#))
        let bookmark = EPUBBookmark(locator: locator, title: "Chapter")
        let cover = ShelfOrigin(book: "book", bookmark: nil)
        let button = ShelfOrigin(book: "book", bookmark: nil, sourceID: "read")
        let row = ShelfOrigin(book: "book", bookmark: bookmark.id, sourceID: "saved")

        XCTAssertEqual(Set([cover, button, row]).count, 3)
        XCTAssertEqual(button.resolved(in: []), button)
        XCTAssertEqual(row.resolved(in: [bookmark]), row)
        XCTAssertEqual(row.resolved(in: []), cover)
    }

    @MainActor func testReturnUsesCurrentVisiblePosition() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.isHidden = false
        defer { window.isHidden = true }
        let list = UIScrollView(frame: CGRect(x: 10, y: 80, width: 360, height: 300))
        list.contentInsetAdjustmentBehavior = .never
        list.contentSize = CGSize(width: 360, height: 900)
        window.addSubview(list)
        let button = UIView(frame: CGRect(x: 20, y: 170, width: 200, height: 44))
        list.addSubview(button)
        let anchor = ReaderAnchor()
        anchor.view = button
        XCTAssertEqual(anchor.frame, CGRect(x: 30, y: 250, width: 200, height: 44))
        list.contentOffset.y = 100
        XCTAssertEqual(anchor.frame, CGRect(x: 30, y: 150, width: 200, height: 44))
        list.contentOffset.y = 190
        XCTAssertEqual(anchor.frame, CGRect(x: 30, y: 80, width: 200, height: 24))
        list.contentOffset.y = 240
        XCTAssertNil(anchor.frame)
        list.contentOffset.y = 0
        button.removeFromSuperview()
        XCTAssertNil(anchor.frame)
    }

    func testReaderScalesUniformlyAndMovesToTheTappedButton() {
        let screen = CGRect(x: 0, y: 45, width: 432, height: 810)
        let button = CGRect(x: 32, y: 710, width: 144, height: 46)
        let target = ReaderZoomTarget(frame: button, radius: 23)
        XCTAssertEqual(target.scale(in: screen), 1.0 / 3.0)
        XCTAssertEqual(target.offset(in: screen), CGSize(width: -112, height: 283))
    }

    func testMissingDestinationKeepsReaderInPlace() {
        let screen = CGRect(x: 0, y: 45, width: 390, height: 810)
        let missing = ReaderZoomTarget(frame: .zero, radius: 0)
        XCTAssertEqual(missing.scale(in: screen), 1)
        XCTAssertEqual(missing.offset(in: screen), .zero)
    }

    func testCornerRadiusMatchesCoverAndCapsule() {
        let frame = CGRect(x: 30, y: 150, width: 200, height: 44)
        XCTAssertEqual(ReaderZoomTarget(frame: frame, radius: 6).radius, 6)
        XCTAssertEqual(ReaderZoomTarget(frame: frame, radius: 100).radius, 22)
    }
}
