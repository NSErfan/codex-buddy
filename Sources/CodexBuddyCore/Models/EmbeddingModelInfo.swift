public struct EmbeddingModelInfo: Hashable, Sendable {
    public let id: String
    public let name: String
    public let dimension: Int

    public init(id: String, name: String, dimension: Int) {
        self.id = id
        self.name = name
        self.dimension = dimension
    }
}
