// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import Foundation

/// In-memory stand-ins for the Keychain and Anthropic's API, for mock-mode UI tests and previews.
nonisolated final class MockAPIKeyStorage: APIKeyStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var key: String?

    init(key: String?) {
        self.key = key
    }

    func containsKey() -> Bool { lock.withLock { key != nil } }
    func read() throws -> String? { lock.withLock { key } }
    func write(_ key: String) throws { lock.withLock { self.key = key } }
    func delete() throws { lock.withLock { key = nil } }
}

nonisolated enum MockDiagnosis {
    static let response = """
        {"model": "claude-opus-5-5", "stop_reason": "end_turn", "stop_details": null,
         "content": [{"type": "text", "text": "Mock diagnosis: the registry rejected the request."}],
         "usage": {"input_tokens": 1000, "output_tokens": 100}}
        """

    static let transport: DiagnosisAPI.Transport = { request in
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badURL)
        }
        return (Data(Self.response.utf8), response)
    }
}
