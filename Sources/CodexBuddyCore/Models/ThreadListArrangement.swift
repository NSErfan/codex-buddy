import Foundation

public struct ThreadListArrangement: Sendable {
    public let sections: [ThreadListSection]

    public var results: [ThreadSearchResult] { sections.flatMap(\.results) }

    public init(
        results: [ThreadSearchResult],
        grouping: ThreadGrouping,
        sort: ThreadSort,
        direction: ThreadSortDirection,
        desktopState: CodexDesktopState = .init(),
        calendar: Calendar = .current,
        referenceDate: Date = .now
    ) {
        let ordered = Self.sorted(results, by: sort, direction: direction)
        switch grouping {
        case .none:
            sections = ordered.isEmpty ? [] : [ThreadListSection(id: "all", title: nil, results: ordered)]
        case .folder, .project:
            sections = Self.namedSections(ordered, grouping: grouping, desktopState: desktopState)
        case .day:
            sections = Self.daySections(ordered, sort: sort, direction: direction, calendar: calendar, referenceDate: referenceDate)
        }
    }

    private static func sorted(_ results: [ThreadSearchResult], by sort: ThreadSort, direction: ThreadSortDirection) -> [ThreadSearchResult] {
        guard sort != .automatic else { return results }
        return results.sorted { first, second in
            let firstDate = date(for: first.thread, sort: sort)
            let secondDate = date(for: second.thread, sort: sort)
            if firstDate == secondDate { return first.id < second.id }
            return direction == .ascending ? firstDate < secondDate : firstDate > secondDate
        }
    }

    private static func namedSections(
        _ results: [ThreadSearchResult],
        grouping: ThreadGrouping,
        desktopState: CodexDesktopState
    ) -> [ThreadListSection] {
        let groups = Dictionary(grouping: results) { result in
            group(for: result.thread, grouping: grouping, desktopState: desktopState)
        }
        return groups.keys.sorted().map { key in
            ThreadListSection(id: key.id, title: key.title, subtitle: key.subtitle, isPinned: key.isPinned, results: groups[key] ?? [])
        }
    }

    private static func group(for thread: ChatThread, grouping: ThreadGrouping, desktopState: CodexDesktopState) -> NamedGroup {
        if grouping == .project, let project = desktopState.project(for: thread) {
            return NamedGroup(
                id: "project:id:\(project.id)", title: project.name,
                subtitle: project.rootPaths.isEmpty ? project.id : project.rootPaths.joined(separator: " · "),
                isPinned: project.isPinned
            )
        }
        if grouping == .project, desktopState.isProjectless(thread) {
            return NamedGroup(id: "project:none", title: "No project")
        }
        guard !thread.workingDirectory.isEmpty else {
            return NamedGroup(id: "\(grouping.rawValue):none", title: grouping == .folder ? "No folder" : "No project")
        }
        let path = thread.workingDirectory
        let name = URL(fileURLWithPath: path).lastPathComponent
        return NamedGroup(id: "\(grouping.rawValue):path:\(path)", title: name.isEmpty ? path : name, subtitle: path)
    }

    private static func daySections(
        _ results: [ThreadSearchResult],
        sort: ThreadSort,
        direction: ThreadSortDirection,
        calendar: Calendar,
        referenceDate: Date
    ) -> [ThreadListSection] {
        let groups = Dictionary(grouping: results) { calendar.startOfDay(for: date(for: $0.thread, sort: sort)) }
        let ascending = sort != .automatic && direction == .ascending
        let days = groups.keys.sorted { ascending ? $0 < $1 : $0 > $1 }
        var labels = DayLabelFormatter(calendar: calendar, referenceDate: referenceDate)
        return days.map { day in
            return ThreadListSection(
                id: "day:\(day.timeIntervalSince1970)", title: labels.label(for: day), results: groups[day] ?? []
            )
        }
    }

    private static func date(for thread: ChatThread, sort: ThreadSort) -> Date {
        sort == .createdAt ? thread.createdAt : thread.updatedAt
    }

    private struct NamedGroup: Hashable, Comparable {
        let id: String
        let title: String
        var subtitle: String? = nil
        var isPinned = false

        static func < (lhs: NamedGroup, rhs: NamedGroup) -> Bool {
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            let pathOrder = (lhs.subtitle ?? "").localizedStandardCompare(rhs.subtitle ?? "")
            if pathOrder != .orderedSame { return pathOrder == .orderedAscending }
            return lhs.id < rhs.id
        }
    }
}
