import Foundation

struct PluginResource {
    static let uri = "ui://codex-buddy/library/0.1.21"
    let html: String
    let icon: [String: Any]

    init(bundle: Bundle = .module) throws {
        // A running plugin must keep serving its view if an update replaces its installed bundle.
        html = try Self.html(in: bundle)
        let svg = try Self.read("icon", extension: "svg", in: bundle)
        icon = [
            "src": "data:image/svg+xml;base64,\(Data(svg.utf8).base64EncodedString())",
            "mimeType": "image/svg+xml",
            "sizes": ["any"]
        ]
    }

    private static func html(in bundle: Bundle) throws -> String {
        let template = try read("index", extension: "html", in: bundle)
        let styles = try read("library", extension: "css", in: bundle)
        let script = try ["marked.min", "MarkdownContent", "ConversationMatches", "WorkLinks", "library"]
            .map { try read($0, extension: "js", in: bundle) }.joined(separator: "\n;\n")
        return template.replacingOccurrences(of: "{{STYLES}}", with: styles)
            .replacingOccurrences(of: "{{SCRIPT}}", with: script)
    }

    private static func read(_ name: String, extension fileExtension: String, in bundle: Bundle) throws -> String {
        guard let url = bundle.url(forResource: name, withExtension: fileExtension) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}
