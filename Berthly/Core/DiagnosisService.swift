// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import Foundation
import Observation

// MARK: - DiagnosisService

/// App-level "Diagnose with AI" state: whether a key is saved, and how requests are sent.
@MainActor
@Observable
final class DiagnosisService {
    private(set) var hasKey: Bool
    @ObservationIgnored private let storage: any APIKeyStorage
    @ObservationIgnored private let transport: DiagnosisAPI.Transport

    init(storage: any APIKeyStorage = KeychainAPIKeyStorage(), transport: @escaping DiagnosisAPI.Transport = DiagnosisAPI.liveTransport) {
        self.storage = storage
        self.transport = transport
        hasKey = storage.containsKey()
    }

    /// Whitespace is trimmed because a key copied with its newline is an invalid header value.
    func saveKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try storage.write(trimmed)
        hasKey = true
    }

    func removeKey() throws {
        try storage.delete()
        hasKey = false
    }

    func diagnose(_ report: FailureReport) async throws -> Diagnosis {
        let storage = storage
        // Off the main actor: macOS may hold this call open behind a Keychain prompt.
        guard let key = try await Task.detached(operation: { try storage.read() }).value else {
            hasKey = false
            throw DiagnosisError.missingKey
        }
        return try await DiagnosisAPI.diagnose(report, apiKey: key, transport: transport)
    }
}

// MARK: - DiagnosisSession

/// One pass through the sheet: prepare a masked report, wait for the user's confirmation, send.
@MainActor
@Observable
final class DiagnosisSession {
    enum Phase: Equatable {
        case preparing
        case preview
        case sending
        case finished(Diagnosis)
        case failed(message: String)
    }

    private(set) var phase: Phase = .preparing
    private(set) var report: FailureReport?
    @ObservationIgnored private var task: Task<Void, Never>?

    func prepare(_ context: FailureContext) async {
        guard report == nil else { return }
        report = await Task.detached { FailureReport(context: context) }.value
        phase = .preview
    }

    /// Only ever called from the sheet's Send button: nothing is sent without the preview.
    func send(using service: DiagnosisService) {
        guard let report, canSend else { return }
        phase = .sending
        task = Task {
            do {
                let diagnosis = try await service.diagnose(report)
                guard !Task.isCancelled else { return }
                phase = .finished(diagnosis)
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(message: error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
    }

    func waitUntilFinished() async {
        await task?.value
    }

    private var canSend: Bool {
        switch phase {
        case .preview, .failed: true
        case .preparing, .sending, .finished: false
        }
    }
}
