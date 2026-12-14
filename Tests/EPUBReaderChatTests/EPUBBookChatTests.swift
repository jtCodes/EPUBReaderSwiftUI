import XCTest
@testable import EPUBReaderChat

private final class StubRouter: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "Authorization")
        let response = HTTPURLResponse(url: request.url!, statusCode: key == "Bearer invalid" ? 401 : 200,
                                       httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        func send(_ value: String) {
            client?.urlProtocol(self, didLoad: Data((value + "\n\n").utf8))
        }
        send(": OPENROUTER PROCESSING")
        send(#"data: {"choices":[{"delta":{"role":"assistant"}}]}"#)
        send(#"data: {"choices":[{"delta":{"content":"Another "}}]}"#)
        if key == "Bearer failed" { send(#"data: {"error":{"message":"internal"}}"#) }
        if key == "Bearer waiting" { return }
        send(#"data:{"choices":[{"delta":{"content":"reading 📖"}}]}"#)
        send(#"data: {"choices":[],"usage":{}}"#)
        if key != "Bearer truncated" { send("data: [DONE]") }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class EPUBBookChatTests: XCTestCase {
    private func chat() -> EPUBBookChat {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubRouter.self]
        return EPUBBookChat(passage: "The lantern went out.", session: URLSession(configuration: config))
    }

    func testStreamAndBoundedRequest() async throws {
        let chat = chat()
        for i in 1...7 {
            try await chat.send("Question \(i)", apiKey: "stub", model: "test")
        }
        XCTAssertEqual(chat.turns.count, 7)
        XCTAssertEqual(chat.turns.last?.answer, "Another reading 📖")
        XCTAssertFalse(chat.isSending)
        let request = try chat.makeRequest(question: "Why?", apiKey: " secret ", model: " test ")
        XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        let data = try XCTUnwrap(request.httpBody)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("secret"))
        struct Body: Decodable { let messages: [OpenRouter.Message]; let stream: Bool; let model: String }
        let body = try JSONDecoder().decode(Body.self, from: data)
        XCTAssertTrue(body.stream)
        XCTAssertEqual(body.model, "test")
        XCTAssertEqual(body.messages.count, 14)
        XCTAssertEqual(body.messages.first?.role, "system")
        XCTAssertTrue(body.messages[1].content.contains(chat.passage))
        XCTAssertTrue(body.messages[1].content.hasSuffix("Question 2"))
        XCTAssertEqual(body.messages[2].role, "assistant")
        XCTAssertEqual(body.messages.last?.content, "Why?")
    }

    func testFailureDoesNotPolluteHistory() async throws {
        let chat = chat()
        try await chat.send("First", apiKey: "stub", model: "test")
        for (key, expected) in [("invalid", EPUBChatError.http(401)), ("failed", .providerError),
                                ("truncated", .incompleteReply), ("", .missingConfiguration)] {
            do {
                try await chat.send("Second", apiKey: key, model: "test")
                XCTFail("Expected an error")
            } catch {
                XCTAssertEqual(error as? EPUBChatError, expected)
            }
            XCTAssertFalse(chat.isSending)
            XCTAssertEqual(chat.turns.map(\.question), ["First"])
        }
    }

    func testCancellationAndOverlappingSends() async throws {
        let chat = chat()
        let task = Task { try await chat.send("First", apiKey: "waiting", model: "test") }
        for _ in 0..<100 where chat.turns.first?.answer.isEmpty != false {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(chat.turns.first?.answer, "Another ")
        do {
            try await chat.send("Second", apiKey: "stub", model: "test")
            XCTFail("Should reject concurrent sends")
        } catch {
            XCTAssertEqual(error as? EPUBChatError, .busy)
        }
        task.cancel()
        do {
            try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertTrue(chat.turns.isEmpty)
        XCTAssertFalse(chat.isSending)
    }

    func testInputLimits() async {
        let chat = chat()
        for (message, expected) in [("\n", EPUBChatError.missingText),
                                    (String(repeating: "x", count: 2_001), .textTooLong)] {
            do {
                try await chat.send(message, apiKey: "stub", model: "test")
                XCTFail("Expected input validation")
            } catch {
                XCTAssertEqual(error as? EPUBChatError, expected)
            }
        }
        XCTAssertTrue(chat.turns.isEmpty)
        for passage in ["  ", String(repeating: "x", count: 8_001)] {
            XCTAssertThrowsError(try EPUBBookChat(passage: passage).makeRequest(
                question: "Why?", apiKey: "stub", model: "test"))
        }
    }
}
