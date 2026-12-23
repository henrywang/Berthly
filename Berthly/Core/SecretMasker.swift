// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import Foundation

/// Replaces secrets with `mask` before a failure report can leave the Mac.
///
/// Two layers: every value the user gave us (env, build args, secret files) is matched literally,
/// then patterns catch credentials we were never told about, such as a token echoed by `npm`.
nonisolated struct SecretMasker {
    static let mask = "••••••"

    nonisolated struct KnownValue: Equatable, Sendable {
        let name: String
        let value: String
    }

    private let literals: [String]
    private let shortLiterals: [NSRegularExpression]

    init(knownValues: [KnownValue] = []) {
        var literals = Set<String>()
        var short = Set<String>()
        for known in knownValues {
            let whole = known.value.trimmingCharacters(in: .whitespacesAndNewlines)
            // Logs arrive line by line, so a multi-line secret never appears whole.
            let lines = whole.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            for piece in [whole] + lines where !piece.isEmpty {
                if piece.count >= Self.minimumLiteralLength, !Self.harmlessWords.contains(piece.lowercased()) {
                    literals.formUnion(Self.encodedForms(of: piece))
                } else if Self.isSensitive(name: known.name) {
                    short.insert(piece)
                }
            }
        }
        // Longest first, or a value that is a prefix of another leaves the longer one's tail behind.
        self.literals = literals.sorted { ($0.count, $0) > ($1.count, $1) }
        shortLiterals = short.sorted().compactMap {
            try? NSRegularExpression(pattern: "(?<![A-Za-z0-9])\(NSRegularExpression.escapedPattern(for: $0))(?![A-Za-z0-9])")
        }
    }

    func mask(_ text: String) -> String {
        var result = text
        for literal in literals {
            result = result.replacingOccurrences(of: literal, with: Self.mask)
        }
        for regex in shortLiterals {
            result = Self.replace(regex, in: result, template: Self.mask)
        }
        for rule in Self.rules {
            result = Self.replace(rule.regex, in: result, template: rule.template)
        }
        return result
    }

    // MARK: - Known values

    /// Shorter values ("1", "80") occur all over a log; masking them everywhere would make it
    /// unreadable, so they are masked only when their name marks them as sensitive.
    private static let minimumLiteralLength = 4
    private static let harmlessWords: Set<String> = ["true", "false", "null", "none"]

    private static func encodedForms(of value: String) -> Set<String> {
        var forms: Set<String> = [value]
        forms.insert(value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))
        if let encoded = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { forms.insert(encoded) }
        if let encoded = value.addingPercentEncoding(withAllowedCharacters: unreservedCharacters) { forms.insert(encoded) }
        if value.count >= 8 { forms.insert(Data(value.utf8).base64EncodedString()) }
        return forms
    }

    private static let unreservedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func isSensitive(name: String) -> Bool {
        sensitiveNameRegex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    // MARK: - Patterns

    private nonisolated struct Rule {
        let regex: NSRegularExpression
        let template: String

        init(_ pattern: String, _ template: String) {
            // Patterns are constants exercised by `SecretMaskerTests`, so this can't fire at runtime.
            // swiftlint:disable:next force_try
            regex = try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
            self.template = template
        }
    }

    private static let sensitiveWords =
        "passwd|password|passphrase|passcode|secret|token|credential|api[_-]?key|access[_-]?key|private[_-]?key"
        + "|signing[_-]?key|encryption[_-]?key|[_-]pwd|[_-]pass|[_-]pin|_auth\\b"

    // swiftlint:disable:next force_try
    private static let sensitiveNameRegex = try! NSRegularExpression(
        pattern: "(?i)\(sensitiveWords)|^(?:pin|pwd|pass|auth)$"
    )

    /// The `{0,64}` bounds keep a minified-JavaScript line from causing quadratic backtracking.
    private static let sensitiveName = "[A-Za-z0-9_.-]{0,64}(?:\(sensitiveWords))[A-Za-z0-9_.-]{0,64}"
    private static let assignedValue = #"(?:\\?"[^"\n]*"|\\?'[^'\n]*'|\S+)"#

    private static let rules: [Rule] = [
        // BuildKit prefixes every line ("#6 0.12 "), so match between the markers, not line shapes.
        Rule(#"-----BEGIN [A-Z ]*PRIVATE KEY[A-Z ]*-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY[A-Z ]*-----"#, mask),
        // Greedy to the last "@" before the path: a password may itself contain an unescaped "@".
        Rule(#"([A-Za-z][A-Za-z0-9+.-]{0,20}://)[^\s/]+@"#, "$1\(mask)@"),
        Rule(#"(?i)(authorization\\?["']?\s*[:=]\s*\\?["']?)(?:(?:bearer|basic|token|digest)\s+)?[^\s"'\\]+"#, "$1\(mask)"),
        Rule(#"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]{16,}"#, "$1 \(mask)"),
        Rule(#"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]*)?"#, mask),
        Rule(#"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}"#
             + #"|sk-[A-Za-z0-9_-]{16,}|[sr]k_(?:live|test)_[A-Za-z0-9]{16,}|xox[abeoprs]-[A-Za-z0-9-]{10,}"#
             + #"|(?:AKIA|ASIA)[0-9A-Z]{16}|AIza[A-Za-z0-9_-]{30,}|npm_[A-Za-z0-9]{30,}"#
             + #"|dckr_(?:pat|oat)_[A-Za-z0-9_-]{16,}|hf_[A-Za-z0-9]{20,}|pypi-[A-Za-z0-9_-]{20,})"#, mask),
        Rule("(?i)(\(sensitiveName)\\\\?[\"']?\\s*[:=]\\s*)\(assignedValue)", "$1\(mask)"),
        // `--secret id=…` is our own build flag naming a secret's source, not its value.
        Rule("(?i)(?<!\\S)(--?\(sensitiveName)\\s+)(?!id=)\(assignedValue)", "$1\(mask)"),
        // curl-style `-u user:password`; a numeric `--user 1000:1000` is a uid/gid.
        Rule(#"(?<!\S)((?:-u|--user)[\s=]+)(?!\d+:\d+(?!\S))[^\s:]+:\S+"#, "$1\(mask)"),
        // Unlabelled base64 (a PEM body whose BEGIN line scrolled away). Requiring mixed case and
        // a digit leaves hex digests and git SHAs readable; the lookbehind tries each run once.
        Rule(#"(?<![A-Za-z0-9+/])(?=[A-Za-z+/]*[0-9])(?=[a-z0-9+/]*[A-Z])(?=[A-Z0-9+/]*[a-z])[A-Za-z0-9+/]{60,}={0,2}"#, mask)
    ]

    private static func replace(_ regex: NSRegularExpression, in text: String, template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}
