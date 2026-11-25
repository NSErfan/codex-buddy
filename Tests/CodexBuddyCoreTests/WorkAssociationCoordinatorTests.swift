import Foundation
import Testing
@testable import CodexBuddyCore

struct WorkAssociationCoordinatorTests {
    @Test func attachmentSurvivesOverrideEditAndFailedLookup() async throws {
        let attached = try pr(1)
        let conflicting = try pr(2)
        let ticket = try jira(1)
        let source = ChangingAttachmentSource(references: [attached])
        let provider = MetadataProvider()
        try await withCoordinator(provider: provider, source: source) { coordinator in
            let chat = context(title: conflicting.url)
            let original = try await resolve(coordinator, chat)
            #expect(original.pullRequests.map(\.reference) == [attached])
            await source.fail()
            let choice = WorkAssociation.Overrides(jira: .init(mode: .manual, reference: ticket))
            _ = try await coordinator.setOverrides(choice, context: chat)
            let updated = try await completed(coordinator, chat.thread.id)
            #expect(updated.jira.map(\.reference) == [ticket])
            #expect(updated.pullRequests.map(\.reference) == [attached])
            #expect(updated.error != nil)
        }
    }

    @Test func forcedRefreshDuringActiveLookupRunsAgain() async throws {
        let reference = try pr(1)
        let provider = MetadataProvider(blocked: true)
        try await withCoordinator(provider: provider) { coordinator in
            let chat = context(title: reference.url)
            _ = try await coordinator.associations(for: [chat])
            try await waitUntil { await provider.count(for: reference) == 1 }
            _ = try await coordinator.associations(for: [chat], refresh: true)
            await provider.release()
            _ = try await completed(coordinator, chat.thread.id)
            #expect(await provider.count(for: reference) == 2)
        }
    }

    @Test func deletionRejectsLateOverridesAndIgnoresLateAttachments() async throws {
        let reference = try pr(1)
        let source = ChangingAttachmentSource(references: [reference])
        let provider = MetadataProvider()
        let directory = try temporaryDirectory()
        let coordinator = try WorkAssociationCoordinator(directory: directory, source: source, provider: provider)
        let chat = context()
        let beforeDeletion = try await resolve(coordinator, chat)
        #expect(beforeDeletion.pullRequests.map(\.reference) == [reference])
        await source.blockNext()
        _ = try await coordinator.associations(for: [chat], refresh: true)
        try await waitUntil { await source.started }
        try await coordinator.remove(threadID: chat.thread.id)
        let choice = WorkAssociation.Overrides(pullRequest: .init(mode: .manual, reference: reference))
        await #expect(throws: (any Error).self) { try await coordinator.setOverrides(choice, context: chat) }
        await source.release()
        try await waitUntil { !(try await coordinator.cached(for: chat.thread.id)).loading }
        let removed = try await coordinator.cached(for: chat.thread.id)
        #expect(removed.checkedAt == nil)
        #expect(removed.overrides == .init())
        await coordinator.shutdown()

        await source.fail()
        let reopened = try WorkAssociationCoordinator(directory: directory, source: source, provider: provider)
        let afterReopen = try await resolve(reopened, chat)
        #expect(afterReopen.pullRequests.isEmpty)
        await reopened.shutdown()
        try FileManager.default.removeItem(at: directory)
    }

    @Test func incidentalPullRequestMentionRemainsSuggestion() async throws {
        let reference = try pr(1)
        let provider = MetadataProvider()
        try await withCoordinator(provider: provider) { coordinator in
            let association = try await resolve(coordinator, context(messages: ["For context, see \(reference.url)"]))
            #expect(association.pullRequests.isEmpty)
            #expect(association.suggestions.map(\.reference) == [reference])
            #expect(await provider.count(for: reference) == 0)
        }
    }

