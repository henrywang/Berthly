// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import Foundation

// MARK: - FailureContext

/// Everything Berthly knows about one failed build or run. Holds raw, unmasked values: only a
/// `FailureReport` made from it may be shown or sent.
nonisolated struct FailureContext: Sendable {
    nonisolated enum Operation: Sendable {
        case build(BuildOptions)
        case run(RunOptions)
    }

    let operation: Operation
    let exitCode: Int32?
    let message: String
    let logLines: [String]

    init(operation: Operation, error: any Error, logLines: [String]) {
        self.init(operation: operation, exitCode: (error as? ContainerCLIError)?.exitCode,
                  message: error.localizedDescription, logLines: logLines)
    }

    init(operation: Operation, exitCode: Int32?, message: String, logLines: [String]) {
        self.operation = operation
        self.message = message
        self.logLines = logLines
        // Builds run in-process, so a failed RUN step's code exists only in BuildKit's text.
        self.exitCode = exitCode ?? Self.exitCode(in: message) ?? logLines.reversed().lazy.compactMap(Self.exitCode(in:)).first
    }

    static func exitCode(in text: String) -> Int32? {
        guard let match = text.range(of: #"exit code:? \d+"#, options: .regularExpression) else { return nil }
        return Int32(text[match].drop { !$0.isNumber })
    }
}

// MARK: - FailureReport

/// The masked text of a failure: exactly what the preview shows and what is sent.
nonisolated struct FailureReport: Equatable, Sendable {
    static let maxLogLines = 200
    static let maxLineLength = 2_000

    let text: String
    /// Env and secret files that couldn't be read, so their values couldn't be matched literally.
    let unreadableFiles: [String]

    /// Reads the env and secret files the failed command used, so call it off the main actor.
    init(
        context: FailureContext,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: String = NSHomeDirectory(),
        readFile: (String) -> String? = Self.readSmallFile
    ) {
        let known = Self.knownValues(for: context.operation, environment: environment, readFile: readFile)
        unreadableFiles = known.unreadableFiles
        let masker = SecretMasker(knownValues: known.values)

        func clean(_ text: String) -> String {
            Self.abbreviateHome(in: masker.mask(text), homeDirectory: homeDirectory)
        }

        // Mask each word before quoting too: quoting rewrites a value that contains a "'".
        let command = clean(Self.commandWords(for: context.operation).map { Self.shellQuoted(masker.mask($0)) }.joined(separator: " "))

        var message = Self.lines(in: [context.message])
        var log = Self.lines(in: context.logLines)
        // An attached run reports the container's whole output as its error message.
        if message.count > 1 {
            log += message
            message = []
        }
        // Mask before taking the tail: cutting first could drop a key's BEGIN line and leave its body.
        let maskedLog = clean(log.joined(separator: "\n"))
            .components(separatedBy: "\n").suffix(Self.maxLogLines).map(Self.truncated)

        var sections = [
            "Command:\n\(command)",
            "Exit code: \(context.exitCode.map(String.init) ?? "not reported")"
        ]
        if let only = message.first {
            sections.append("Error:\n\(Self.truncated(clean(only)))")
        }
        sections.append(log.isEmpty
            ? "Log: (no output was captured)"
            : "Log (last \(maskedLog.count) lines):\n<log>\n\(maskedLog.joined(separator: "\n"))\n</log>")
        text = sections.joined(separator: "\n\n")
    }

    // MARK: Text

    private static func lines(in chunks: [String]) -> [String] {
        chunks.flatMap { $0.components(separatedBy: .newlines) }
            .map(ANSIEscape.strip)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private static func truncated(_ line: String) -> String {
        line.count > maxLineLength ? line.prefix(maxLineLength) + "…" : line
    }

    private static func abbreviateHome(in text: String, homeDirectory: String) -> String {
        guard homeDirectory.count > 1 else { return text }
        let pattern = NSRegularExpression.escapedPattern(for: homeDirectory) + "(?![A-Za-z0-9_.-])"
        return text.replacingOccurrences(of: pattern, with: "~", options: .regularExpression)
    }

    // MARK: Command

    /// The equivalent `container` CLI command. Env and build-arg values are always masked here,
    /// whatever they look like; their names stay because they matter to a diagnosis.
    static func commandWords(for operation: FailureContext.Operation) -> [String] {
        switch operation {
        case .build(let options): buildWords(for: options)
        case .run(let options): runWords(for: options)
        }
    }

    private static func maskedPairs(_ flag: String, _ pairs: [String: String]) -> [String] {
        pairs.sorted { $0.key < $1.key }.flatMap { [flag, "\($0.key)=\($0.value.isEmpty ? "" : SecretMasker.mask)"] }
    }

    private static func option(_ flag: String, _ value: String?) -> [String] {
        guard let value, !value.isEmpty else { return [] }
        return [flag, value]
    }

    private static func options(_ flag: String, _ values: [String]) -> [String] {
        values.flatMap { [flag, $0] }
    }

    private static func switches(_ flags: KeyValuePairs<String, Bool>) -> [String] {
        flags.filter(\.value).map(\.key)
    }

    private static func buildWords(for options: BuildOptions) -> [String] {
        var words = ["container", "build"]
        words += option("--tag", options.reference)
        words += option("--file", options.dockerfilePath)
        words += option("--platform", options.platform)
        words += maskedPairs("--build-arg", options.buildArgs)
        words += pairs("--label", options.labels)
        words += option("--target", options.target)
        words += option("--cpus", options.cpus.map(String.init))
        words += option("--memory", options.memory)
        words += Self.options("--secret", options.secrets)
        words += switches(["--no-cache": options.noCache, "--pull": options.pull, "--ssh": options.ssh])
        return words + [options.contextPath]
    }

    private static func pairs(_ flag: String, _ pairs: [String: String]) -> [String] {
        pairs.sorted { $0.key < $1.key }.flatMap { [flag, "\($0.key)=\($0.value)"] }
    }

    private static func runWords(for options: RunOptions) -> [String] {
        var words = ["container", options.start ? "run" : "create"]
        words += switches(["--detach": options.start && !options.attach, "--rm": options.remove])
        words += option("--name", options.name)
        words += option("--platform", options.platform)
        words += maskedPairs("--env", options.env)
        words += Self.options("--env-file", options.envFile)
        words += Self.options("--publish", options.ports)
        words += Self.options("--volume", options.volumes)
        words += Self.options("--mount", options.mounts)
        words += Self.options("--tmpfs", options.tmpfs)
        words += Self.options("--network", options.networks)
        words += pairs("--label", options.labels)
        words += option("--workdir", options.workdir)
        words += option("--user", options.user)
        words += option("--entrypoint", options.entrypoint)
        words += option("--cpus", options.cpus.map(String.init))
        words += option("--memory", options.memory)
        words += option("--shm-size", options.shmSize)
        words += Self.options("--ulimit", options.ulimits)
        words += Self.options("--cap-add", options.capAdd)
        words += Self.options("--cap-drop", options.capDrop)
        words += Self.options("--kernel-arg", options.kernelArgs)
        words += option("--cidfile", options.cidFile)
        if !options.noDns {
            words += Self.options("--dns", options.dns)
            words += option("--dns-domain", options.dnsDomain)
            words += Self.options("--dns-option", options.dnsOptions)
            words += Self.options("--dns-search", options.dnsSearch)
        }
        words += switches([
            "--no-dns": options.noDns, "--read-only": options.readOnly, "--init": options.initProcess,
            "--rosetta": options.rosetta, "--ssh": options.ssh, "--interactive": options.interactive,
            "--tty": options.tty, "--virtualization": options.virtualization
        ])
        words += option("--scheme", options.insecureRegistry ? "http" : nil)
        return words + [options.reference] + options.command
    }

    private static func shellQuoted(_ word: String) -> String {
        let isPlain = !word.isEmpty && word.allSatisfy { $0.isLetter || $0.isNumber || "-_./:=,@%+•".contains($0) }
        return isPlain ? word : "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    // MARK: Known secrets

    private static func knownValues(
        for operation: FailureContext.Operation,
        environment: [String: String],
        readFile: (String) -> String?
    ) -> (values: [SecretMasker.KnownValue], unreadableFiles: [String]) {
        var values: [SecretMasker.KnownValue] = []
        var unreadable: [String] = []
        switch operation {
        case .build(let options):
            values = options.buildArgs.map { .init(name: $0.key, value: $0.value) }
            for secret in options.secrets {
                let fields = secret.split(separator: ",", maxSplits: 1).map(String.init)
                let id = fields.first.map { String($0.dropFirst("id=".count)) } ?? ""
                if fields.count > 1, fields[1].hasPrefix("src=") {
                    let path = String(fields[1].dropFirst("src=".count))
                    if let contents = readFile(path) {
                        // Named "secret" so that even a very short value counts as sensitive.
                        values.append(.init(name: "secret", value: contents))
                        values += envPairs(in: contents, environment: [:]).map { .init(name: "secret", value: $0.value) }
                    } else {
                        unreadable.append(path)
                    }
                } else {
                    let name = fields.count > 1 && fields[1].hasPrefix("env=") ? String(fields[1].dropFirst("env=".count)) : id
                    if let value = environment[name] { values.append(.init(name: "secret", value: value)) }
                }
            }
        case .run(let options):
            values = options.env.map { .init(name: $0.key, value: $0.value) }
            for path in options.envFile {
                if let contents = readFile(path) {
                    values += envPairs(in: contents, environment: environment)
                } else {
                    unreadable.append(path)
                }
            }
        }
        return (values, unreadable)
    }

    static func envPairs(in contents: String, environment: [String: String]) -> [SecretMasker.KnownValue] {
        contents.components(separatedBy: .newlines).flatMap { rawLine -> [SecretMasker.KnownValue] in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return [] }
            guard let separator = line.firstIndex(of: "=") else {
                // A bare name inherits its value from the host environment.
                return environment[line].map { [.init(name: line, value: $0)] } ?? []
            }
            let name = String(line[..<separator])
            let value = String(line[line.index(after: separator)...])
            // The runtime may or may not strip the quotes, so match the value both ways.
            return [value, value.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))]
                .map { .init(name: name, value: $0) }
        }
    }

    static func readSmallFile(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: (path as NSString).expandingTildeInPath) else { return nil }
        defer { try? handle.close() }
        // Past the limit the file counts as unreadable: masking half of it would look complete.
        let limit = 256 * 1_024
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
