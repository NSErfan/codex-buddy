import Foundation
import Testing
@testable import CodexBuddyCore

@Suite("Thread grouping and sorting")
struct ThreadListArrangementTests {
    @Test("Date sorting uses the requested field and deterministic ties", arguments: ThreadSortDirection.allCases)
    func dateSorting(direction: ThreadSortDirection) {
        let results = [
            result("b", created: 100, updated: 400),
            result("a", created: 100, updated: 200),
            result("c", created: 300, updated: 100)
        ]
        let created = arrangement(results, sort: .createdAt, direction: direction)
        let updated = arrangement(results, sort: .updatedAt, direction: direction)

        #expect(created.results.map(\.id) == (direction == .ascending ? ["a", "b", "c"] : ["c", "a", "b"]))
        #expect(updated.results.map(\.id) == (direction == .ascending ? ["c", "a", "b"] : ["b", "a", "c"]))
    }

    @Test("Recommended sorting retains search relevance and match excerpts")
    func recommendedOrder() {
        let results = [result("older", created: 100, updated: 100), result("newer", created: 200, updated: 200)]
        let arranged = arrangement(results, direction: .ascending)

        #expect(arranged.results == results)
        #expect(arranged.sections.count == 1)
        #expect(arranged.sections.first?.title == nil)
        #expect(arrangement([]).sections.isEmpty)
    }

    @Test("Folders with the same basename remain separate and preserve row ordering")
    func duplicateFolderNames() {
        let results = [
            result("second-old", path: "/work/second/app", updated: 100),
            result("first", path: "/work/first/app", updated: 200),
            result("second-new", path: "/work/second/app", updated: 300),
            result("no-folder", path: "", updated: 400)
        ]
        let arranged = arrangement(results, grouping: .folder, sort: .updatedAt, direction: .descending)
        let folders = arranged.sections.filter { $0.title == "app" }

        #expect(folders.count == 2)
        #expect(Set(folders.map(\.id)).count == 2)
        #expect(folders.map(\.subtitle) == ["/work/first/app", "/work/second/app"])
        #expect(folders.last?.results.map(\.id) == ["second-new", "second-old"])
        #expect(arranged.sections.contains { $0.title == "No folder" })
        #expect(Set(arranged.results.map(\.id)) == Set(results.map(\.id)))
        #expect(arranged.results.count == results.count)
    }