    @Test func attachmentsBeatConflictingMentionsAndLinkedTicketIsSelected() async throws {
        let attached = try pr(1)
        let mentioned = try pr(2)
        let ticket = try jira(1)
        let provider = MetadataProvider(values: [attached: makeMetadata(attached, candidates: [candidate(ticket, .high)])])
        try await withCoordinator(provider: provider, source: AttachmentSource(references: [attached])) { coordinator in
            let context = context(title: "Investigate", messages: [mentioned.url])
            let association = try await resolve(coordinator, context)
            #expect(association.pullRequests.map(\.reference) == [attached])
            #expect(association.jira.map(\.reference) == [ticket])
            #expect(association.suggestions.map(\.reference).contains(mentioned))
        }
    }

    @Test func titleTicketWinsOverLinkedTicket() async throws {
        let pullRequest = try pr(1)
        let titleTicket = try jira(1)
        let linkedTicket = try jira(2)
        let provider = MetadataProvider(values: [pullRequest: makeMetadata(pullRequest, candidates: [candidate(linkedTicket, .high)])])
        try await withCoordinator(provider: provider, source: AttachmentSource(references: [pullRequest])) { coordinator in
            let association = try await resolve(coordinator, context(title: "Fix \(titleTicket.url)"))
            #expect(association.jira.map(\.reference) == [titleTicket])
            #expect(association.suggestions.map(\.reference).contains(linkedTicket))
        }
    }

    @Test func ambiguousAndLowConfidenceTicketsRemainSuggestions() async throws {
        let pullRequest = try pr(1)
        let tickets = try [jira(1), jira(2), jira(3)]
        let candidates = [candidate(tickets[0], .high), candidate(tickets[1], .high), candidate(tickets[2], .low)]
        let provider = MetadataProvider(values: [pullRequest: makeMetadata(pullRequest, candidates: candidates)])
        try await withCoordinator(provider: provider, source: AttachmentSource(references: [pullRequest])) { coordinator in
            let association = try await resolve(coordinator, context())
            #expect(association.jira.isEmpty)
            #expect(Set(association.suggestions.map(\.reference)) == Set(tickets))
        }

        let lowProvider = MetadataProvider(values: [pullRequest: makeMetadata(pullRequest, candidates: [candidate(tickets[2], .low)])])
        try await withCoordinator(provider: lowProvider, source: AttachmentSource(references: [pullRequest])) { coordinator in
            let association = try await resolve(coordinator, context())
            #expect(association.jira.isEmpty)
            #expect(association.suggestions.map(\.reference) == [tickets[2]])
        }
    }

    @Test func noneSuppressesDetectionAndManualChoicePersistsUntilReset() async throws {
        let manualTicket = try jira(1)
        let titleTicket = try jira(2)
        let manualPR = try pr(1)
        let provider = MetadataProvider()
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let context = context(title: "Fix \(titleTicket.url)")
        let coordinator = try WorkAssociationCoordinator(directory: directory, provider: provider)
        let none = WorkAssociation.Overrides(jira: .init(mode: .none), pullRequest: .init(mode: .none))
        _ = try await coordinator.setOverrides(none, context: context)
        let suppressed = try await completed(coordinator, context.thread.id)
        #expect(suppressed.jira.isEmpty)
        #expect(suppressed.suggestions.isEmpty)
        let manual = WorkAssociation.Overrides(jira: .init(mode: .manual, reference: manualTicket), pullRequest: .init(mode: .manual, reference: manualPR))
        _ = try await coordinator.setOverrides(manual, context: context)
        _ = try await completed(coordinator, context.thread.id)
        await coordinator.shutdown()

        let reopened = try WorkAssociationCoordinator(directory: directory, provider: provider)
        let saved = try await reopened.cached(for: context.thread.id)
        #expect(saved.overrides == manual)
        #expect(saved.jira.map(\.reference) == [manualTicket])
        #expect(saved.pullRequests.map(\.reference) == [manualPR])
        _ = try await reopened.setOverrides(.init(), context: context)
        let automatic = try await completed(reopened, context.thread.id)
        #expect(automatic.overrides == .init())
        #expect(automatic.jira.map(\.reference) == [titleTicket])
        await reopened.shutdown()
    }

