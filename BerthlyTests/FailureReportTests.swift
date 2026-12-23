// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import Foundation
import Testing
@testable import Berthly

struct FailureReportTests {
    private let mask = SecretMasker.mask

    private func report(
        _ operation: FailureContext.Operation,
        exitCode: Int32? = nil,
        message: String = "failed",
        log: [String] = [],
        environment: [String: String] = [:],
        files: [String: String] = [:]
    ) -> FailureReport {
        FailureReport(
            context: FailureContext(operation: operation, exitCode: exitCode, message: message, logLines: log),
            environment: environment, homeDirectory: "/Users/bo", readFile: { files[$0] }
        )
    }

    private var build: BuildOptions { BuildOptions(reference: "local/web:1", contextPath: "/Users/bo/web") }

    @Test func buildReportHasMaskedCommandExitCodeAndLog() {
        var options = build
        options.buildArgs = ["REGION": "eu-west", "EMPTY": ""]
        options.noCache = true
        let text = report(.build(options), message: "RUN npm ci failed: exit code: 137", log: ["region is eu-west"]).text
        #expect(text == """
            Command:
            container build --tag local/web:1 --build-arg EMPTY= --build-arg REGION=\(mask) --no-cache ~/web

            Exit code: 137

            Error:
            RUN npm ci failed: exit code: 137

            Log (last 1 lines):
            <log>
            region is \(mask)
            </log>
            """)
    }

    @Test func runReportMasksEnvEverywhereButKeepsNames() {
        let options = RunOptions(reference: "alpine", command: ["sh", "-c", "echo it's s3cr3t-value"],
                                 env: ["API_TOKEN": "s3cr3t-value", "QUOTED": "it's"], attach: true)
        let text = report(.run(options), exitCode: 2, message: "bad s3cr3t-value").text
        #expect(text.contains("container run --env API_TOKEN=\(mask) --env QUOTED=\(mask) alpine sh -c"))
        #expect(text.contains("Exit code: 2"))
        #expect(!text.contains("s3cr3t"))
        #expect(!text.contains("it's"))
    }

    @Test func createIsReportedAsCreate() {
        let text = report(.run(RunOptions(reference: "alpine", start: false))).text
        #expect(text.hasPrefix("Command:\ncontainer create alpine\n"))
        #expect(text.contains("Exit code: not reported"))
        #expect(text.contains("no output was captured"))
    }

    @Test func attachedRunOutputIsTreatedAsLog() {
        let output = (1...300).map { "line \($0)" }.joined(separator: "\n")
        let text = report(.run(RunOptions(reference: "alpine")), exitCode: 1, message: output, log: ["Unpacking image"]).text
        #expect(!text.contains("Error:"))
        #expect(text.contains("Log (last 200 lines):\n<log>\nline 101\n"))
        #expect(text.contains("line 300\n</log>"))
        #expect(!text.contains("line 100\n"))
    }

    @Test func secretCutOffByTheTailIsStillMasked() {
        let key = ["-----BEGIN PRIVATE KEY-----"] + (1...250).map { "body\($0)" } + ["-----END PRIVATE KEY-----", "after"]
        let text = report(.build(build), log: key).text
        #expect(!text.contains("body"))
        #expect(text.contains("after"))
    }

    @Test func colorCodesCannotSplitASecret() {
        let options = RunOptions(reference: "alpine", env: ["K": "topsecret"])
        #expect(!report(.run(options), log: ["top\u{1B}[31msecret"]).text.contains("secret"))
    }

    @Test func veryLongLinesAreCut() {
        let text = report(.build(build), log: [String(repeating: "x ", count: 5_000)]).text
        #expect(text.count < 3_000)
    }

    @Test func valuesFromSecretAndEnvFilesAreMasked() {
        var options = build
        options.secrets = ["id=npm,src=/s/npmrc", "id=gh,env=GH", "id=PLAIN", "id=lost,src=/s/lost"]
        let built = report(.build(options), log: ["one filevalue", "two envvalue", "three plainvalue"],
                           environment: ["GH": "envvalue", "PLAIN": "plainvalue"], files: ["/s/npmrc": "registry=filevalue\n"])
        #expect(built.text.contains("one \(mask)\ntwo \(mask)\nthree \(mask)"))
        #expect(built.text.contains("id=npm,src=/s/npmrc"))
        #expect(built.unreadableFiles == ["/s/lost"])

        let run = report(.run(RunOptions(reference: "alpine", envFile: ["/e/.env"])), log: ["got quoted-value and hostvalue"],
                         environment: ["INHERITED": "hostvalue"],
                         files: ["/e/.env": "# comment\nA=\"quoted-value\"\nINHERITED\n"])
        #expect(run.text.contains("got \(mask) and \(mask)"))
        #expect(run.unreadableFiles.isEmpty)
    }

    @Test func exitCodeComesFromCLIErrorThenMessageThenLog() {
        let error = ContainerCLIError(exitCode: 3, message: "exit code: 9")
        #expect(FailureContext(operation: .build(build), error: error, logLines: []).exitCode == 3)
        #expect(FailureContext(operation: .build(build), exitCode: nil, message: "x", logLines: ["exit code: 1", "exit code: 2"]).exitCode == 2)
        #expect(FailureContext(operation: .build(build), exitCode: nil, message: "x", logLines: ["y"]).exitCode == nil)
    }

    @Test func oversizedFileCountsAsUnreadable() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("A=b".utf8).write(to: url)
        #expect(FailureReport.readSmallFile(url.path) == "A=b")
        try Data(count: 300 * 1_024).write(to: url)
        #expect(FailureReport.readSmallFile(url.path) == nil)
        #expect(FailureReport.readSmallFile("/nonexistent/file") == nil)
    }
}
