import CryptoKit
import Foundation

public struct ConversationChunker: Sendable {
    private let maxCharacters: Int
    private let overlapCharacters: Int
    private static let fingerprintVersion = "conversation-chunker-v1"

    /// Character limits keep passages short; the embedding provider still owns its tokenizer limit.
    public init(maxCharacters: Int = 200, overlapCharacters: Int = 40) {
        self.maxCharacters = max(1, maxCharacters)
        self.overlapCharacters = min(max(0, overlapCharacters), self.maxCharacters - 1)
    }

    public func passages(for thread: ChatThread, messages: [ChatMessage]) -> [SearchPassage] {
        var passages = chunks(of: thread.title, kind: .title, sourceID: "\(thread.id):title")
        var seenMessages = Set<String>()
        for (index, message) in messages.enumerated() {
            let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, seenMessages.insert(text).inserted else { continue }
            passages += chunks(of: text, kind: .message, sourceID: "\(thread.id):message:\(index):\(message.id)")
        }
        if seenMessages.isEmpty {
            passages += chunks(of: thread.preview, kind: .message, sourceID: "\(thread.id):preview")
        }
        return passages
    }

    public static func fingerprint(_ passages: [SearchPassage]) -> String {
        var hash = SHA256()
        func append(_ value: String) {
            let data = Data(value.utf8)
            var length = UInt64(data.count).bigEndian
            withUnsafeBytes(of: &length) { hash.update(data: Data($0)) }
            hash.update(data: data)
        }

        append(fingerprintVersion)
        for passage in passages {
            append(passage.id)
            append(passage.kind.rawValue)
            append(passage.text)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func chunks(of text: String, kind: SearchPassage.Kind, sourceID: String) -> [SearchPassage] {
        let characters = Array(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !characters.isEmpty else { return [] }
        var passages: [SearchPassage] = []
        var start = 0
        while start < characters.count {
            let end = boundary(in: characters, startingAt: start)
            let passageText = String(characters[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !passageText.isEmpty {
                passages.append(SearchPassage(id: "\(sourceID):\(start)", text: passageText, kind: kind))
            }
            guard end < characters.count else { break }
            start = max(start + 1, end - overlapCharacters)
        }
        return passages
    }

    private func boundary(in characters: [Character], startingAt start: Int) -> Int {
        let end = min(start + maxCharacters, characters.count)
        guard end < characters.count else { return end }
        let earliestBoundary = start + max(maxCharacters / 2, overlapCharacters + 1)
        guard earliestBoundary < end else { return end }

        for index in stride(from: end - 1, through: earliestBoundary, by: -1) {
            if characters[index].isNewline || isSentenceEnd(in: characters, at: index) {
                return index + 1
            }
        }
        for index in stride(from: end - 1, through: earliestBoundary, by: -1) {
            if characters[index].isWhitespace { return index + 1 }
        }
        return end
    }

    private func isSentenceEnd(in characters: [Character], at index: Int) -> Bool {
        if "。！？".contains(characters[index]) { return true }
        guard ".!?".contains(characters[index]) else { return false }
        return index + 1 == characters.count || characters[index + 1].isWhitespace
    }
}