    @Test func failedRefreshKeepsStaleMetadataAndAppliesBackoff() async throws {
        let reference = try pr(1)
        let provider = MetadataProvider(values: [reference: makeMetadata(reference, title: "Original", fetchedAt: .distantPast)])
        try await withCoordinator(provider: provider) { coordinator in
            let first = context(title: reference.url)
            #expect(try await resolve(coordinator, first).pullRequests.first?.metadata?.title == "Original")
            await provider.fail()
            _ = try await coordinator.associations(for: [first], refresh: true)
            let failed = try await completed(coordinator, first.thread.id)
            #expect(failed.pullRequests.first?.metadata?.title == "Original")
            #expect(failed.pullRequests.first?.error != nil)
            let changed = context(title: "Updated \(reference.url)")
            _ = try await coordinator.associations(for: [changed])
            let retried = try await completed(coordinator, changed.thread.id)
            #expect(retried.pullRequests.first?.metadata?.title == "Original")
            #expect(await provider.count(for: reference) == 2)
        }
    }

    @Test func concurrentLookupsForSameURLAreDeduplicated() async throws {
        let reference = try pr(1)
        let provider = MetadataProvider(blocked: true)
        try await withCoordinator(provider: provider) { coordinator in
            let first = context(id: "one", title: reference.url)
            let second = context(id: "two", title: reference.url)
            _ = try await coordinator.associations(for: [first, second])
            try await waitUntil { await provider.count(for: reference) == 1 }
            await provider.release()
            _ = try await completed(coordinator, first.thread.id)
            _ = try await completed(coordinator, second.thread.id)
            #expect(await provider.count(for: reference) == 1)
        }
    }

    @Test func lateLookupCannotOverwriteOverrideOrResurrectDeletedChat() async throws {
        let reference = try pr(1)
        let provider = MetadataProvider(blocked: true)
        try await withCoordinator(provider: provider) { coordinator in
            let changed = context(id: "changed", title: reference.url)
            let deleted = context(id: "deleted", title: reference.url)
            _ = try await coordinator.associations(for: [changed, deleted])
            try await waitUntil { await provider.count(for: reference) == 1 }
            let none = WorkAssociation.Overrides(pullRequest: .init(mode: .none))
            _ = try await coordinator.setOverrides(none, context: changed)
            try await coordinator.remove(threadID: deleted.thread.id)
            await provider.release()
            let selected = try await completed(coordinator, changed.thread.id)
            try await waitUntil { !(try await coordinator.cached(for: deleted.thread.id)).loading }
            let removed = try await coordinator.cached(for: deleted.thread.id)
            #expect(selected.overrides == none)
            #expect(selected.pullRequests.isEmpty)
            #expect(removed.checkedAt == nil)
            #expect(removed.pullRequests.isEmpty)
        }
    }

    @Test func invalidManualReferencesAreRejectedWithoutChangingStoredSelection() async throws {
        let provider = MetadataProvider()
        try await withCoordinator(provider: provider) { coordinator in
            let context = context()
            let invalid = WorkReference(kind: .jira, url: "https://jira.example/browse/IOS-1", key: "IOS-2")
            let selection = WorkAssociation.Overrides(jira: .init(mode: .manual, reference: invalid))
            await #expect(throws: (any Error).self) { try await coordinator.setOverrides(selection, context: context) }
            let missing = WorkAssociation.Overrides(pullRequest: .init(mode: .manual))
            await #expect(throws: (any Error).self) { try await coordinator.setOverrides(missing, context: context) }
            let saved = try await coordinator.cached(for: context.thread.id)
            #expect(saved.overrides == .init())
        }
    }
}

