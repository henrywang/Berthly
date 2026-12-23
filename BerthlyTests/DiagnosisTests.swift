// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import Foundation
import Testing
@testable import Berthly

private let context = FailureContext(
    operation: .run(RunOptions(reference: "alpine", env: ["API_TOKEN": "s3cr3t-value"])),
    exitCode: 1, message: "denied for s3cr3t-value", logLines: ["trying s3cr3t-value"]
)
private let sampleReport = FailureReport(context: context)

private actor RequestLog {
    private(set) var requests: [URLRequest] = []
    func add(_ request: URLRequest) { requests.append(request) }
}

private func stub(_ json: String, status: Int = 200, log: RequestLog = RequestLog()) -> DiagnosisAPI.Transport {
    { request in
        await log.add(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(json.utf8), response)
    }
}

struct DiagnosisAPITests {
    private func json(of request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func requestHasExpectedEndpointHeadersAndBody() throws {
        let request = try DiagnosisAPI.request(for: sampleReport, apiKey: "test-key")
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")

        let body = try json(of: request)
        #expect(Set(body.keys) == ["model", "max_tokens", "system", "messages", "output_config", "fallbacks"])
        #expect(body["model"] as? String == "claude-opus-5-5")
        #expect(body["max_tokens"] as? Int == 16_000)
        #expect(body["fallbacks"] as? String == "default")
        #expect(body["output_config"] as? [String: String] == ["effort": "medium"])
    }

    /// The privacy promise: what is sent is the preview, and neither holds the secret.
    @Test func bodyCarriesOnlyWhatThePreviewShows() throws {
        let request = try DiagnosisAPI.request(for: sampleReport, apiKey: "test-key")
        let body = try json(of: request)
        let messages = try #require(body["messages"] as? [[String: String]])
        let system = try #require(body["system"] as? String)
        #expect(messages == [["role": "user", "content": sampleReport.text]])
        #expect(DiagnosisAPI.preview(of: sampleReport) == "\(system)\n\n\(sampleReport.text)")

        let data = try #require(request.httpBody)
        let raw = try #require(String(data: data, encoding: .utf8))
        #expect(!raw.contains("s3cr3t"))
        #expect(!raw.contains("test-key"))
    }

    @Test func parsesTextAndCost() throws {
        let data = Data("""
            {"model": "claude-opus-5-5", "stop_reason": "end_turn", "stop_details": null, "new_field": 1,
             "content": [{"type": "thinking", "thinking": "", "signature": "x"}, {"type": "text", "text": "Fix it."}],
             "usage": {"input_tokens": 1000, "output_tokens": 500}}
            """.utf8)
        let diagnosis = try DiagnosisAPI.diagnosis(from: data, status: 200)
        #expect(diagnosis.text == "Fix it.")
        #expect(!diagnosis.isTruncated)
        #expect(abs((diagnosis.estimatedCost ?? 0) - 0.014) < 1e-9)
        #expect(diagnosis.usageSummary == "Estimated cost $0.0140 · 1000 input and 500 output tokens")
    }

    private func fallbackResponse(category: String, model: String = "claude-opus-4-8") -> Data {
        Data("""
            {"model": "\(model)", "stop_reason": "end_turn", "stop_details": null,
             "content": [{"type": "fallback", "from": {"model": "claude-opus-5-5"}, "to": {"model": "\(model)"},
                          "trigger": {"type": "refusal", "category": "\(category)"}},
                         {"type": "text", "text": "ok"}],
             "usage": {"input_tokens": 20000, "output_tokens": 1000, "iterations": [
               {"type": "message", "model": "claude-opus-5-5", "input_tokens": 20000, "output_tokens": 0},
               {"type": "fallback_message", "model": "\(model)", "input_tokens": 20000, "output_tokens": 1000}]}}
            """.utf8)
    }

    /// The two totals are Anthropic's own worked example on its refusal pricing page.
    @Test(arguments: [("cyber", 0.125), ("bio", 0.205)])
    func fallbackCostAddsTheDeclinedAttemptOnlyWhenBilled(category: String, expected: Double) throws {
        let diagnosis = try DiagnosisAPI.diagnosis(from: fallbackResponse(category: category), status: 200)
        #expect(abs((diagnosis.estimatedCost ?? 0) - expected) < 1e-9)
        #expect(diagnosis.inputTokens == 40_000)
    }

    @Test func unknownModelReportsNoCostInsteadOfAWrongOne() throws {
        let diagnosis = try DiagnosisAPI.diagnosis(from: fallbackResponse(category: "cyber", model: "claude-new"), status: 200)
        #expect(diagnosis.estimatedCost == nil)
        #expect(diagnosis.usageSummary.hasPrefix("Cost unknown"))
    }

    @Test func refusalIsAnErrorEvenWithPartialText() {
        let data = Data("""
            {"model": "claude-opus-5-5", "stop_reason": "refusal", "stop_details": {"type": "refusal", "category": "cyber"},
             "content": [{"type": "text", "text": "partial"}], "usage": {"input_tokens": 10, "output_tokens": 0}}
            """.utf8)
        #expect(throws: DiagnosisError.refused(usage: "Estimated cost $0.0000 · 10 input and 0 output tokens")) {
            try DiagnosisAPI.diagnosis(from: data, status: 200)
        }
    }

