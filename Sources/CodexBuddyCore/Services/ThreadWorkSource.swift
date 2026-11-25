public protocol ThreadWorkSource: Sendable {
    func attachedPullRequests(for threadID: String) async throws -> [WorkReference]
}
