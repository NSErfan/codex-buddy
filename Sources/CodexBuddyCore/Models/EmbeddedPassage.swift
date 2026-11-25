public struct EmbeddedPassage: Sendable {
    public let passage: SearchPassage
    public let vector: [Float]

    public init(passage: SearchPassage, vector: [Float]) {
        self.passage = passage
        self.vector = vector
    }
}