    @Test("Projects combine roots and explicit assignments, put pins first, and retain projectless chats")
    func projectMembership() throws {
        let state = try CodexDesktopState(data: Data(#"""
        {
            "local-projects": {
                "project-a": {"id":"project-a", "name":"Alpha", "rootPaths":["/work/alpha"]},
                "project-z": {"id":"project-z", "name":"Zebra", "rootPaths":["/work/zebra", "/elsewhere/zebra"]}
            },
            "pinned-project-ids": ["project-z"],
            "thread-project-assignments": {"assigned":{"projectKind":"local", "projectId":"project-z"}},
            "projectless-thread-ids": ["projectless"]
        }
        """#.utf8))
        let results = [
            result("alpha", path: "/work/alpha/Sources", updated: 100),
            result("root-one", path: "/work/zebra", updated: 200),
            result("root-two", path: "/elsewhere/zebra/child", updated: 300),
            result("assigned", path: "/scratch/worktree", updated: 400),
            result("projectless", path: "/work/alpha", updated: 500)
        ]
        let arranged = arrangement(results, grouping: .project, sort: .updatedAt, direction: .ascending, desktopState: state)

        #expect(arranged.sections.map(\.title) == ["Zebra", "Alpha", "No project"])
        #expect(arranged.sections.first?.isPinned == true)
        #expect(arranged.sections.first?.results.map(\.id) == ["root-one", "root-two", "assigned"])
        #expect(arranged.sections.last?.results.map(\.id) == ["projectless"])
        #expect(arranged.results.count == results.count)
        #expect(state.projectName(for: results[3].thread) == "Zebra")
        #expect(state.projectName(for: results[4].thread) == "No project")
        #expect(state.projectName(for: result("fallback", path: "/work/unmatched").thread) == "unmatched")
    }

    @Test("Unrecognized canonical projects retain distinct identities")
    func unknownProjectIDs() {
        let results = [
            result("first", path: "/work/app", projectID: "unknown-one"),
            result("second", path: "/work/app", projectID: "unknown-two"),
            result("first-other-root", path: "/elsewhere/app", projectID: "unknown-one")
        ]
        let arranged = arrangement(results, grouping: .project)

        #expect(arranged.sections.count == 2)
        #expect(Set(arranged.sections.map(\.id)).count == 2)
        #expect(arranged.sections.map(\.title) == ["Unknown project", "Unknown project"])
        #expect(arranged.sections.first?.results.map(\.id) == ["first", "first-other-root"])
    }

    @Test("Day groups respect local midnight across a daylight saving change")
    func localDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let results = [
            result("march-9", updated: try timestamp("2024-03-10T07:30:00Z")),
            result("march-10-early", updated: try timestamp("2024-03-10T08:30:00Z")),
            result("march-10-late", updated: try timestamp("2024-03-11T06:30:00Z")),
            result("march-11", updated: try timestamp("2024-03-11T07:30:00Z"))
        ]
        let ascending = arrangement(results, grouping: .day, sort: .updatedAt, direction: .ascending, calendar: calendar)
        let descending = arrangement(results, grouping: .day, sort: .updatedAt, direction: .descending, calendar: calendar)

        #expect(ascending.sections.map { $0.results.map(\.id) } == [["march-9"], ["march-10-early", "march-10-late"], ["march-11"]])
        #expect(descending.sections.map { $0.results.map(\.id) } == [["march-11"], ["march-10-late", "march-10-early"], ["march-9"]])
        #expect(Set(ascending.sections.map(\.id)) == Set(descending.sections.map(\.id)))
    }

    @Test("Day titles use weekdays within the last seven local calendar days")
    func relativeDayTitles() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        calendar.locale = Locale(identifier: "en_US")
        let results = [
            result("older", updated: try timestamp("2024-03-04T08:30:00Z")),
            result("first-recent", updated: try timestamp("2024-03-05T08:30:00Z")),
            result("saturday", updated: try timestamp("2024-03-09T08:30:00Z")),
            result("yesterday", updated: try timestamp("2024-03-10T08:30:00Z")),
            result("today", updated: try timestamp("2024-03-11T07:30:00Z")),
            result("tomorrow", updated: try timestamp("2024-03-12T07:30:00Z"))
        ]
        let arranged = arrangement(
            results, grouping: .day, sort: .updatedAt, direction: .descending,
            calendar: calendar, referenceDate: Date(timeIntervalSince1970: try timestamp("2024-03-11T09:00:00Z"))
        )

        #expect(arranged.sections.map(\.title) == ["March 12, 2024", "Today", "Yesterday", "Saturday", "Tuesday", "March 4, 2024"])
        var labels = DayLabelFormatter(calendar: calendar, referenceDate: Date(timeIntervalSince1970: try timestamp("2024-03-11T09:00:00Z")))
        for section in arranged.sections {
            let result = try #require(section.results.first)
            #expect(labels.label(for: result.thread.updatedAt) == section.title)
            #expect(labels.label(for: result.thread.updatedAt) == section.title)
        }

        calendar.locale = Locale(identifier: "de_DE")
        let localized = arrangement(
            [results[2]], grouping: .day, calendar: calendar,
            referenceDate: Date(timeIntervalSince1970: try timestamp("2024-03-11T09:00:00Z"))
        )
        #expect(localized.sections.first?.title == "Samstag")
    }

    @Test("Day grouping follows created dates when selected and updated dates for Recommended")
    func dayDateField() {
        let results = [
            result("first", created: 0, updated: 172_800),
            result("second", created: 86_400, updated: 172_900)
        ]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let created = arrangement(results, grouping: .day, sort: .createdAt, direction: .ascending, calendar: calendar)
        let recommended = arrangement(results, grouping: .day, calendar: calendar)

        #expect(created.sections.count == 2)
        #expect(created.results.map(\.id) == ["first", "second"])
        #expect(recommended.sections.count == 1)
        #expect(recommended.results == results)
    }

    private func arrangement(
        _ results: [ThreadSearchResult], grouping: ThreadGrouping = .none, sort: ThreadSort = .automatic,
        direction: ThreadSortDirection = .descending, desktopState: CodexDesktopState = .init(), calendar: Calendar = .current,
        referenceDate: Date = .now
    ) -> ThreadListArrangement {
        ThreadListArrangement(results: results, grouping: grouping, sort: sort, direction: direction, desktopState: desktopState, calendar: calendar, referenceDate: referenceDate)
    }

    private func result(
        _ id: String, path: String = "/work/app", projectID: String? = nil,
        created: TimeInterval = 0, updated: TimeInterval = 0
    ) -> ThreadSearchResult {
        ThreadSearchResult(
            thread: ChatThread(
                id: id, title: id, preview: "Preview \(id)", workingDirectory: path,
                createdAt: Date(timeIntervalSince1970: created), updatedAt: Date(timeIntervalSince1970: updated),
                isArchived: false, projectID: projectID
            ),
            excerpt: "Excerpt \(id)", matchKind: .content
        )
    }

    private func timestamp(_ text: String) throws -> TimeInterval {
        try #require(ISO8601DateFormatter().date(from: text)).timeIntervalSince1970
    }
}
