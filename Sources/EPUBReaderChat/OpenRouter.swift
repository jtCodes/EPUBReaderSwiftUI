import Foundation

enum OpenRouter {
    struct Message: Codable {
        let role: String
        let content: String
    }

    private struct Request: Encodable {
        let model: String
        let messages: [Message]
        let stream = true
    }

    static func request(apiKey: String, model: String, messages: [Message]) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace), !model.isEmpty else {
            throw EPUBChatError.missingConfiguration
        }
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(Request(model: model, messages: messages))
        return request
    }

    private struct Event: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { let content: String? }
            let delta: Delta?
            let finish_reason: String?
        }
        let choices: [Choice]?
        // Providers may return an error event even after a successful HTTP response.
        struct Failure: Decodable {}
        let error: Failure?
    }

    @MainActor
    static func stream(_ request: URLRequest, session: URLSession, receive: (String) -> Void) async throws {
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw EPUBChatError.incompleteReply }
        guard http.statusCode == 200 else { throw EPUBChatError.http(http.statusCode) }
        let decoder = JSONDecoder()
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { return }
            guard let event = try? decoder.decode(Event.self, from: Data(data.utf8)) else {
                throw EPUBChatError.incompleteReply
            }
            let choice = event.choices?.first
            if event.error != nil || choice?.finish_reason == "error" { throw EPUBChatError.providerError }
            if let text = choice?.delta?.content, !text.isEmpty { receive(text) }
        }
        throw EPUBChatError.incompleteReply
    }
}
