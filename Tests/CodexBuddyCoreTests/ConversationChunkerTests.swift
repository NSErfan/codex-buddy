import Foundation
import Testing
@testable import CodexBuddyCore

@Suite("Conversation passages")
struct ConversationChunkerTests {
    @Test("Titles and message contents remain separate searchable passages")
    func separatesTitlesAndMessages() {
        let thread = makeThread(title: "Audio routing", preview: "Unused preview")
        let messages = [
            ChatMessage(id: "user", role: .user, text: "Send music to headphones."),
            ChatMessage(id: "assistant", role: .assistant, text: "Choose an output device for each app.")
        ]
        let passages = ConversationChunker().passages(for: thread, messages: messages)
        #expect(passages.map(\.kind) == [.title, .message, .message])
        #expect(passages.map(\.text) == [thread.title] + messages.map(\.text))
        #expect(Set(passages.map(\.id)).count == passages.count)
    }

    @Test("A long title is split without mixing it into message text")
    func splitsLongTitle() {
        let title = (0..<40).map { "topic\($0)" }.joined(separator: " ")
        let passages = ConversationChunker(maxCharacters: 45, overlapCharacters: 12)
            .passages(for: makeThread(title: title), messages: [])
        #expect(passages.count > 1)
        #expect(passages.allSatisfy { $0.kind == .title && $0.text.count <= 45 })
        #expect(passages.last?.text.hasSuffix("topic39") == true)
    }

    @Test("Preview is used only when no nonempty messages are available")
    func usesPreviewFallback() {
        let chunker = ConversationChunker()
        let thread = makeThread(title: "", preview: "A cached conversation introduction.")
        let emptyMessages = [ChatMessage(id: "empty", role: .user, text: " \n \t")]
        let fallback = chunker.passages(for: thread, messages: emptyMessages)
        #expect(fallback.map(\.text) == [thread.preview])
        #expect(fallback.map(\.kind) == [.message])

        let messages = [ChatMessage(id: "real", role: .assistant, text: "Actual history")]
        #expect(chunker.passages(for: thread, messages: messages).map(\.text) == ["Actual history"])
    }

    @Test("Empty input produces no passages and identical messages are indexed once")
    func skipsEmptyAndRepeatedMessages() {
        let chunker = ConversationChunker()
        #expect(chunker.passages(for: makeThread(title: " \n", preview: " \t"), messages: []).isEmpty)
        let messages = [
            ChatMessage(id: "one", role: .user, text: "Shared text"),
            ChatMessage(id: "two", role: .assistant, text: " Shared text\n"),
            ChatMessage(id: "three", role: .assistant, text: "\n")
        ]
        let passages = chunker.passages(for: makeThread(title: "Shared text"), messages: messages)
        #expect(passages.map(\.text) == ["Shared text", "Shared text"])
        #expect(passages.map(\.kind) == [.title, .message])
    }

    @Test("Overlapping chunks retain their shared text and the final tail")
    func preservesOverlapAndTail() {
        let text = String(repeating: "abcdefghij", count: 15) + "TAILMARKER"
        let messages = [ChatMessage(id: "long", role: .user, text: text)]
        let passages = ConversationChunker(maxCharacters: 40, overlapCharacters: 10)
            .passages(for: makeThread(title: ""), messages: messages)
        #expect(passages.count > 3)
        #expect(passages.allSatisfy { !$0.text.isEmpty && $0.text.count <= 40 })
        for pair in zip(passages, passages.dropFirst()) {
            #expect(pair.0.text.suffix(10) == pair.1.text.prefix(10))
        }
        #expect(passages.last?.text.hasSuffix("TAILMARKER") == true)
    }

    @Test("Unicode graphemes remain intact at chunk boundaries")
    func preservesUnicodeCharacters() {
        let text = String(repeating: "👩🏽‍💻e\u{301}中文🙂", count: 20) + "终点"
        let passages = ConversationChunker(maxCharacters: 13, overlapCharacters: 3)
            .passages(for: makeThread(title: ""), messages: [ChatMessage(id: "unicode", role: .user, text: text)])
        let allowed = Set(text)
        #expect(passages.allSatisfy { $0.text.count <= 13 && Set($0.text).isSubset(of: allowed) })
        #expect(passages.last?.text.hasSuffix("终点") == true)
        var reconstructed = passages.first?.text ?? ""
        for passage in passages.dropFirst() { reconstructed += passage.text.dropFirst(3) }
        #expect(reconstructed == text)
    }

    @Test("Sentence boundaries are preferred without dropping later information")
    func prefersSentenceBoundaries() {
        let first = "This sentence describes the original design."
        let text = first + " This next sentence contains the final decision."
        let passages = ConversationChunker(maxCharacters: 60, overlapCharacters: 10)
            .passages(for: makeThread(title: ""), messages: [ChatMessage(id: "sentences", role: .user, text: text)])
        #expect(passages.first?.text == first)
        #expect(passages.last?.text.hasSuffix("final decision.") == true)
    }

    @Test("Every long message is covered without a passage cap")
    func coversManyLongMessages() {
        let messages = (0..<30).map { messageIndex in
            ChatMessage(id: "message-\(messageIndex)", role: messageIndex.isMultiple(of: 2) ? .user : .assistant,
                        text: (0..<100).map { "m\(messageIndex)word\($0)" }.joined(separator: " "))
        }
        let passages = ConversationChunker(maxCharacters: 80, overlapCharacters: 20)
            .passages(for: makeThread(title: ""), messages: messages)
        #expect(passages.count > 300)
        #expect(passages.allSatisfy { !$0.text.isEmpty && $0.text.count <= 80 })
        for message in messages {
            for token in message.text.split(separator: " ") {
                #expect(passages.contains { $0.text.contains(token) })
            }
        }
        #expect(Set(passages.map(\.id)).count == passages.count)
    }

    @Test("Fingerprints are deterministic and sensitive to passage identity, text, order, and kind")
    func fingerprintsContent() {
        let first = SearchPassage(id: "one", text: "Audio routing", kind: .title)
        let second = SearchPassage(id: "two", text: "Headphones", kind: .message)
        let baseline = ConversationChunker.fingerprint([first, second])
        #expect(baseline == ConversationChunker.fingerprint([first, second]))
        #expect(baseline.count == 64)
        #expect(baseline != ConversationChunker.fingerprint([second, first]))
        #expect(baseline != ConversationChunker.fingerprint([first]))
        #expect(baseline != ConversationChunker.fingerprint([first, SearchPassage(id: "two", text: "Speakers", kind: .message)]))
        #expect(baseline != ConversationChunker.fingerprint([first, SearchPassage(id: "other", text: "Headphones", kind: .message)]))
        #expect(baseline != ConversationChunker.fingerprint([first, SearchPassage(id: "two", text: "Headphones", kind: .title)]))
        #expect(ConversationChunker.fingerprint([]) == ConversationChunker.fingerprint([]))
    }

    @Test("Invalid chunk dimensions still make progress")
    func boundsConfiguration() {
        let passages = ConversationChunker(maxCharacters: 0, overlapCharacters: 100)
            .passages(for: makeThread(title: "abc"), messages: [])
        #expect(passages.map(\.text) == ["a", "b", "c"])
    }

    private func makeThread(title: String, preview: String = "") -> ChatThread {
        ChatThread(id: "thread", title: title, preview: preview, workingDirectory: "",
                   createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
    }
}
