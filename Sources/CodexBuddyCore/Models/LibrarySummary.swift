public struct LibrarySummary: Sendable {
    public let threadCount: Int
    public let indexedCount: Int

    public init(threadCount: Int, indexedCount: Int) {
        self.threadCount = threadCount
        self.indexedCount = indexedCount
    }
}
