import Foundation
import Testing
@testable import CodexBuddyCore

@Suite("Library database")
struct LibraryDatabaseTests {
    @Test("Opening a current library can read cached chats while another connection is writing")
    func reopenDuringWrite() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let thread = makeThread()
        _ = try await database.synchronize(threads: [thread])
        try await database.index(messages: [makeMessage("Available while indexing")], for: thread)
        let writer = try SQLiteConnection(url: fixture.url)
        try writer.execute("BEGIN IMMEDIATE")
        defer { try? writer.execute("ROLLBACK") }
        try writer.execute("UPDATE threads SET title = 'Pending title' WHERE id = ?", [.text(thread.id)])

        let reopened = try LibraryDatabase(url: fixture.url)
        let cached = try await reopened.search("indexing")
        #expect(cached.first?.thread.title == thread.title)
        try writer.execute("COMMIT")
        let updated = try await reopened.search("Pending")
        #expect(updated.first?.thread.title == "Pending title")
    }

    @Test("Project assignments survive reopening and metadata-only updates")
    func projectPersistence() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        var thread = makeThread()
        thread.projectID = "project-one"
        _ = try await database.synchronize(threads: [thread])
        try await database.index(messages: [makeMessage("Retain this content")], for: thread)

        let reopened = try LibraryDatabase(url: fixture.url)
        let persisted = try await reopened.search("")
        #expect(persisted.first?.thread.projectID == "project-one")
        thread.projectID = "project-two"
        let pending = try await reopened.synchronize(threads: [thread])
        #expect(pending.isEmpty)
        let reassigned = try await reopened.search("retain")
        #expect(reassigned.first?.thread.projectID == "project-two")

        thread.projectID = nil
        thread.isProjectAssignmentKnown = true
        _ = try await reopened.synchronize(threads: [thread])
        let projectless = try await reopened.search("")
        #expect(projectless.first?.thread.projectID == nil)
        #expect(projectless.first?.thread.isProjectAssignmentKnown == true)
    }

    @Test("Version one libraries migrate project metadata while preserving cached content and labels")
    func projectSchemaMigration() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let thread = makeThread()
        _ = try await database.synchronize(threads: [thread])
        try await database.index(messages: [makeMessage("Migration reference")], for: thread)
        let label = try await database.createLabel(name: "Keep", kind: .tag)
        try await database.setLabel(label.id, on: thread.id, included: true)
        let legacy = try SQLiteConnection(url: fixture.url)
        try legacy.execute("ALTER TABLE threads DROP COLUMN project_id")
        try legacy.execute("ALTER TABLE threads DROP COLUMN project_assignment_known")
        try legacy.execute("ALTER TABLE threads DROP COLUMN model")
        try legacy.execute("ALTER TABLE threads DROP COLUMN reasoning_effort")
        try legacy.execute("PRAGMA user_version = 1")

        let migrated = try LibraryDatabase(url: fixture.url)
        let cached = try await migrated.search("migration")
        let retainedLabels = try await migrated.labels(for: thread.id, kind: .tag)
        #expect(cached.map(\.id) == [thread.id])
        #expect(cached.first?.thread.projectID == nil)
        #expect(retainedLabels == [label])
        var assigned = thread
        assigned.projectID = "native-project"
        _ = try await migrated.synchronize(threads: [assigned])
        let updated = try await migrated.search("migration")
        #expect(updated.first?.thread.projectID == "native-project")
    }

    @Test("Version two project libraries retain assignments during projectless-state migration")
    func projectlessSchemaMigration() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        var thread = makeThread()
        thread.projectID = "native-project"
        _ = try await database.synchronize(threads: [thread])
        let legacy = try SQLiteConnection(url: fixture.url)
        try legacy.execute("ALTER TABLE threads DROP COLUMN project_assignment_known")
        try legacy.execute("ALTER TABLE threads DROP COLUMN model")
        try legacy.execute("ALTER TABLE threads DROP COLUMN reasoning_effort")
        try legacy.execute("PRAGMA user_version = 2")

        let migrated = try LibraryDatabase(url: fixture.url)
        let cached = try await migrated.search("")
        #expect(cached.first?.thread.projectID == "native-project")
        #expect(cached.first?.thread.isProjectAssignmentKnown == false)
    }

    @Test("Version three libraries migrate and persist model settings without reindexing conversations")
    func modelSettingsMigration() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        var thread = makeThread()
        _ = try await database.synchronize(threads: [thread])
        try await database.index(messages: [makeMessage("Keep this conversation")], for: thread)
        let legacy = try SQLiteConnection(url: fixture.url)
        try legacy.execute("ALTER TABLE threads DROP COLUMN model")
        try legacy.execute("ALTER TABLE threads DROP COLUMN reasoning_effort")
        try legacy.execute("PRAGMA user_version = 3")

        let migrated = try LibraryDatabase(url: fixture.url)
        thread.model = "gpt-6.1-terra"
        thread.reasoningEffort = "high"
        let pending = try await migrated.synchronize(threads: [thread])
        #expect(pending.isEmpty)
        let reopened = try LibraryDatabase(url: fixture.url)
        let cached = try await reopened.search("conversation")
        #expect(cached.first?.thread.model == "gpt-6.1-terra")
        #expect(cached.first?.thread.reasoningEffort == "high")

        thread.model = nil
        thread.reasoningEffort = nil
        _ = try await reopened.synchronize(threads: [thread])
        let cleared = try await reopened.search("")
        #expect(cleared.first?.thread.modelConfiguration == nil)
    }

    @Test("Organization and cached conversations survive reopening")
    func persistence() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = try LibraryDatabase(url: fixture.url)
        let thread = makeThread()
        _ = try await first.synchronize(threads: [thread])
        try await first.index(messages: [makeMessage("Remember the audio routing decision")], for: thread)
        let tag = try await first.createLabel(name: "Audio", kind: .tag)
        let collection = try await first.createLabel(name: "Decisions", kind: .collection)
        try await first.setLabel(tag.id, on: thread.id, included: true)
        try await first.setLabel(collection.id, on: thread.id, included: true)

        let reopened = try LibraryDatabase(url: fixture.url)
        let tags = try await reopened.labels(for: thread.id, kind: .tag)
        let collections = try await reopened.labels(for: thread.id, kind: .collection)
        let results = try await reopened.search("routing")
        let messages = try await reopened.messages(for: thread.id)

        #expect(tags == [tag])
        #expect(collections == [collection])
        #expect(results.map(\.id) == [thread.id])
        #expect(messages.map(\.text) == ["Remember the audio routing decision"])
    }

    @Test("Tags and collections filter independently and allow multiple memberships")
    func membershipFilters() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let first = makeThread(id: "first", title: "First chat")
        let second = makeThread(id: "second", title: "Second chat")
        _ = try await database.synchronize(threads: [first, second])
        let audio = try await database.createLabel(name: "Audio", kind: .tag)
        let reference = try await database.createLabel(name: "Reference", kind: .collection)
        let ongoing = try await database.createLabel(name: "Ongoing", kind: .collection)
        try await database.setLabel(audio.id, on: first.id, included: true)
        try await database.setLabel(reference.id, on: first.id, included: true)
        try await database.setLabel(ongoing.id, on: first.id, included: true)
        try await database.setLabel(reference.id, on: second.id, included: true)

        let tagged = try await database.search("", filter: .tag(audio.id))
        let references = try await database.search("", filter: .collection(reference.id))
        let collections = try await database.labels(for: first.id, kind: .collection)
        #expect(tagged.map(\.id) == [first.id])
        #expect(Set(references.map(\.id)) == Set([first.id, second.id]))
        #expect(Set(collections.map(\.id)) == Set([reference.id, ongoing.id]))

        try await database.setLabel(reference.id, on: first.id, included: false)
        let remaining = try await database.search("", filter: .collection(reference.id))
        let retainedTags = try await database.labels(for: first.id, kind: .tag)
        #expect(remaining.map(\.id) == [second.id])
        #expect(retainedTags == [audio])
    }

    @Test("Quoted phrases search conversation contents and require adjacent words")
    func phraseSearch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let matching = makeThread(id: "match", title: "Design discussion")
        let separated = makeThread(id: "separated", title: "Other discussion")
        _ = try await database.synchronize(threads: [matching, separated])
        try await database.index(messages: [makeMessage("We decided to retain the input gain setting.")], for: matching)
        try await database.index(messages: [makeMessage("The input device also exposes a gain setting.")], for: separated)

        let matches = try await database.search("\"input gain\"")

        #expect(matches.map(\.id) == [matching.id])
        #expect(matches.first?.excerpt.localizedCaseInsensitiveContains("input gain") == true)
    }

    @Test("Prefix and Unicode queries retrieve the intended conversation")
    func prefixAndUnicodeSearch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let thread = makeThread()
        _ = try await database.synchronize(threads: [thread])
        try await database.index(messages: [makeMessage("Cancellation at Café. Обсуждение проекта.")], for: thread)

        for query in ["cance", "café", "обсуждение"] {
            let results = try await database.search(query)
            #expect(results.map(\.id) == [thread.id])
        }
    }

    @Test("Punctuation and query operators are safe user input")
    func punctuationQueries() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let thread = makeThread()
        _ = try await database.synchronize(threads: [thread])
        try await database.index(messages: [makeMessage("SwiftUI: cancellation and audio input-gain")], for: thread)
        let tag = try await database.createLabel(name: "Keep me", kind: .tag)

        for query in ["\"", "***", "audio:input", "(cancellation)", "input-gain", "NEAR(", "'; DROP TABLE threads; --", "\"unclosed phrase"] {
            _ = try await database.search(query)
        }

        let preservedTags = try await database.labels(kind: .tag)
        let results = try await database.search("cancellation")
        #expect(preservedTags == [tag])
        #expect(results.map(\.id) == [thread.id])
    }

    @Test("Refresh preserves old content until replacement and removes stale matches afterward")
    func contentRefresh() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let original = makeThread()
        _ = try await database.synchronize(threads: [original])
        try await database.index(messages: [makeMessage("Obsolete discussion of metering")], for: original)
        var updated = original
        updated.updatedAt = original.updatedAt.addingTimeInterval(60)
        updated.title = "Updated discussion"

        let pending = try await database.synchronize(threads: [updated])
        let oldResults = try await database.search("obsolete")
        #expect(pending.map(\.id) == [original.id])
        #expect(oldResults.map(\.id) == [original.id])

        try await database.index(messages: [makeMessage("Replacement decision about routing")], for: updated)
        let staleResults = try await database.search("obsolete")
        let newResults = try await database.search("replacement")
        let unchanged = try await database.synchronize(threads: [updated])
        #expect(staleResults.isEmpty)
        #expect(newResults.map(\.id) == [original.id])
        #expect(newResults.first?.thread.title == "Updated discussion")
        #expect(unchanged.isEmpty)
    }

    @Test("Missing threads disappear from results without losing their organization")
    func sourceReconciliation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let thread = makeThread()
        _ = try await database.synchronize(threads: [thread])
        try await database.index(messages: [makeMessage("Distinctive reference material")], for: thread)
        let tag = try await database.createLabel(name: "Reference", kind: .tag)
        try await database.setLabel(tag.id, on: thread.id, included: true)

        _ = try await database.synchronize(threads: [])
        let absent = try await database.search("distinctive")
        let absentSummary = try await database.summary()
        #expect(absent.isEmpty)
        #expect(absentSummary.threadCount == 0)

        _ = try await database.synchronize(threads: [thread])
        let tags = try await database.labels(for: thread.id, kind: .tag)
        let restored = try await database.search("", filter: .tag(tag.id))
        #expect(tags == [tag])
        #expect(restored.map(\.id) == [thread.id])
    }

    @Test("Reindexing retains tags, collections, and existing search results")
    func reindexing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let thread = makeThread()
        _ = try await database.synchronize(threads: [thread])
        try await database.index(messages: [makeMessage("Cached cancellation decision")], for: thread)
        let collection = try await database.createLabel(name: "Decisions", kind: .collection)
        try await database.setLabel(collection.id, on: thread.id, included: true)

        try await database.invalidateIndex()
        let cached = try await database.search("cancellation")
        let collections = try await database.labels(for: thread.id, kind: .collection)
        let pending = try await database.synchronize(threads: [thread])
        #expect(cached.map(\.id) == [thread.id])
        #expect(collections == [collection])
        #expect(pending.map(\.id) == [thread.id])
    }

    @Test("Labels trim whitespace, deduplicate within their kind, and remove only their own memberships")
    func labelLifecycle() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let thread = makeThread()
        _ = try await database.synchronize(threads: [thread])
        let tag = try await database.createLabel(name: "  Audio  ", kind: .tag)
        let duplicate = try await database.createLabel(name: "audio", kind: .tag)
        let collection = try await database.createLabel(name: "Audio", kind: .collection)
        try await database.setLabel(tag.id, on: thread.id, included: true)
        try await database.setLabel(collection.id, on: thread.id, included: true)
        #expect(tag.name == "Audio")
        #expect(duplicate.id == tag.id)
        #expect(collection.id != tag.id)

        try await database.renameLabel(id: tag.id, name: "  Sound  ")
        let renamed = try await database.labels(for: thread.id, kind: .tag)
        #expect(renamed.first?.name == "Sound")
        try await database.deleteLabel(id: tag.id)
        let tags = try await database.labels(for: thread.id, kind: .tag)
        let collections = try await database.labels(for: thread.id, kind: .collection)
        let threads = try await database.search("")
        #expect(tags.isEmpty)
        #expect(collections == [collection])
        #expect(threads.map(\.id) == [thread.id])
    }

    @Test("Archive views separate active chats while private collections retain both")
    func archiveFilters() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let active = makeThread(id: "active")
        var archived = makeThread(id: "archived")
        archived.isArchived = true
        _ = try await database.synchronize(threads: [active, archived])
        let collection = try await database.createLabel(name: "All references", kind: .collection)
        try await database.setLabel(collection.id, on: active.id, included: true)
        try await database.setLabel(collection.id, on: archived.id, included: true)

        let activeResults = try await database.search("")
        let archivedResults = try await database.search("", filter: .archived)
        let collected = try await database.search("", filter: .collection(collection.id))
        #expect(activeResults.map(\.id) == [active.id])
        #expect(archivedResults.map(\.id) == [archived.id])
        #expect(Set(collected.map(\.id)) == Set([active.id, archived.id]))
    }

    @Test("Assigned labels are searchable and search follows their rename and removal")
    func labelSearchLifecycle() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let thread = makeThread()
        _ = try await database.synchronize(threads: [thread])
        let tag = try await database.createLabel(name: "Waveform", kind: .tag)
        let collection = try await database.createLabel(name: "Bookmarks", kind: .collection)
        try await database.setLabel(tag.id, on: thread.id, included: true)
        try await database.setLabel(collection.id, on: thread.id, included: true)

        let byTag = try await database.search("waveform")
        let byCollection = try await database.search("bookmarks")
        #expect(byTag.map(\.id) == [thread.id])
        #expect(byCollection.map(\.id) == [thread.id])

        try await database.renameLabel(id: tag.id, name: "Spectrogram")
        let oldTag = try await database.search("waveform")
        let renamedTag = try await database.search("spectrogram")
        #expect(oldTag.isEmpty)
        #expect(renamedTag.map(\.id) == [thread.id])

        try await database.deleteLabel(id: collection.id)
        let deletedCollection = try await database.search("bookmarks")
        let retained = try await database.search("")
        #expect(deletedCollection.isEmpty)
        #expect(retained.map(\.id) == [thread.id])
    }

    @Test("A title rename with an unchanged timestamp updates search without replacing indexed messages")
    func titleOnlyRefresh() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try LibraryDatabase(url: fixture.url)
        let original = makeThread(title: "Microphone diagnostics")
        _ = try await database.synchronize(threads: [original])
        try await database.index(messages: [makeMessage("Preserved latency measurements")], for: original)
        var renamed = original
        renamed.title = "Headphone calibration"

        _ = try await database.synchronize(threads: [renamed])
        let oldTitle = try await database.search("microphone")
        let newTitle = try await database.search("headphone")
        let body = try await database.search("latency")
        let messages = try await database.messages(for: original.id)

        #expect(oldTitle.isEmpty)
        #expect(newTitle.map(\.id) == [original.id])
        #expect(body.map(\.id) == [original.id])
        #expect(messages.map(\.text) == ["Preserved latency measurements"])
    }

    private func makeThread(id: String = "thread", title: String = "Conversation") -> ChatThread {
        ChatThread(
            id: id,
            title: title,
            preview: "A saved conversation",
            workingDirectory: "/tmp/project",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            isArchived: false
        )
    }

    private func makeMessage(_ text: String) -> ChatMessage {
        ChatMessage(id: "message", role: .assistant, text: text)
    }

    private struct Fixture {
        let directory: URL
        let url: URL

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("CodexBuddyTests-\(UUID().uuidString)", isDirectory: true)
            url = directory.appendingPathComponent("library.sqlite")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        func remove() {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
