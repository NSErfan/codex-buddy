import Foundation

actor MCPServer {
    private let library: BuddyLibrary
    private let resource: PluginResource

    init(library: BuddyLibrary? = nil, resource: PluginResource? = nil) throws {
        self.resource = try resource ?? PluginResource()
        if let library {
            self.library = library
        } else {
            let environment = ProcessInfo.processInfo.environment
            let directory: URL
            if let path = environment["CODEX_BUDDY_LIBRARY_DIR"], !path.isEmpty {
                directory = URL(fileURLWithPath: path, isDirectory: true)
            } else {
                directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    .appendingPathComponent("Codex Buddy", isDirectory: true)
            }
            self.library = try BuddyLibrary(directory: directory)
        }
    }

    func receive(_ line: String) async -> String? {
        guard let data = line.data(using: .utf8),
              let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Invalid JSON"]])
        }
        guard let id = request["id"] else { return nil }
        guard let method = request["method"] as? String else {
            return encode(error(id: id, code: -32600, message: "Invalid request"))
        }
        do {
            let result = try await dispatch(method, params: request["params"] as? [String: Any] ?? [:])
            return encode(["jsonrpc": "2.0", "id": id, "result": result])
        } catch {
            return encode(self.error(id: id, code: -32603, message: error.localizedDescription))
        }
    }

    func shutdown() async { await library.shutdown() }

    private func dispatch(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        switch method {
        case "initialize": return Self.initialization(icon: resource.icon)
        case "ping": return [:]
        case "tools/list": return ["tools": Self.tools(icon: resource.icon)]
        case "resources/list": return ["resources": [["uri": PluginResource.uri, "name": "Codex Buddy", "mimeType": "text/html;profile=mcp-app"]]]
        case "resources/read": return try readResource(params)
        case "tools/call": return try await callTool(params)
        default: throw Failure.unsupportedMethod(method)
        }
    }

    private func readResource(_ params: [String: Any]) throws -> [String: Any] {
        guard let uri = params["uri"] as? String,
              [PluginResource.uri, "ui://codex-buddy/library", "ui://codex-buddy/library/0.1.15", "ui://codex-buddy/library/0.1.16", "ui://codex-buddy/library/0.1.17", "ui://codex-buddy/library/0.1.18", "ui://codex-buddy/library/0.1.19", "ui://codex-buddy/library/0.1.20"].contains(uri) else { throw Failure.unknownResource }
        return ["contents": [[
            "uri": uri,
            "mimeType": "text/html;profile=mcp-app",
            "text": resource.html,
            "_meta": ["openai/ui": ["availableDisplayModes": ["fullscreen"], "preferredDisplayMode": "fullscreen"]]
        ]]]
    }

    private func callTool(_ params: [String: Any]) async throws -> [String: Any] {
        guard let name = params["name"] as? String else { throw Failure.invalidArguments }
        let arguments = params["arguments"] as? [String: Any] ?? [:]
        do {
            let result = try await perform(name, arguments: arguments)
            return ["content": [], "structuredContent": result]
        } catch {
            return ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]
        }
    }

    private func perform(_ name: String, arguments: [String: Any]) async throws -> [String: Any] {
        switch name {
        case "buddy_library":
            await library.start()
            return [:]
        case "buddy_status":
            await library.start()
            return try await library.status()
        case "buddy_search":
            await library.start()
            return try await library.search(arguments)
        case "buddy_details": return try await library.details(threadID: required("threadID", in: arguments), query: arguments["query"] as? String ?? "", mode: arguments["mode"] as? String ?? "keyword")
        case "buddy_work":
            guard let ids = arguments["threadIDs"] as? [String] else { throw Failure.invalidArguments }
            return try await library.linkedWork(threadIDs: ids, refresh: arguments["refresh"] as? Bool ?? false)
        case "buddy_set_work": return try await library.setWork(arguments)
        case "buddy_refresh":
            await library.scheduleRefresh()
        case "buddy_open_chat":
            try await library.open(threadID: required("threadID", in: arguments))
        case "buddy_set_archived":
            guard let archived = arguments["archived"] as? Bool else { throw Failure.invalidArguments }
            try await library.setArchived(archived, threadID: required("threadID", in: arguments))
        case "buddy_delete_chat":
            try await library.delete(threadID: required("threadID", in: arguments))
        case "buddy_create_label":
            try await library.createLabel(name: required("name", in: arguments), kind: required("kind", in: arguments))
        case "buddy_set_label":
            guard let included = arguments["included"] as? Bool else { throw Failure.invalidArguments }
            try await library.setLabel(id: required("id", in: arguments), threadID: required("threadID", in: arguments), included: included)
        case "buddy_rename_label":
            try await library.renameLabel(id: required("id", in: arguments), name: required("name", in: arguments))
        case "buddy_delete_label":
            try await library.deleteLabel(id: required("id", in: arguments))
        default: throw Failure.unknownTool
        }
        return [:]
    }

    private func required(_ key: String, in arguments: [String: Any]) throws -> String {
        guard let value = arguments[key] as? String, !value.isEmpty else { throw Failure.invalidArguments }
        return value
    }

    private func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private func encode(_ value: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }

    private static func initialization(icon: [String: Any]) -> [String: Any] {
        [
            "protocolVersion": "2025-11-25",
            "capabilities": ["tools": [:], "resources": [:]],
            "serverInfo": ["name": "codex-buddy", "title": "Codex Buddy", "version": "0.1.21", "icons": [icon]]
        ]
    }

    private static func tools(icon: [String: Any]) -> [[String: Any]] {
        var library = tool("buddy_library", title: "Codex Buddy", description: "Open your local chat library.", properties: [:], entrypoint: true)
        // Global entrypoints resolve MCP icons independently of the plugin manifest's artwork.
        library["icons"] = [icon]
        return [
            library,
            tool("buddy_status", title: "Library status", description: "Read the library status and filters.", properties: [:]),
            tool("buddy_search", title: "Search chats", description: "Search and arrange local chats.", properties: [
                "query": string, "mode": string, "filter": string, "grouping": string, "sort": string, "direction": string
            ]),
            tool("buddy_details", title: "Chat details", description: "Read the selected chat preview and passages related to a search.", properties: ["threadID": string, "query": string, "mode": string], required: ["threadID"]),
            tool("buddy_work", title: "Linked work", description: "Read cached Jira and PR details for visible chats and refresh them in the background.", properties: ["threadIDs": ["type": "array", "items": string, "maxItems": 20], "refresh": ["type": "boolean"]], required: ["threadIDs"]),
            tool("buddy_set_work", title: "Edit linked work", description: "Save a local Jira and PR selection for a chat. Automatic discovers links, manual uses the supplied link, and none hides that kind.", properties: ["threadID": string, "jiraMode": ["type": "string", "enum": ["automatic", "manual", "none"]], "jiraValue": string, "pullRequestMode": ["type": "string", "enum": ["automatic", "manual", "none"]], "pullRequestValue": string], required: ["threadID", "jiraMode", "pullRequestMode"], readOnly: false),
            tool("buddy_refresh", title: "Refresh library", description: "Refresh the local chat index.", properties: [:], readOnly: false),
            tool("buddy_open_chat", title: "Open chat", description: "Open the selected chat in Codex.", properties: ["threadID": string], required: ["threadID"], readOnly: false),
            tool("buddy_set_archived", title: "Archive or restore chat", description: "Archive or restore the selected Codex chat.", properties: ["threadID": string, "archived": ["type": "boolean"]], required: ["threadID", "archived"], readOnly: false),
            tool("buddy_delete_chat", title: "Delete chat", description: "Permanently delete the selected Codex chat and its spawned chats.", properties: ["threadID": string], required: ["threadID"], readOnly: false, destructive: true),
            tool("buddy_create_label", title: "Create label", description: "Create a tag or collection.", properties: ["name": string, "kind": string], required: ["name", "kind"], readOnly: false),
            tool("buddy_set_label", title: "Update chat label", description: "Add or remove a chat label.", properties: ["id": string, "threadID": string, "included": ["type": "boolean"]], required: ["id", "threadID", "included"], readOnly: false),
            tool("buddy_rename_label", title: "Rename label", description: "Rename a tag or collection.", properties: ["id": string, "name": string], required: ["id", "name"], readOnly: false),
            tool("buddy_delete_label", title: "Remove label", description: "Remove a tag or collection.", properties: ["id": string], required: ["id"], readOnly: false)
        ]
    }

    private static let string: [String: String] = ["type": "string"]

    private static func tool(_ name: String, title: String, description: String, properties: [String: Any], required: [String] = [], readOnly: Bool = true, entrypoint: Bool = false, destructive: Bool = false) -> [String: Any] {
        var metadata: [String: Any] = ["ui": ["visibility": ["app"]]]
        if entrypoint {
            metadata["ui"] = ["resourceUri": PluginResource.uri, "visibility": ["app"]]
            metadata["openai/ui"] = ["entrypoints": [["type": "global"]]]
        }
        return [
            "name": name, "title": title, "description": description,
            "inputSchema": ["type": "object", "properties": properties, "required": required],
            "annotations": ["readOnlyHint": readOnly, "destructiveHint": destructive], "_meta": metadata
        ]
    }

    private enum Failure: LocalizedError {
        case invalidArguments, unknownResource, unknownTool, unsupportedMethod(String)

        var errorDescription: String? {
            switch self {
            case .invalidArguments: "The request is missing required information."
            case .unknownResource: "The requested view is unavailable."
            case .unknownTool: "The requested action is unavailable."
            case .unsupportedMethod(let method): "Unsupported method: \(method)"
            }
        }
    }
}
