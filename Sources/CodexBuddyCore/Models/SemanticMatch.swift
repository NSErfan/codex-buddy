public struct SemanticMatch: Sendable {
    public let threadID: String
    public let passage: SearchPassage
    public let score: Double

    public init(threadID: String, passage: SearchPassage, score: Double) {
        self.threadID = threadID
        self.passage = passage
        self.score = score
    }
}
