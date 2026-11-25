public protocol TextEmbedder: Sendable {
    func modelInfo() async throws -> EmbeddingModelInfo
    func embed(_ texts: [String]) async throws -> [[Float]]
}
