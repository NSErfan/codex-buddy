public protocol ThreadSource: Sendable {
    func threads() async throws -> [ChatThread]
    func messages(for threadID: String) async throws -> [ChatMessage]
}
