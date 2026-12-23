// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import Foundation
import Testing
@testable import Berthly

struct SecretMaskerTests {
    private let mask = SecretMasker.mask

    private func masked(_ text: String, _ known: [String: String] = [:]) -> String {
        SecretMasker(knownValues: known.map { .init(name: $0.key, value: $0.value) }).mask(text)
    }

    // MARK: Known values

    @Test func masksKnownValueWhereverItAppears() {
        #expect(masked("connecting as hunter22 (hunter22)", ["ANYTHING": "hunter22"]) == "connecting as \(mask) (\(mask))")
    }

    @Test func masksLongerValueBeforeItsPrefix() {
        #expect(masked("got abcd1234", ["A": "abcd", "B": "abcd1234"]) == "got \(mask)")
    }

    @Test func masksEncodedFormsOfKnownValue() {
        let value = #"p@ss/w"rd"#
        let known = ["DB": value]
        #expect(masked("host/?p=p%40ss%2Fw%22rd", known) == "host/?p=\(mask)")
        #expect(masked(#"{"x": "p@ss/w\"rd"}"#, known) == #"{"x": "\#(mask)"}"#)
        #expect(!masked("x \(Data(value.utf8).base64EncodedString()) y", known).contains("cEBz"))
    }

    @Test func masksEachLineOfAMultilineValue() {
        #expect(masked("read second-line", ["CERT": "first-line\nsecond-line\n"]) == "read \(mask)")
    }

    @Test func shortValuesAreMaskedOnlyUnderASensitiveName() {
        #expect(masked("listening on 80, step 1", ["PORT": "80", "DEBUG": "1"]) == "listening on 80, step 1")
        #expect(masked("pin 123 rejected, 91234 ok", ["DOOR_PIN": "123"]) == "pin \(mask) rejected, 91234 ok")
        #expect(masked("enabled: true", ["FEATURE": "true"]) == "enabled: true")
    }

    // MARK: Patterns

    @Test(arguments: [
        "ghp_abcdefghijklmnopqrstuvwxyz0123456789",
        "github_pat_11ABCDEFG0abcdefghijkl_mnop",
        "glpat-abcdefghij0123456789",
        "sk-ant-api03-abcdefghijklmnop",
        "AKIAIOSFODNN7EXAMPLE",
        "npm_abcdefghijklmnopqrstuvwxyz0123456789",
        "dckr_pat_abcdefghijklmnop0123",
        "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.c2lnbmF0dXJl"
    ])
    func masksWellKnownTokenFormats(token: String) {
        #expect(masked("#6 0.42 using \(token) now") == "#6 0.42 using \(mask) now")
    }

    @Test(arguments: [
        ("DB_PASSWORD=hunter2 next", "hunter2"),
        (#"{"clientSecret": "two words"}"#, "two words"),
        (#"{\"password\":\"escaped\"}"#, "escaped"),
        ("//registry.npmjs.org/:_authToken=abc-123", "abc-123"),
        ("api-key: abc123", "abc123"),
        ("mysql --password hunter2 db", "hunter2"),
        ("Authorization: Bearer abc.def", "abc.def"),
        ("authorization: Basic dXNlcjpwYXNz", "dXNlcjpwYXNz"),
        ("curl -u bob:hunter2 https://example.com", "hunter2"),
        ("https://bob:p@ss@example.com/x", "p@ss"),
        ("https://sometoken@github.com/a/b", "sometoken")
    ])
    func masksLabelledCredentials(line: String, secret: String) {
        let result = masked(line)
        #expect(!result.contains(secret), "\(result)")
        #expect(result.contains(mask))
    }

    @Test func masksWholePrivateKeyThroughBuildKitPrefixes() {
        let log = """
            #6 0.10 -----BEGIN OPENSSH PRIVATE KEY-----
            #6 0.10 b3BlbnNzaC1rZXk
            #6 0.10 -----END OPENSSH PRIVATE KEY-----
            #6 0.11 done
            """
        #expect(masked(log) == "#6 0.10 \(mask)\n#6 0.11 done")
    }

    @Test func masksKeyBodyWhoseBeginLineIsMissing() {
        let body = String(repeating: "Ab3/", count: 16)
        #expect(masked("#6 0.10 \(body)") == "#6 0.10 \(mask)")
    }

    @Test(arguments: [
        "#5 sha256:9f2c1a7e449f2c1a7e449f2c1a7e449f2c1a7e449f2c1a7e449f2c1a7e44abcd done",
        "commit 1953202aabbccddeeff00112233445566778899a",
        "container run --user 1000:1000 --publish 8080:80/tcp alpine:3.22",
        "npm error 404 Not Found - GET https://registry.npmjs.org/@scope%2fpkg",
        "GET http://registry:4873/@scope/pkg",
        "exec /usr/local/bin/node: no such file or directory",
        "401 Unauthorized: basic authentication required"
    ])
    func leavesDiagnosticTextReadable(line: String) {
        #expect(masked(line) == line)
    }

    @Test func maskingTwiceChangesNothing() {
        let once = masked("TOKEN=abc https://a:b@c.d/ x", ["K": "https"])
        #expect(masked(once, ["K": "https"]) == once)
    }

    @Test(.timeLimit(.minutes(1)))
    func longSingleLineDoesNotBacktrackForever() {
        let line = String(repeating: "abcDEF012_token", count: 2_000)
        #expect(!masked(line).isEmpty)
        #expect(!masked(String(repeating: "a", count: 30_000)).isEmpty)
    }
}