    @Test func maxTokensMarksTheAnswerTruncated() throws {
        let data = Data("""
            {"model": "claude-opus-5-5", "stop_reason": "max_tokens", "content": [{"type": "text", "text": "cut"}],
             "usage": {"input_tokens": 1, "output_tokens": 1}}
            """.utf8)
        #expect(try DiagnosisAPI.diagnosis(from: data, status: 200).isTruncated)
    }

    @Test func httpErrorsCarryTheStatusAndMessage() {
        let data = Data(#"{"type": "error", "error": {"type": "invalid_request_error", "message": "bad field"}}"#.utf8)
        #expect(throws: DiagnosisError.api(status: 400, message: "bad field")) {
            try DiagnosisAPI.diagnosis(from: data, status: 400)
        }
        #expect(throws: DiagnosisError.api(status: 502, message: nil)) {
            try DiagnosisAPI.diagnosis(from: Data("<html>".utf8), status: 502)
        }
        #expect(throws: DiagnosisError.unreadableResponse) {
            try DiagnosisAPI.diagnosis(from: Data("<html>".utf8), status: 200)
        }
        #expect(DiagnosisError.api(status: 401, message: "x").localizedDescription.contains("API key"))
    }
}

@MainActor
struct DiagnosisServiceTests {
    @Test func keyIsTrimmedSavedAndRemoved() throws {
        let storage = MockAPIKeyStorage(key: nil)
        let service = DiagnosisService(storage: storage, transport: MockDiagnosis.transport)
        #expect(!service.hasKey)
        try service.saveKey("  \n")
        #expect(!service.hasKey)
        try service.saveKey(" key\n")
        #expect(service.hasKey)
        #expect(try storage.read() == "key")
        try service.removeKey()
        #expect(!service.hasKey)
        #expect(try storage.read() == nil)
    }

    @Test func nothingIsSentUntilConfirmed() async {
        let log = RequestLog()
        let service = DiagnosisService(storage: MockAPIKeyStorage(key: "key"), transport: stub(MockDiagnosis.response, log: log))
        let session = DiagnosisSession()

        session.send(using: service)
        await session.prepare(context)
        #expect(session.phase == .preview)
        #expect(await log.requests.isEmpty)

        session.send(using: service)
        await session.waitUntilFinished()
        guard case .finished(let diagnosis) = session.phase else {
            Issue.record("unexpected phase \(session.phase)")
            return
        }
        #expect(diagnosis.text.hasPrefix("Mock diagnosis"))
        #expect(await log.requests.count == 1)
    }

    @Test func failureCanBeRetriedAndMissingKeySendsNothing() async {
        let log = RequestLog()
        let session = DiagnosisSession()
        await session.prepare(context)

        session.send(using: DiagnosisService(storage: MockAPIKeyStorage(key: nil), transport: stub("", log: log)))
        await session.waitUntilFinished()
        #expect(session.phase == .failed(message: DiagnosisError.missingKey.localizedDescription))
        #expect(await log.requests.isEmpty)

        session.send(using: DiagnosisService(storage: MockAPIKeyStorage(key: "key"), transport: stub("{}", status: 529, log: log)))
        await session.waitUntilFinished()
        #expect(session.phase == .failed(message: DiagnosisError.api(status: 529, message: nil).localizedDescription))
        #expect(await log.requests.count == 1)
    }
}
