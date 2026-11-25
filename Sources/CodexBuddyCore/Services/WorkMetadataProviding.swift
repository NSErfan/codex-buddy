import Foundation

public protocol WorkMetadataProviding: Sendable {
    func metadata(for reference: WorkReference) async throws -> WorkMetadata
}
