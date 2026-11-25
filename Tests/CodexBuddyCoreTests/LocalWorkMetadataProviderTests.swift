import XCTest
@testable import CodexBuddyCore

final class LocalWorkMetadataProviderTests: XCTestCase {
    func testDecodesJiraResponse() async throws {
        let reference = try WorkReference.parse("https://jira.example/browse/IOS-12", kind: .jira)
        let provider = LocalWorkMetadataProvider(runner: { name, args, _ in
            XCTAssertEqual(name, "twg")
            XCTAssertTrue(args.contains("jira.example"))
            XCTAssertTrue(args.contains("none"))
            return Data(#"{"data":[{"key":"IOS-12","summary":"Fix issue","status":{"name":"In Progress","statusCategory":{"key":"indeterminate"}},"assignee":{"displayName":"Erfan"}}]}"#.utf8)
        })
        let metadata = try await provider.metadata(for: reference)
        XCTAssertEqual(metadata.title, "Fix issue")
        XCTAssertEqual(metadata.status, "In Progress")
        XCTAssertEqual(metadata.statusCategory, "indeterminate")
        XCTAssertEqual(metadata.assignee, "Erfan")
    }

    func testDecodesPullRequestAndFindsJiraEvidence() async throws {
        let reference = try WorkReference.parse("https://github.com/owner/repo/pull/12", kind: .pullRequest)
        let provider = LocalWorkMetadataProvider(jiraSite: "jira.example", runner: { name, _, _ in
            XCTAssertEqual(name, "gh")
            return Data(##"{"title":"Fix IOS-10","state":"OPEN","isDraft":true,"body":"# Jira\nIOS-11","headRefName":"feature/IOS-12","url":"https://github.com/owner/repo/pull/12","number":12}"##.utf8)
        })
        let metadata = try await provider.metadata(for: reference)
        XCTAssertEqual(metadata.status, "Draft")
        XCTAssertEqual(metadata.statusCategory, "draft")
        XCTAssertEqual(metadata.jiraReferences.map(\.key), ["IOS-11", "IOS-10", "IOS-12"])
        XCTAssertEqual(metadata.jiraCandidates.map(\.confidence), [.high, .low, .low])
    }

    func testRejectsMismatchedJiraKey() async throws {
        let reference = try WorkReference.parse("https://jira.example/browse/IOS-12", kind: .jira)
        let provider = LocalWorkMetadataProvider(runner: { _, _, _ in Data(#"{"data":[{"key":"IOS-13","summary":"Wrong issue","status":{"name":"Open"}}]}"#.utf8) })
        do { _ = try await provider.metadata(for: reference); XCTFail("Expected an invalid response") }
        catch LocalWorkMetadataProvider.ProviderError.invalidResponse {}
    }

    func testRejectsInvalidAndMismatchedResponses() async throws {
        let reference = try WorkReference.parse("https://github.com/owner/repo/pull/12", kind: .pullRequest)
        let provider = LocalWorkMetadataProvider(runner: { _, _, _ in Data(#"{"title":"x","state":"OPEN","isDraft":false,"body":"","headRefName":"main","url":"https://github.com/owner/repo/pull/13"}"#.utf8) })
        do { _ = try await provider.metadata(for: reference); XCTFail("Expected an invalid response") }
        catch LocalWorkMetadataProvider.ProviderError.invalidResponse {}
    }

    func testLocalRunnerReportsMissingExecutableAndNonzeroExit() async throws {
        do { _ = try await LocalWorkMetadataProvider.run("codex-buddy-missing-cli-test", [], 1); XCTFail("Expected missing executable") }
        catch LocalWorkMetadataProvider.ProviderError.executableMissing {}
        do { _ = try await LocalWorkMetadataProvider.run("false", [], 1); XCTFail("Expected command failure") }
        catch LocalWorkMetadataProvider.ProviderError.commandFailed {}
    }

    func testLocalRunnerTimesOut() async throws {
        do { _ = try await LocalWorkMetadataProvider.run("sleep", ["10"], 0.1); XCTFail("Expected timeout") }
        catch LocalWorkMetadataProvider.ProviderError.timedOut {}
    }

    func testLocalRunnerReceivesEmptyStandardInput() async throws {
        let output = try await LocalWorkMetadataProvider.run("cat", [], 1)
        XCTAssertTrue(output.isEmpty)
    }

    func testCancellingRunnerStopsTheProcess() async throws {
        let task = Task { try await LocalWorkMetadataProvider.run("sleep", ["10"], 15) }
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
    }

    func testRunnerFailureIsPropagated() async throws {
        let reference = try WorkReference.parse("https://jira.example/browse/IOS-12", kind: .jira)
        let provider = LocalWorkMetadataProvider(runner: { _, _, _ in throw LocalWorkMetadataProvider.ProviderError.timedOut })
        do { _ = try await provider.metadata(for: reference); XCTFail("Expected timeout") }
        catch LocalWorkMetadataProvider.ProviderError.timedOut {}
    }
}
