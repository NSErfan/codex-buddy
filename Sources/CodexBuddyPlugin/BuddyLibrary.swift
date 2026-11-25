import AppKit
import CodexBuddyCore
import Foundation

actor BuddyLibrary {
    private let database: LibraryDatabase
    private let source: any ThreadSource & ThreadManaging
    private let semanticSearch: SemanticSearch
    private let work: WorkAssociationCoordinator
    private var desktopState = CodexDesktopState()
    private var hasStarted = false
    private var isRefreshing = false
    private var refreshAfterCurrent = false
    private var isIndexingSemantics = false
    private var semanticReady = false
    private var progress = ""
    private var errorMessage: String?
    private var semanticError: String?
    private var pendingSemanticThreads: [ChatThread]?
    private var semanticTask: Task<Void, Never>?
    private var changingThreads: Set<String> = []
    private var deletedThreadIDs: Set<String> = []

    init(directory: URL, source: any ThreadSource & ThreadManaging = CodexAppServer(), embedder: any TextEmbedder = MiniLMEmbedder(), workProvider: any WorkMetadataProviding = LocalWorkMetadataProvider()) throws {
        self.source = source
        database = try LibraryDatabase(url: directory.appendingPathComponent("library.sqlite"))
        semanticSearch = try SemanticSearch(index: SemanticIndex(url: directory.appendingPathComponent("semantic.sqlite")), embedder: embedder)
        work = try WorkAssociationCoordinator(directory: directory, source: source as? any ThreadWorkSource, provider: workProvider)
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        scheduleRefresh()
    }

    func scheduleRefresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task { await refresh() }
    }

    func status() async throws -> [String: Any] {
        let summary = try await database.summary()
        let tags = try await database.labels(kind: .tag)
        let collections = try await database.labels(kind: .collection)
        var result: [String: Any] = [
            "threadCount": summary.threadCount,
            "indexedCount": summary.indexedCount,
            "refreshing": isRefreshing,
            "indexingSemantics": isIndexingSemantics,
            "semanticReady": semanticReady,
            "progress": progress,
            "tags": tags.map(Self.label),
            "collections": collections.map(Self.label)
        ]
        if let errorMessage { result["error"] = errorMessage }
        if let semanticError { result["semanticError"] = semanticError }
        return result
    }

    func search(_ arguments: [String: Any]) async throws -> [String: Any] {
        let query = arguments["query"] as? String ?? ""
        let filter = Self.filter(arguments["filter"] as? String ?? "all")
        let grouping = ThreadGrouping(rawValue: arguments["grouping"] as? String ?? "") ?? .none
        let sort = ThreadSort(rawValue: arguments["sort"] as? String ?? "") ?? .automatic
        let direction = ThreadSortDirection(rawValue: arguments["direction"] as? String ?? "") ?? .descending
        let keywordResults = try await database.search(query, filter: filter)
        let results = try await searchByMeaning(query, filter: filter, arguments: arguments, keywordResults: keywordResults)
        let calendar = Calendar.current
        let referenceDate = Date()
        let arrangement = ThreadListArrangement(
            results: results, grouping: grouping, sort: sort, direction: direction,
            desktopState: desktopState, calendar: calendar, referenceDate: referenceDate
        )
        var dayLabels = DayLabelFormatter(calendar: calendar, referenceDate: referenceDate)
        var associations: [String: [String: Any]] = [:]
        for result in results {
            associations[result.thread.id] = WorkAssociationPayload.make(try await work.cached(for: result.thread.id))
        }
        let sections = arrangement.sections.map {
            var section = Self.section($0, desktopState: desktopState, showsProject: grouping == .day, dayLabels: &dayLabels)
            section["results"] = (section["results"] as? [[String: Any]] ?? []).map { row in
                var row = row
                if let id = row["id"] as? String { row["work"] = associations[id] }
                return row
            }
            return section
        }
        return [
            "sections": sections,
            "count": results.count
        ]
    }

    func details(threadID: String, query: String = "", mode: String = "keyword") async throws -> [String: Any] {
        let messages = try await database.messages(for: threadID)
        let tags = try await database.labels(for: threadID, kind: .tag)
        let collections = try await database.labels(for: threadID, kind: .collection)
        var result: [String: Any] = [
            "messages": messages.map { ["id": $0.id, "role": $0.role.rawValue, "text": $0.text] },
            "tags": tags.map(Self.label),
            "collections": collections.map(Self.label)
        ]
        if let thread = try await database.thread(for: threadID) {
            let associations = try await work.associations(for: [.init(thread: thread, messages: messages)])
            result["work"] = associations[threadID].map(WorkAssociationPayload.make)
        }
        if mode == "smart", !query.isEmpty {
            do {
                let passages = try await semanticSearch.relatedPassages(query: query, threadID: threadID)
                result["relatedPassages"] = passages.map { ["text": $0.text, "kind": $0.kind.rawValue] }
            } catch {
                result["matchError"] = "Related passages are unavailable. Text matches are still highlighted."
            }
        }
        return result
    }

    func createLabel(name: String, kind: String) async throws {
        guard let labelKind = OrganizerLabel.Kind(rawValue: kind) else { throw Failure.invalidLabelKind }
        _ = try await database.createLabel(name: name, kind: labelKind)
    }

    func linkedWork(threadIDs: [String], refresh: Bool) async throws -> [String: Any] {
        guard threadIDs.count <= 20 else { throw Failure.tooManyWorkRequests }
        var contexts: [WorkAssociationCoordinator.Context] = []
        for id in Set(threadIDs) {
            guard UUID(uuidString: id) != nil else { throw Failure.invalidThread }
            if let thread = try await database.thread(for: id) {
                contexts.append(.init(thread: thread, messages: try await database.messages(for: id)))
            }
        }
        let snapshots = try await work.associations(for: contexts, refresh: refresh)
        return ["work": snapshots.mapValues(WorkAssociationPayload.make)]
    }

    func setWork(_ arguments: [String: Any]) async throws -> [String: Any] {
        guard let id = arguments["threadID"] as? String, UUID(uuidString: id) != nil, !deletedThreadIDs.contains(id) else { throw Failure.invalidThread }
        try beginChange(threadID: id)
        defer { changingThreads.remove(id) }
        guard let thread = try await database.thread(for: id) else { throw Failure.invalidThread }
        let messages = try await database.messages(for: id)
        let cached = try await work.cached(for: id)
        let candidates = WorkLinkDetector.detect(thread: thread, messages: messages)
        let references = candidates.map(\.reference) + (cached.jira + cached.pullRequests).map(\.reference)
        let sites = Set(references.filter { $0.kind == .jira }.compactMap { URL(string: $0.url)?.host })
        let site = sites.count == 1 ? sites.first : nil
        let overrides = try WorkAssociation.Overrides(
            jira: Self.workSelection(arguments, prefix: "jira", kind: .jira, jiraSite: site),
            pullRequest: Self.workSelection(arguments, prefix: "pullRequest", kind: .pullRequest, jiraSite: nil)
        )
        let snapshot = try await work.setOverrides(overrides, context: .init(thread: thread, messages: messages))
        return ["work": WorkAssociationPayload.make(snapshot)]
    }

    private static func workSelection(_ arguments: [String: Any], prefix: String, kind: WorkReference.Kind, jiraSite: String?) throws -> WorkAssociation.Selection {
        guard let value = arguments[prefix + "Mode"] as? String, let mode = WorkAssociation.Mode(rawValue: value) else { throw Failure.invalidWorkMode }
        let reference = mode == .manual ? try WorkReference.parse(arguments[prefix + "Value"] as? String ?? "", kind: kind, jiraSite: jiraSite) : nil
        return .init(mode: mode, reference: reference)
    }

    func setLabel(id: String, threadID: String, included: Bool) async throws {
        try await database.setLabel(id, on: threadID, included: included)
    }

    func renameLabel(id: String, name: String) async throws {
        try await database.renameLabel(id: id, name: name)
    }

    func deleteLabel(id: String) async throws {
        try await database.deleteLabel(id: id)
    }

    func setArchived(_ archived: Bool, threadID: String) async throws {
        try beginChange(threadID: threadID)
        defer { changingThreads.remove(threadID) }
        do {
            try await source.setArchived(archived, threadID: threadID)
        } catch {
            scheduleRefreshAfterChange()
            throw error
        }
        defer { scheduleRefreshAfterChange() }
        do {
            try await database.setArchived(archived, threadID: threadID)
        } catch {
            throw Failure.cacheUpdateFailed
        }
    }

    func delete(threadID: String) async throws {
        try beginChange(threadID: threadID)
        defer { changingThreads.remove(threadID) }
        do {
            try await source.delete(threadID: threadID)
        } catch {
            scheduleRefreshAfterChange()
            throw error
        }
        deletedThreadIDs.insert(threadID)
        defer { scheduleRefreshAfterChange() }
        do {
            try await database.remove(threadID: threadID)
            try await work.remove(threadID: threadID)
            try await semanticSearch.remove(threadID: threadID)
        } catch {
            throw Failure.cacheUpdateFailed
        }
    }

    func open(threadID: String) async throws {
        guard UUID(uuidString: threadID) != nil, let url = URL(string: "codex://threads/\(threadID)") else {
            throw Failure.invalidThread
        }
        let opened = await MainActor.run { NSWorkspace.shared.open(url) }
        if !opened { throw Failure.openFailed }
    }

    func shutdown() async {
        semanticTask?.cancel()
        await work.shutdown()
    }

    private func beginChange(threadID: String) throws {
        guard UUID(uuidString: threadID) != nil else { throw Failure.invalidThread }
        guard changingThreads.insert(threadID).inserted else { throw Failure.changeInProgress }
    }

    private func scheduleRefreshAfterChange() {
        if isRefreshing { refreshAfterCurrent = true }
        else { scheduleRefresh() }
    }

    private func refresh() async {
        defer {
            isRefreshing = false
            progress = ""
            if refreshAfterCurrent {
                refreshAfterCurrent = false
                scheduleRefresh()
            }
        }
        progress = "Finding your chats…"
        errorMessage = nil
        do {
            desktopState = (try? CodexDesktopState.load()) ?? desktopState
            let threads = try await source.threads().filter { !deletedThreadIDs.contains($0.id) }
            let pending = try await database.synchronize(threads: threads)
            for threadID in deletedThreadIDs { try await database.remove(threadID: threadID) }
            let failures = await indexMessages(pending)
            if failures > 0 { errorMessage = "\(failures) chats couldn’t be indexed. Refresh to retry." }
            scheduleSemanticIndex(threads)
        } catch {
            errorMessage = "Couldn’t refresh chats. Your saved library is still available. \(error.localizedDescription)"
        }
    }

    private func indexMessages(_ threads: [ChatThread]) async -> Int {
        var failures = 0
        for (offset, thread) in threads.enumerated() {
            guard !deletedThreadIDs.contains(thread.id) else { continue }
            progress = "Indexing conversations · \(offset + 1) of \(threads.count)"
            do {
                let messages = try await source.messages(for: thread.id)
                try await database.index(messages: messages, for: thread)
            } catch {
                if !deletedThreadIDs.contains(thread.id) { failures += 1 }
            }
        }
        return failures
    }

    private func scheduleSemanticIndex(_ threads: [ChatThread]) {
        pendingSemanticThreads = threads
        guard semanticTask == nil else { return }
        isIndexingSemantics = true
        semanticTask = Task { await indexSemantics() }
    }

    private func indexSemantics() async {
        defer { isIndexingSemantics = false; semanticTask = nil }
        do {
            _ = try await semanticSearch.prepare()
            semanticReady = true
            semanticError = nil
            while let threads = pendingSemanticThreads {
                pendingSemanticThreads = nil
                for thread in threads {
                    try Task.checkCancellation()
                    guard !deletedThreadIDs.contains(thread.id) else { continue }
                    do {
                        let messages = try await database.messages(for: thread.id)
                        try await semanticSearch.index(thread: thread, messages: messages)
                    } catch is CancellationError {
                        if Task.isCancelled || !deletedThreadIDs.contains(thread.id) { return }
                    }
                    catch { semanticError = "Some chats couldn’t be indexed by meaning. \(error.localizedDescription)" }
                }
            }
        } catch is CancellationError {
            return
        } catch {
            semanticReady = false
            semanticError = error.localizedDescription
        }
    }

    private func searchByMeaning(_ query: String, filter: LibraryFilter, arguments: [String: Any], keywordResults: [ThreadSearchResult]) async throws -> [ThreadSearchResult] {
        guard arguments["mode"] as? String == "smart", semanticReady, !query.isEmpty else { return keywordResults }
        do {
            let threads = try await database.search("", filter: filter).map(\.thread)
            return try await semanticSearch.search(query: query, keywordResults: keywordResults, threads: threads)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            semanticError = "Showing keyword matches. \(error.localizedDescription)"
            return keywordResults
        }
    }

    private static func filter(_ value: String) -> LibraryFilter {
        if value == "recent" { return .recent }
        if value == "archived" { return .archived }
        if value.hasPrefix("tag:") { return .tag(String(value.dropFirst(4))) }
        if value.hasPrefix("collection:") { return .collection(String(value.dropFirst(11))) }
        return .all
    }

    private static func label(_ label: OrganizerLabel) -> [String: Any] {
        ["id": label.id, "name": label.name, "kind": label.kind.rawValue]
    }

    private static func section(
        _ section: ThreadListSection, desktopState: CodexDesktopState, showsProject: Bool, dayLabels: inout DayLabelFormatter
    ) -> [String: Any] {
        var result: [String: Any] = [
            "id": section.id, "pinned": section.isPinned,
            "results": section.results.map { thread($0, desktopState: desktopState, showsProject: showsProject, dayLabels: &dayLabels) }
        ]
        if let title = section.title { result["title"] = title }
        if let subtitle = section.subtitle { result["subtitle"] = subtitle }
        return result
    }

    private static func thread(
        _ result: ThreadSearchResult, desktopState: CodexDesktopState, showsProject: Bool, dayLabels: inout DayLabelFormatter
    ) -> [String: Any] {
        let thread = result.thread
        let matchKind: String
        switch result.matchKind {
        case .keyword: matchKind = "keyword"
        case .topic: matchKind = "topic"
        case .content: matchKind = "content"
        }
        var response: [String: Any] = [
            "id": thread.id, "title": thread.title, "preview": thread.preview,
            "workingDirectory": thread.workingDirectory, "createdAt": thread.createdAt.timeIntervalSince1970,
            "updatedAt": thread.updatedAt.timeIntervalSince1970,
            "createdDateLabel": dayLabels.label(for: thread.createdAt),
            "updatedDateLabel": dayLabels.label(for: thread.updatedAt), "archived": thread.isArchived,
            "excerpt": result.excerpt, "matchKind": matchKind
        ]
        if showsProject {
            response["projectName"] = desktopState.projectName(for: thread)
        }
        if let configuration = thread.modelConfiguration { response["modelConfiguration"] = configuration }
        if let model = thread.model, !model.isEmpty { response["modelName"] = model }
        if let effort = thread.reasoningEffortDisplayName { response["reasoningEffortName"] = effort }
        return response
    }

    private enum Failure: LocalizedError {
        case invalidLabelKind, invalidThread, openFailed, changeInProgress, cacheUpdateFailed, invalidWorkMode, tooManyWorkRequests

        var errorDescription: String? {
            switch self {
            case .invalidLabelKind: "The label type is invalid."
            case .invalidThread: "The chat identifier is invalid."
            case .openFailed: "Codex couldn’t open this chat."
            case .changeInProgress: "Another action is already changing this chat."
            case .cacheUpdateFailed: "Codex changed the chat, but Buddy couldn’t update its local cache. Refresh to retry."
            case .invalidWorkMode: "Choose Automatic, Manual, or Hidden for each link."
            case .tooManyWorkRequests: "Load linked work for at most 20 chats at a time."
            }
        }
    }
}
