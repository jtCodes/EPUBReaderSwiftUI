import XCTest
import WebKit
@testable import EPUBReaderChat

@MainActor
final class ReadingContextTests: XCTestCase {
    func testFirstQuestionIncludesReadingContext() throws {
        let context = EPUBChatContext(passage: "She sat down.", precedingText: "Her father left.",
                                      title: "The Visit", author: "A. Writer", chapter: "Home", isSelection: false)
        let chat = EPUBBookChat(context: context)
        let request = try chat.makeRequest(question: "Why did she do that?", apiKey: "stub", model: "test")
        struct Body: Decodable { let messages: [OpenRouter.Message] }
        let body = try JSONDecoder().decode(Body.self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body.messages.count, 2)
        XCTAssertEqual(body.messages[1].role, "user")
        XCTAssertEqual(body.messages[1].content, """
        Book: The Visit

        Author: A. Writer

        Chapter: Home

        Leading up to this:
        Her father left.

        Current page:
        She sat down.

        Reader:
        Why did she do that?
        """)
    }

    func testPriorTextIsTrimmedFromTheBeginning() {
        let before = "OLD" + String(repeating: "a", count: 9_000) + "recent"
        let context = EPUBChatContext(passage: "focus", precedingText: before)
        XCTAssertEqual(context.precedingText.count + context.passage.count, 8_000)
        XCTAssertTrue(context.precedingText.hasSuffix("recent"))
        XCTAssertFalse(context.precedingText.contains("OLD"))
        XCTAssertEqual(context.passage, "focus")
    }

    func testSelectionCutsOffAtExactWord() async throws {
        let page = try await capture("""
            document.body.innerHTML = '<p>First line.</p><p hidden>Hidden</p><p>They said hello. Later.</p>';
            const node = document.querySelector('p:last-child').firstChild;
            window.getSelection().setBaseAndExtent(node, 15, node, 10);
            """)
        XCTAssertEqual(page.selected, "hello")
        XCTAssertEqual(page.before, "First line. They said")
        XCTAssertEqual(page.visible, "")
    }

    func testOnlyVisibleTextInOneParagraphSpanningColumns() async throws {
        let page = try await capture("""
            document.body.style.cssText = 'margin:0; height:100vh; column-width:100vw; column-gap:0; font:16px/24px monospace; white-space:pre; orphans:1; widows:1;';
            const lines = Math.floor(innerHeight / 24);
            document.body.textContent = Array(lines).fill('Before').concat(Array(lines).fill('Now'), ['Future']).join('\\n');
            document.body.getBoundingClientRect();
            document.body.style.transform = 'translateX(-100vw)';
            """)
        XCTAssertTrue(page.before.hasSuffix("Before"))
        XCTAssertFalse(page.before.contains("Now"))
        XCTAssertTrue(page.visible.hasPrefix("Now"))
        XCTAssertFalse(page.visible.contains("Before"))
        XCTAssertFalse(page.visible.contains("Future"))
    }

    private func capture(_ setup: String) async throws -> EPUBChatContext.Page {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let result = try await webView.evaluateJavaScript("""
        (() => {
            document.documentElement.innerHTML = '<head><meta name="viewport" content="width=device-width"></head><body></body>';
            \(setup)
            return \(EPUBChatContext.pageScript);
        })()
        """)
        let string = try XCTUnwrap(result as? String)
        return try JSONDecoder().decode(EPUBChatContext.Page.self, from: Data(string.utf8))
    }
}
