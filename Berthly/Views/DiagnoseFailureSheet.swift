// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import SwiftUI

// MARK: - Button

/// "Diagnose with AI" for a failure callout. Opens the preview; it never sends by itself.
struct DiagnoseButton: View {
    let context: FailureContext

    @Environment(DiagnosisService.self) private var service: DiagnosisService?
    @State private var showSheet = false

    var body: some View {
        if let service {
            Button("Diagnose with AI…", systemImage: "sparkles") { showSheet = true }
                .controlSize(.small)
                .accessibilityIdentifier("diagnoseButton")
                .sheet(isPresented: $showSheet) {
                    DiagnoseFailureSheet(context: context, service: service)
                }
        }
    }
}

// MARK: - Sheet

struct DiagnoseFailureSheet: View {
    let context: FailureContext
    let service: DiagnosisService

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @State private var session = DiagnosisSession()

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                systemImage: "sparkles",
                title: "Diagnose with AI",
                subtitle: "Ask Claude what went wrong, using your own Anthropic API key"
            )
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                content
            }
            .padding(20)
            Divider()
            footer
        }
        .frame(width: 620)
        .task { await session.prepare(context) }
        .onDisappear { session.cancel() }
    }

    @ViewBuilder
    private var content: some View {
        if case .finished(let diagnosis) = session.phase {
            textBox(diagnosis.text, identifier: "diagnosisResult", monospaced: false)
            if diagnosis.isTruncated {
                Text("The answer was cut off because it reached the length limit.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text(verbatim: diagnosis.usageSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("diagnosisUsage")
        } else if let report = session.report {
            if !service.hasKey { missingKeyCallout }
            Text("This is exactly what will be sent to Anthropic. Check it for anything private that wasn't hidden.")
                .font(.callout)
            textBox(DiagnosisAPI.preview(of: report), identifier: "diagnosisPreview", monospaced: true)
            if !report.unreadableFiles.isEmpty {
                SheetCallout(tint: .orange) {
                    Text("Berthly couldn't read \(report.unreadableFiles.joined(separator: ", ")), so values from there may not be hidden above.")
                        .font(.caption)
                }
            }
            if case .failed(let message) = session.phase {
                SheetStatusCallout(symbol: "xmark.circle.fill", tint: .red, title: "Diagnosis failed") {
                    SheetCalloutDetail(text: message, monospaced: false, selectable: true)
                        .accessibilityIdentifier("diagnosisError")
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private var missingKeyCallout: some View {
        SheetCallout(tint: .orange, padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Add an Anthropic API key to use this")
                    .font(.callout.weight(.semibold))
                Text("""
                    Create a key at platform.claude.com and save it in Settings → AI. Berthly keeps it in \
                    your Keychain, and Anthropic bills each diagnosis to your account.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Settings…") { openSettings() }
                    .controlSize(.small)
                    .accessibilityIdentifier("diagnosisOpenSettings")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func textBox(_ text: String, identifier: String, monospaced: Bool) -> some View {
        ScrollView {
            Text(verbatim: text)
                .font(monospaced ? .system(size: 11, design: .monospaced) : .callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .accessibilityIdentifier(identifier)
        }
        .frame(height: 280)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
    }

    private var footer: some View {
        HStack {
            Spacer()
            if case .finished(let diagnosis) = session.phase {
                Button("Copy") { copyToPasteboard(diagnosis.text) }
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            } else {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    session.send(using: service)
                } label: {
                    HStack(spacing: 6) {
                        if session.phase == .sending { ProgressView().controlSize(.small) }
                        Text(session.phase == .sending ? "Diagnosing…" : "Send to Anthropic")
                    }
                }
                // No Return shortcut: sending data off the Mac takes a deliberate click.
                .buttonStyle(.borderedProminent)
                .disabled(!service.hasKey || session.report == nil || session.phase == .sending)
                .accessibilityIdentifier("diagnosisSendButton")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}
