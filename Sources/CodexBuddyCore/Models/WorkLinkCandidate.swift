import Foundation

public struct WorkLinkCandidate: Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable { case title, message, pullRequestBody }
    public enum Confidence: Int, Codable, Sendable { case low, medium, high }

    public let reference: WorkReference
    public let source: Source
    public let confidence: Confidence

    public init(reference: WorkReference, source: Source, confidence: Confidence) {
        self.reference = reference
        self.source = source
        self.confidence = confidence
    }
}
