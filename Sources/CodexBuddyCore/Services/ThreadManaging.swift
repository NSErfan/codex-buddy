public protocol ThreadManaging: Sendable {
    func setArchived(_ archived: Bool, threadID: String) async throws
    func delete(threadID: String) async throws
}
