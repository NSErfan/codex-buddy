import Foundation

public actor WorkAssociationCoordinator {
    public struct Context: Sendable {
        public let thread: ChatThread
        public let messages: [ChatMessage]

        public init(thread: ChatThread, messages: [ChatMessage]) {
            self.thread = thread
            self.messages = messages
        }

        var version: String { "\(thread.title)\n\(thread.updatedAt.timeIntervalSince1970)\n\(messages.count)" }
    }

    private struct Job {
        let context: Context
        let refresh: Bool
        let generation: UUID
    }

    private let store: WorkAssociationStore
    private let source: (any ThreadWorkSource)?
    private let provider: any WorkMetadataProviding
    private var pending: [String: Job] = [:]
    private var queue: [String] = []
    private var active: [String: Task<Void, Never>] = [:]
    private var generations: [String: UUID] = [:]
    private var deletedThreads: Set<String> = []
    private var metadataTasks: [String: Task<WorkMetadata, Error>] = [:]
    private var metadataFailures: [String: (message: String, retryAt: Date)] = [:]

    public init(directory: URL, source: (any ThreadWorkSource)? = nil, provider: any WorkMetadataProviding = LocalWorkMetadataProvider()) throws {
        store = try WorkAssociationStore(url: directory.appendingPathComponent("work.sqlite"))
        self.source = source
        self.provider = provider
    }

    public func cached(for threadID: String) throws -> WorkAssociation {
        let overrides = try store.overrides(for: threadID)
        var snapshot = try store.snapshot(for: threadID) ?? WorkAssociation()
        if snapshot.overrides != overrides { snapshot = WorkAssociation() }
        snapshot.overrides = overrides
        if snapshot.checkedAt == nil {
            snapshot.jira = manualItems(overrides.jira)
            snapshot.pullRequests = manualItems(overrides.pullRequest)
        }
        snapshot.loading = active[threadID] != nil || pending[threadID] != nil
        return snapshot
    }

    public func associations(for contexts: [Context], refresh: Bool = false) throws -> [String: WorkAssociation] {
        var result: [String: WorkAssociation] = [:]
        for context in contexts {
            let id = context.thread.id
            guard !deletedThreads.contains(id) else { continue }
            let snapshot = try cached(for: id)
            if refresh, pending[id]?.refresh != true {
                enqueue(context, refresh: true)
            } else if shouldRefresh(snapshot, context: context, force: false), pending[id] == nil, active[id] == nil {
                enqueue(context, refresh: refresh)
            }
            result[id] = try cached(for: id)
        }
        startPending()
        return result
    }

    public func setOverrides(_ overrides: WorkAssociation.Overrides, context: Context) throws -> WorkAssociation {
        guard !deletedThreads.contains(context.thread.id) else { throw Failure(message: "The chat has been deleted.") }
        try validate(overrides.jira, kind: .jira)
        try validate(overrides.pullRequest, kind: .pullRequest)
        try store.setOverrides(overrides, for: context.thread.id)
        enqueue(context, refresh: false)
        startPending()
        return try cached(for: context.thread.id)
    }

    public func remove(threadID: String) throws {
        deletedThreads.insert(threadID)
        generations[threadID] = UUID()
        pending.removeValue(forKey: threadID)
        queue.removeAll { $0 == threadID }
        active[threadID]?.cancel()
        try store.remove(threadID: threadID)
    }

    public func shutdown() {
        pending.removeAll()
        queue.removeAll()
        for task in active.values { task.cancel() }
        for task in metadataTasks.values { task.cancel() }
    }

    private func shouldRefresh(_ snapshot: WorkAssociation, context: Context, force: Bool) -> Bool {
        guard !force, snapshot.contextVersion == context.version, let checked = snapshot.checkedAt else { return true }
        let failed = snapshot.error != nil || (snapshot.jira + snapshot.pullRequests).contains { $0.error != nil }
        return Date().timeIntervalSince(checked) >= (failed ? 60 : 300)
    }

    private func enqueue(_ context: Context, refresh: Bool) {
        let id = context.thread.id
        let generation = UUID()
        generations[id] = generation
        pending[id] = Job(context: context, refresh: refresh, generation: generation)
        if !queue.contains(id) { queue.append(id) }
    }

    private func startPending() {
        while active.count < 2, let index = queue.firstIndex(where: { active[$0] == nil }) {
            let id = queue.remove(at: index)
            guard let job = pending.removeValue(forKey: id) else { continue }
            active[id] = Task { await self.resolve(job) }
        }
    }

    private func resolve(_ job: Job) async {
        let id = job.context.thread.id
        defer {
            active.removeValue(forKey: id)
            startPending()
        }
        do {
            let overrides = try store.overrides(for: id)
            var snapshot = try await resolveAssociations(job, overrides: overrides)
            // A late lookup must never overwrite a newer manual choice or resurrect a deleted chat.
            guard !Task.isCancelled, generations[id] == job.generation, try store.overrides(for: id) == overrides else { return }
            snapshot.checkedAt = Date()
            snapshot.contextVersion = job.context.version
            try store.save(snapshot, for: id)
        } catch {
            guard !Task.isCancelled, generations[id] == job.generation else { return }
            var snapshot = (try? cached(for: id)) ?? WorkAssociation()
            snapshot.loading = false
            snapshot.error = error.localizedDescription
            snapshot.checkedAt = Date()
            snapshot.contextVersion = job.context.version
            try? store.save(snapshot, for: id)
        }
    }

    private func resolveAssociations(_ job: Job, overrides: WorkAssociation.Overrides) async throws -> WorkAssociation {
        var snapshot = WorkAssociation()
        snapshot.overrides = overrides
        let candidates = WorkLinkDetector.detect(thread: job.context.thread, messages: job.context.messages)
        let attachments = await attachedItems(job, snapshot: &snapshot)
        snapshot.pullRequests = selectPullRequests(overrides.pullRequest, attachments: attachments, candidates: candidates)
        snapshot.pullRequests = await loadMetadata(snapshot.pullRequests, refresh: job.refresh)
        try Task.checkCancellation()
        let linkedCandidates = snapshot.pullRequests.flatMap { $0.metadata?.jiraCandidates ?? [] }
        let linkedTickets = unique(linkedCandidates.filter { $0.confidence == .high }.map(\.reference))
        snapshot.jira = selectJira(overrides.jira, linkedTickets: linkedTickets, candidates: candidates)
        snapshot.jira = await loadMetadata(snapshot.jira, refresh: job.refresh)
        let selected = Set((snapshot.jira + snapshot.pullRequests).map(\.reference))
        var seen = Set<WorkReference>()
        snapshot.suggestions = (linkedCandidates + candidates).filter { candidate in
            let mode = candidate.reference.kind == .jira ? overrides.jira.mode : overrides.pullRequest.mode
            return mode == .automatic && !selected.contains(candidate.reference) && seen.insert(candidate.reference).inserted
        }
        return snapshot
    }

    private func attachedItems(_ job: Job, snapshot: inout WorkAssociation) async -> [WorkAssociation.Item] {
        guard snapshot.overrides.pullRequest.mode == .automatic, let source else { return [] }
        do {
            let references = try await source.attachedPullRequests(for: job.context.thread.id)
            guard !Task.isCancelled, generations[job.context.thread.id] == job.generation else { return [] }
            try store.saveAttachments(references, for: job.context.thread.id)
            return references.map { WorkAssociation.Item(reference: $0, source: "chatAttachment") }
        } catch {
            snapshot.error = "Attached PRs couldn’t refresh. \(error.localizedDescription)"
            return ((try? store.attachments(for: job.context.thread.id)) ?? []).map { WorkAssociation.Item(reference: $0, source: "chatAttachment") }
        }
    }

    private func selectPullRequests(_ selection: WorkAssociation.Selection, attachments: [WorkAssociation.Item], candidates: [WorkLinkCandidate]) -> [WorkAssociation.Item] {
        guard selection.mode == .automatic else { return manualItems(selection) }
        if !attachments.isEmpty { return attachments }
        let titled = candidates.filter { $0.reference.kind == .pullRequest && $0.source == .title && $0.confidence == .high }
        if titled.count == 1 { return [WorkAssociation.Item(reference: titled[0].reference, source: "title")] }
        let requested = candidates.filter { $0.reference.kind == .pullRequest && $0.source == .message && $0.confidence == .high }
        if requested.count == 1 { return [WorkAssociation.Item(reference: requested[0].reference, source: "message")] }
        return []
    }

    private func selectJira(_ selection: WorkAssociation.Selection, linkedTickets: [WorkReference], candidates: [WorkLinkCandidate]) -> [WorkAssociation.Item] {
        guard selection.mode == .automatic else { return manualItems(selection) }
        let titled = candidates.filter { $0.reference.kind == .jira && $0.source == .title && $0.confidence == .high }
        if titled.count == 1 { return [WorkAssociation.Item(reference: titled[0].reference, source: "title")] }
        if linkedTickets.count == 1 { return [WorkAssociation.Item(reference: linkedTickets[0], source: "pullRequest")] }
        return []
    }

    private func manualItems(_ selection: WorkAssociation.Selection) -> [WorkAssociation.Item] {
        guard selection.mode == .manual, let reference = selection.reference else { return [] }
        return [WorkAssociation.Item(reference: reference, source: "manual", metadata: try? store.metadata(for: reference))]
    }

    private func loadMetadata(_ items: [WorkAssociation.Item], refresh: Bool) async -> [WorkAssociation.Item] {
        var result: [WorkAssociation.Item] = []
        for var item in items {
            if Task.isCancelled { break }
            do { item.metadata = try await metadata(for: item.reference, refresh: refresh) }
            catch {
                item.metadata = (try? store.metadata(for: item.reference)) ?? item.metadata
                item.error = error.localizedDescription
            }
            result.append(item)
        }
        return result
    }

    private func metadata(for reference: WorkReference, refresh: Bool) async throws -> WorkMetadata {
        if !refresh, let cached = try store.metadata(for: reference), Date().timeIntervalSince(cached.fetchedAt) < 300 { return cached }
        if !refresh, let failure = metadataFailures[reference.url], failure.retryAt > Date() { throw Failure(message: failure.message) }
        if let task = metadataTasks[reference.url] { return try await task.value }
        let task = Task { [provider] in try await provider.metadata(for: reference) }
        metadataTasks[reference.url] = task
        defer { metadataTasks.removeValue(forKey: reference.url) }
        do {
            let value = try await task.value
            try store.save(value)
            metadataFailures.removeValue(forKey: reference.url)
            return value
        } catch {
            metadataFailures[reference.url] = (error.localizedDescription, Date().addingTimeInterval(60))
            throw error
        }
    }

    private func validate(_ selection: WorkAssociation.Selection, kind: WorkReference.Kind) throws {
        guard selection.mode == .manual else { return }
        guard let reference = selection.reference, reference.kind == kind,
              try WorkReference.parse(reference.url, kind: kind) == reference else { throw Failure(message: "Choose a valid link for the manual override.") }
    }

    private func unique(_ references: [WorkReference]) -> [WorkReference] {
        var seen = Set<WorkReference>()
        return references.filter { seen.insert($0).inserted }
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
