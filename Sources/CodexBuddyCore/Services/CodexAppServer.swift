import Foundation

public actor CodexAppServer: ThreadSource, ThreadManaging, ThreadWorkSource {
    private enum ThreadChangeError: LocalizedError {
        case rejected(String)
        case unconfirmed

        var errorDescription: String? {
            switch self {
            case .rejected(let message):
                if message.localizedCaseInsensitiveContains("already has an active writer") {
                    return "Codex is still using this chat. Try the action from Codex’s chat list, or try again later."
                }
                return "Codex couldn’t change this chat: \(message)"
            case .unconfirmed:
                return "Codex didn’t confirm whether the action finished. Refresh the chat list before trying again."
            }
        }
    }

    private let executableURL: URL?
    private let homeURL: URL?
    private var connectionTask: Task<JSONRPCProcess, Error>?

    public init(executableURL: URL? = nil, homeURL: URL? = nil) {
        self.executableURL = executableURL
        self.homeURL = homeURL
    }

    public func threads() async throws -> [ChatThread] {
        let client = try await connection()
        do {
            let active = try await listThreads(client: client, archived: false)
            let archived = try await listThreads(client: client, archived: true)
            return (active + archived).sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            resetIfDisconnected(error)
            throw error
        }
    }

    public func messages(for threadID: String) async throws -> [ChatMessage] {
        guard UUID(uuidString: threadID) != nil else { throw CodexAppServerError.invalidThreadID }
        let client = try await connection()
        do {
            return try await loadMessages(threadID: threadID, client: client)
        } catch {
            resetIfDisconnected(error)
            throw error
        }
    }

    public func attachedPullRequests(for threadID: String) async throws -> [WorkReference] {
        guard UUID(uuidString: threadID) != nil else { throw CodexAppServerError.invalidThreadID }
        let client = try await connection()
        var references: [WorkReference] = []
        var cursor: String?
        var visited = Set<String>()
        var seen = Set<WorkReference>()
        do {
            repeat {
                try Task.checkCancellation()
                var params: [String: Any] = ["threadId": threadID, "limit": 100]
                if let cursor { params["cursor"] = cursor }
                let response = try await client.request("thread/attachment/list", params: params)
                guard let records = response["data"] as? [[String: Any]] else { throw CodexAppServerError.malformedResponse }
                for record in records where record["attachmentType"] as? String == "pull_request" {
                    guard let payload = record["payload"] as? [String: Any], let url = payload["url"] as? String,
                          let reference = try? WorkReference.parse(url, kind: .pullRequest), seen.insert(reference).inserted else { continue }
                    references.append(reference)
                }
                cursor = try nextCursor(in: response, visited: &visited)
            } while cursor != nil
            return references
        } catch {
            resetIfDisconnected(error)
            throw error
        }
    }

    public func setArchived(_ archived: Bool, threadID: String) async throws {
        try await changeThread(threadID, method: archived ? "thread/archive" : "thread/unarchive")
    }

    public func delete(threadID: String) async throws {
        try await changeThread(threadID, method: "thread/delete")
    }

    public func shutdown() async {
        let task = connectionTask
        connectionTask = nil
        task?.cancel()
        if let client = try? await task?.value { client.close() }
    }

    private func changeThread(_ threadID: String, method: String) async throws {
        guard UUID(uuidString: threadID) != nil else { throw CodexAppServerError.invalidThreadID }
        let client = try await connection()
        do {
            _ = try await client.request(method, params: ["threadId": threadID])
        } catch let error as CodexAppServerError {
            resetIfDisconnected(error)
            if case .requestFailed(_, let message) = error { throw ThreadChangeError.rejected(message) }
            if case .timedOut = error { throw ThreadChangeError.unconfirmed }
            if case .connectionClosed = error { throw ThreadChangeError.unconfirmed }
            throw error
        }
    }

    private func connection() async throws -> JSONRPCProcess {
        if let connectionTask { return try await connectionTask.value }
        let executable = try resolveExecutable()
        let environment = processEnvironment(executable: executable)
        let task = Task {
            let client = try JSONRPCProcess(
                executableURL: executable,
                arguments: ["app-server", "--listen", "stdio://"],
                environment: environment
            )
            do {
                _ = try await client.request("initialize", params: [
                    "clientInfo": ["name": "codex_buddy", "title": "Codex Buddy", "version": "0.1.0"],
                    "capabilities": ["experimentalApi": true]
                ])
                try await client.notify("initialized")
                return client
            } catch {
                client.close()
                throw error
            }
        }
        connectionTask = task
        do {
            return try await task.value
        } catch {
            connectionTask = nil
            throw error
        }
    }

    private func resolveExecutable() throws -> URL {
        let paths = executableURL.map { [$0.path] } ?? [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "/Applications/Codex.app/Contents/Resources/codex"
        ]
        guard let path = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw CodexAppServerError.executableNotFound
        }
        return URL(fileURLWithPath: path)
    }

    private func processEnvironment(executable: URL) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let paths = [executable.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]
        environment["PATH"] = paths.joined(separator: ":")
        if let homeURL { environment["CODEX_HOME"] = homeURL.path }
        return environment
    }

    private func listThreads(client: JSONRPCProcess, archived: Bool) async throws -> [ChatThread] {
        var threads: [ChatThread] = []
        var cursor: String?
        var visited = Set<String>()
        repeat {
            try Task.checkCancellation()
            var params: [String: Any] = [
                "limit": 100, "archived": archived, "sortKey": "updated_at",
                "sourceKinds": ["cli", "vscode", "appServer"],
                "modelProviders": [], "useStateDbOnly": true
            ]
            if let cursor { params["cursor"] = cursor }
            let result = try await client.request("thread/list", params: params)
            threads += try CodexHistoryParser.threads(from: result, archived: archived)
            cursor = try nextCursor(in: result, visited: &visited)
        } while cursor != nil
        return threads
    }

    private func loadMessages(threadID: String, client: JSONRPCProcess) async throws -> [ChatMessage] {
        do {
            return try await readItems(threadID: threadID, client: client)
        } catch let error as CodexAppServerError where error.permitsHistoryFallback {
            do {
                return try await readTurns(threadID: threadID, client: client)
            } catch let error as CodexAppServerError where error.permitsHistoryFallback {
                return try await readLegacyHistory(threadID: threadID, client: client)
            }
        }
    }

    private func readItems(threadID: String, client: JSONRPCProcess) async throws -> [ChatMessage] {
        var messages: [ChatMessage] = []
        var cursor: String?
        var visited = Set<String>()
        repeat {
            try Task.checkCancellation()
            var params: [String: Any] = ["threadId": threadID, "limit": 100, "sortDirection": "asc"]
            if let cursor { params["cursor"] = cursor }
            let result = try await client.request("thread/items/list", params: params)
            guard let entries = result["data"] as? [[String: Any]] else { throw CodexAppServerError.malformedResponse }
            let items = entries.compactMap { entry -> [String: Any]? in
                guard let item = entry["item"] as? [String: Any] else { return nil }
                return identified(item, turnID: entry["turnId"] as? String ?? threadID)
            }
            messages += CodexHistoryParser.messages(from: items)
            cursor = try nextCursor(in: result, visited: &visited)
        } while cursor != nil
        return messages
    }

    private func readTurns(threadID: String, client: JSONRPCProcess) async throws -> [ChatMessage] {
        var messages: [ChatMessage] = []
        var cursor: String?
        var visited = Set<String>()
        repeat {
            try Task.checkCancellation()
            var params: [String: Any] = ["threadId": threadID, "limit": 10, "sortDirection": "asc", "itemsView": "full"]
            if let cursor { params["cursor"] = cursor }
            let result = try await client.request("thread/turns/list", params: params)
            guard let turns = result["data"] as? [[String: Any]] else { throw CodexAppServerError.malformedResponse }
            messages += messagesFromTurns(turns)
            cursor = try nextCursor(in: result, visited: &visited)
        } while cursor != nil
        return messages
    }

    private func readLegacyHistory(threadID: String, client: JSONRPCProcess) async throws -> [ChatMessage] {
        do {
            let result = try await client.request("thread/read", params: ["threadId": threadID, "includeTurns": true])
            guard let thread = result["thread"] as? [String: Any], let turns = thread["turns"] as? [[String: Any]] else {
                throw CodexAppServerError.malformedResponse
            }
            return messagesFromTurns(turns)
        } catch let error as CodexAppServerError where error.permitsHistoryFallback {
            throw CodexAppServerError.incompatibleHistory
        }
    }

    private func messagesFromTurns(_ turns: [[String: Any]]) -> [ChatMessage] {
        turns.flatMap { turn in
            let turnID = turn["id"] as? String ?? "turn"
            let items = (turn["items"] as? [[String: Any]] ?? []).map { identified($0, turnID: turnID) }
            return CodexHistoryParser.messages(from: items)
        }
    }

    private func identified(_ item: [String: Any], turnID: String) -> [String: Any] {
        var item = item
        if let id = item["id"] as? String { item["id"] = "\(turnID):\(id)" }
        return item
    }

    private func nextCursor(in result: [String: Any], visited: inout Set<String>) throws -> String? {
        guard let cursor = result["nextCursor"] as? String else { return nil }
        guard visited.insert(cursor).inserted else { throw CodexAppServerError.malformedResponse }
        return cursor
    }

    private func resetIfDisconnected(_ error: Error) {
        guard let error = error as? CodexAppServerError else { return }
        switch error {
        case .connectionClosed, .timedOut, .malformedResponse:
            connectionTask = nil
        default:
            break
        }
    }
}
