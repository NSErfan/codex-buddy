import Foundation
import Testing
@testable import CodexBuddyPlugin

@Suite("Plugin resource")
struct PluginResourceTests {
    @Test("The resource assembles styles and scripts in order")
    func assembly() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let resource = try PluginResource(bundle: fixture.bundle())

        #expect(resource.html == "<style>fixture styles</style><script>marked\n;\nmarkdown\n;\nmatches\n;\nwork\n;\nlibrary</script>")
        #expect(!resource.html.contains("{{STYLES}}"))
        #expect(!resource.html.contains("{{SCRIPT}}"))
        #expect(resource.icon["src"] as? String == Fixture.iconSource)
        #expect(resource.icon["mimeType"] as? String == "image/svg+xml")
    }

    @Test("A missing resource fails during initialization", arguments: [
        "index.html", "library.css", "icon.svg", "marked.min.js",
        "MarkdownContent.js", "ConversationMatches.js", "WorkLinks.js", "library.js"
    ])
    func missingAsset(name: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try FileManager.default.removeItem(at: fixture.resources.appendingPathComponent(name))

        #expect(throws: (any Error).self) {
            try PluginResource(bundle: fixture.bundle())
        }
    }

    @Test("Resource reads and discovery survive removal of the original bundle")
    func cachedResource() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let resource = try PluginResource(bundle: fixture.bundle())
        let library = try BuddyLibrary(directory: fixture.directory.appendingPathComponent("data"))
        let server = try MCPServer(library: library, resource: resource)
        let initial = try await request("resources/read", server: server, params: ["uri": PluginResource.uri])
        let initialContents = try #require((initial["result"] as? [String: Any])?["contents"] as? [[String: Any]])
        #expect(initialContents.first?["text"] as? String == resource.html)

        try FileManager.default.removeItem(at: fixture.bundleURL)

        let reopened = try await request("resources/read", server: server, params: ["uri": PluginResource.uri])
        let contents = try #require((reopened["result"] as? [String: Any])?["contents"] as? [[String: Any]])
        #expect(contents.first?["text"] as? String == resource.html)
        #expect(resource.icon["src"] as? String == Fixture.iconSource)

        let initialization = try await request("initialize", server: server)
        let serverInfo = try #require((initialization["result"] as? [String: Any])?["serverInfo"] as? [String: Any])
        let serverIcon = try #require((serverInfo["icons"] as? [[String: Any]])?.first)
        #expect(serverIcon["src"] as? String == Fixture.iconSource)

        let listing = try await request("tools/list", server: server)
        let tools = try #require((listing["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let entry = try #require(tools.first { $0["name"] as? String == "buddy_library" })
        let entryIcon = try #require((entry["icons"] as? [[String: Any]])?.first)
        #expect(entryIcon["src"] as? String == Fixture.iconSource)
        await server.shutdown()
    }

    private func request(_ method: String, server: MCPServer, params: [String: Any] = [:]) async throws -> [String: Any] {
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
        let data = try JSONSerialization.data(withJSONObject: request)
        let response = try #require(await server.receive(String(decoding: data, as: UTF8.self)))
        return try #require(try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any])
    }

    private struct Fixture {
        static let iconSource = "data:image/svg+xml;base64,\(Data("<svg></svg>".utf8).base64EncodedString())"
        let directory: URL
        let bundleURL: URL
        let resources: URL

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("PluginResourceTests-\(UUID().uuidString)")
            bundleURL = directory.appendingPathComponent("Fixture.bundle")
            resources = bundleURL.appendingPathComponent("Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": "test.codex-buddy.\(UUID().uuidString)", "CFBundleName": "Fixture", "CFBundlePackageType": "BNDL"]
            let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try plist.write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))
            let files = [
                "index.html": "<style>{{STYLES}}</style><script>{{SCRIPT}}</script>",
                "library.css": "fixture styles", "icon.svg": "<svg></svg>",
                "marked.min.js": "marked", "MarkdownContent.js": "markdown",
                "ConversationMatches.js": "matches", "WorkLinks.js": "work", "library.js": "library"
            ]
            for (name, content) in files {
                try content.write(to: resources.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
        }

        func bundle() throws -> Bundle { try #require(Bundle(url: bundleURL)) }
        func remove() { try? FileManager.default.removeItem(at: directory) }
    }
}
