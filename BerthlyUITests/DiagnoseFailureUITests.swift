// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import XCTest

/// "Diagnose with AI" (#168). Mock mode uses an in-memory key and a canned answer: no test
/// reads the Keychain or contacts Anthropic.
final class DiagnoseFailureUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(key: String?) -> XCUIApplication {
        let app = XCUIApplication.berthly()
        app.launchEnvironment["UITEST_USE_MOCK_SERVICE"] = "1"
        app.launchEnvironment["UITEST_MOCK_FAILURES"] = "1"
        app.launchEnvironment["UITEST_MOCK_PROGRESS_STAGE_MS"] = "10"
        app.launchEnvironment["UITEST_ANTHROPIC_KEY"] = key
        app.launch()
        return app
    }

    /// A SwiftUI `Text` reports its string as the accessibility value on macOS.
    @MainActor
    private func text(of element: XCUIElement) -> String {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        return (element.value as? String) ?? element.label
    }

    @MainActor
    func testFailedRunPreviewsMaskedReportThenShowsDiagnosis() throws {
        let app = launch(key: "mock-key")
        let runButton = app.buttons["runToolbarButton"]
        XCTAssertTrue(runButton.waitForExistence(timeout: 10))
        runButton.click()
        app.buttons["Run Container"].click()
        let imageField = app.windows.textFields["runImageField"]
        XCTAssertTrue(imageField.waitForExistence(timeout: 5))
        imageField.click()
        imageField.typeText("local/web:1.4")
        // Return, not a click: on CI this footer button's click fell back to a stale center point.
        app.typeKey(.return, modifierFlags: [])

        let diagnose = app.buttons["diagnoseButton"]
        XCTAssertTrue(diagnose.waitForExistence(timeout: 5))
        diagnose.click()

        let preview = text(of: app.staticTexts["diagnosisPreview"])
        XCTAssertTrue(preview.contains("Exit code: 127"), preview)
        XCTAssertTrue(preview.contains("API_TOKEN=••••••"), preview)
        XCTAssertFalse(preview.contains("mock-token"), preview)
        XCTAssertFalse(app.staticTexts["diagnosisResult"].exists)

        app.buttons["diagnosisSendButton"].click()
        XCTAssertTrue(text(of: app.staticTexts["diagnosisResult"]).contains("Mock diagnosis"))
        XCTAssertTrue(text(of: app.staticTexts["diagnosisUsage"]).contains("$0.0060"))
    }

    @MainActor
    func testFailedBuildWithoutKeyExplainsWhatIsNeeded() throws {
        let app = launch(key: nil)
        let buildButton = app.buttons["Build"]
        XCTAssertTrue(buildButton.waitForExistence(timeout: 10))
        buildButton.click()
        let tagField = app.textFields["buildTagField"]
        XCTAssertTrue(tagField.waitForExistence(timeout: 5))
        tagField.click()
        tagField.typeText("local/fail:1")
        let contextField = app.textFields["buildContextField"]
        contextField.click()
        contextField.typeText("/tmp")
        app.buttons["buildSubmitButton"].click()

        let diagnose = app.buttons["diagnoseButton"]
        XCTAssertTrue(diagnose.waitForExistence(timeout: 5))
        diagnose.click()

        let preview = text(of: app.staticTexts["diagnosisPreview"])
        XCTAssertTrue(preview.contains("https://••••••@registry.example.com"), preview)
        XCTAssertFalse(preview.contains("mock-password"), preview)
        XCTAssertTrue(app.buttons["diagnosisOpenSettings"].exists)
        XCTAssertFalse(app.buttons["diagnosisSendButton"].isEnabled)
    }
}