private actor MetadataProvider: WorkMetadataProviding {
    private let values: [WorkReference: WorkMetadata]
    private var calls: [WorkReference: Int] = [:]
    private var shouldFail = false
    private var blocked: Bool
    private var continuations: [CheckedContinuation<Void, Never>] = []

    init(values: [WorkReference: WorkMetadata] = [:], blocked: Bool = false) {
        self.values = values
        self.blocked = blocked
    }

    func metadata(for reference: WorkReference) async throws -> WorkMetadata {
        calls[reference, default: 0] += 1
        if blocked { await withCheckedContinuation { continuations.append($0) } }
        if shouldFail { throw TestFailure.metadataUnavailable }
        return values[reference] ?? makeMetadata(reference)
    }

    func count(for reference: WorkReference) -> Int { calls[reference, default: 0] }
    func fail() { shouldFail = true }
    func release() {
        blocked = false
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }
}

private struct AttachmentSource: ThreadWorkSource {
    let references: [WorkReference]
    func attachedPullRequests(for threadID: String) async throws -> [WorkReference] { references }
}

private actor ChangingAttachmentSource: ThreadWorkSource {
    private let references: [WorkReference]
    private var shouldFail = false
    private var blocked: Bool
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var started = false

    init(references: [WorkReference], blocked: Bool = false) {
        self.references = references
        self.blocked = blocked
    }

    func attachedPullRequests(for threadID: String) async throws -> [WorkReference] {
        started = true
        if blocked { await withCheckedContinuation { continuation = $0 } }
        if shouldFail { throw TestFailure.metadataUnavailable }
        return references
    }

    func fail() { shouldFail = true }
    func blockNext() { blocked = true; started = false }
    func release() { blocked = false; continuation?.resume(); continuation = nil }
}

private enum TestFailure: Error { case metadataUnavailable, timedOut }

private func pr(_ number: Int) throws -> WorkReference {
    try WorkReference.parse("https://github.com/owner/repo/pull/\(number)", kind: .pullRequest)
}

private func jira(_ number: Int) throws -> WorkReference {
    try WorkReference.parse("https://jira.example/browse/IOS-\(number)", kind: .jira)
}

private func candidate(_ reference: WorkReference, _ confidence: WorkLinkCandidate.Confidence) -> WorkLinkCandidate {
    WorkLinkCandidate(reference: reference, source: .pullRequestBody, confidence: confidence)
}

private func makeMetadata(_ reference: WorkReference, title: String = "Title", candidates: [WorkLinkCandidate] = [], fetchedAt: Date = Date()) -> WorkMetadata {
    WorkMetadata(reference: reference, title: title, status: "Open", statusCategory: "open", jiraCandidates: candidates, fetchedAt: fetchedAt)
}

private func context(id: String = "chat", title: String = "Chat", messages: [String] = []) -> WorkAssociationCoordinator.Context {
    let thread = ChatThread(id: id, title: title, preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
    return .init(thread: thread, messages: messages.enumerated().map { ChatMessage(id: "\($0.offset)", role: .user, text: $0.element) })
}

private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func withCoordinator(provider: MetadataProvider, source: (any ThreadWorkSource)? = nil, body: (WorkAssociationCoordinator) async throws -> Void) async throws {
    let directory = try temporaryDirectory()
    let coordinator = try WorkAssociationCoordinator(directory: directory, source: source, provider: provider)
    do {
        try await body(coordinator)
        await provider.release()
        await coordinator.shutdown()
        try FileManager.default.removeItem(at: directory)
    } catch {
        await provider.release()
        await coordinator.shutdown()
        throw error
    }
}

private func resolve(_ coordinator: WorkAssociationCoordinator, _ context: WorkAssociationCoordinator.Context) async throws -> WorkAssociation {
    _ = try await coordinator.associations(for: [context])
    return try await completed(coordinator, context.thread.id)
}

private func completed(_ coordinator: WorkAssociationCoordinator, _ id: String) async throws -> WorkAssociation {
    try await waitUntil {
        let association = try await coordinator.cached(for: id)
        return !association.loading && association.checkedAt != nil
    }
    return try await coordinator.cached(for: id)
}

private func waitUntil(_ condition: () async throws -> Bool) async throws {
    for _ in 0..<500 {
        if try await condition() { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    throw TestFailure.timedOut
}
