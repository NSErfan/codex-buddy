import Foundation

public struct CodexDesktopState: Sendable {
    public struct Project: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let rootPaths: [String]
        public let isPinned: Bool
    }

    public let projects: [Project]
    private let aliases: [String: String]
    private let assignments: [String: String]
    private let projectlessThreadIDs: Set<String>
    private let workspaceHints: [String: String]
    private let pinnedProjectIDs: Set<String>
    private let canonicalAssignmentsAuthoritative: Bool

    public init() {
        projects = []
        aliases = [:]
        assignments = [:]
        projectlessThreadIDs = []
        workspaceHints = [:]
        pinnedProjectIDs = []
        canonicalAssignmentsAuthoritative = true
    }

    public init(data: Data, homeURL: URL? = nil) throws {
        guard let state = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.coderReadCorrupt)
        }
        let home = Self.resolvedHome(homeURL)
        let migrations = state["app-server-project-id-by-legacy-project-id-by-host"] as? [String: [String: String]] ?? [:]
        aliases = migrations["local:\(home.path)"] ?? [:]
        let assignmentMigrations = state["app-server-projects-migration-by-host"] as? [String: [String: Any]] ?? [:]
        canonicalAssignmentsAuthoritative = assignmentMigrations["local:\(home.path)"]?["threadAssignmentsMigrated"] as? Bool == true
        pinnedProjectIDs = Self.pinnedIDs(in: state, aliases: aliases)
        projects = Self.readProjects(in: state, aliases: aliases, pinnedIDs: pinnedProjectIDs)
        assignments = Self.readAssignments(in: state)
        projectlessThreadIDs = Set(state["projectless-thread-ids"] as? [String] ?? [])
        workspaceHints = state["thread-workspace-root-hints"] as? [String: String] ?? [:]
    }

    public static func load(homeURL: URL? = nil) throws -> Self {
        let url = resolvedHome(homeURL).appendingPathComponent(".codex-global-state.json")
        do {
            return try Self(data: Data(contentsOf: url), homeURL: homeURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Self()
        }
    }

    public func project(for thread: ChatThread) -> Project? {
        if let projectID = thread.projectID, !projectID.isEmpty {
            return assignedProject(projectID)
        }
        if thread.isProjectAssignmentKnown, canonicalAssignmentsAuthoritative { return nil }
        if projectlessThreadIDs.contains(thread.id) { return nil }
        if let projectID = assignments[thread.id] { return assignedProject(projectID) }
        if let hint = workspaceHints[thread.id], let project = matchingProject(path: hint) {
            return project
        }
        return matchingProject(path: thread.workingDirectory)
    }

    public func isProjectless(_ thread: ChatThread) -> Bool {
        if let projectID = thread.projectID, !projectID.isEmpty { return false }
        if thread.isProjectAssignmentKnown, canonicalAssignmentsAuthoritative { return true }
        return projectlessThreadIDs.contains(thread.id)
    }

    public func projectName(for thread: ChatThread) -> String {
        if let project = project(for: thread) { return project.name }
        return isProjectless(thread) ? "No project" : thread.projectName
    }

    private func assignedProject(_ projectID: String) -> Project {
        let id = aliases[projectID] ?? projectID
        return projects.first { $0.id == id } ?? Project(
            id: id, name: "Unknown project", rootPaths: [], isPinned: pinnedProjectIDs.contains(id)
        )
    }

    private func matchingProject(path: String) -> Project? {
        guard let path = Self.normalizedPath(path) else { return nil }
        return projects.flatMap { project in
            project.rootPaths.compactMap { root -> (Project, Int)? in
                guard path == root || path.hasPrefix(root == "/" ? root : root + "/") else { return nil }
                return (project, root.count)
            }
        }.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.id < $1.0.id
        }.first?.0
    }

    private static func resolvedHome(_ homeURL: URL?) -> URL {
        if let homeURL { return homeURL.standardizedFileURL }
        if let path = ProcessInfo.processInfo.environment["CODEX_HOME"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
    }

    private static func pinnedIDs(in state: [String: Any], aliases: [String: String]) -> Set<String> {
        let ids = state["pinned-project-ids"] as? [String] ?? []
        return Set(ids.map { aliases[$0] ?? $0 })
    }

    private static func readProjects(
        in state: [String: Any], aliases: [String: String], pinnedIDs: Set<String>
    ) -> [Project] {
        let entries = state["local-projects"] as? [String: Any] ?? [:]
        let writableRoots = state["project-writable-roots"] as? [String: [[String: Any]]] ?? [:]
        var projects: [String: Project] = [:]
        for key in entries.keys.sorted() {
            guard let entry = entries[key] as? [String: Any],
                  let name = entry["name"] as? String, !name.isEmpty else { continue }
            let legacyID = entry["id"] as? String ?? key
            let id = aliases[legacyID] ?? legacyID
            let roots = (entry["rootPaths"] as? [String] ?? []) + (writableRoots[legacyID] ?? []).compactMap {
                $0["kind"] as? String == "local" ? $0["path"] as? String : nil
            }
            let paths = Set(roots.compactMap(normalizedPath))
            projects[id] = Project(id: id, name: name, rootPaths: paths.sorted(), isPinned: pinnedIDs.contains(id))
        }
        return projects.values.sorted { $0.id < $1.id }
    }

    private static func readAssignments(in state: [String: Any]) -> [String: String] {
        let entries = state["thread-project-assignments"] as? [String: Any] ?? [:]
        return entries.reduce(into: [:]) { assignments, entry in
            guard let value = entry.value as? [String: Any], value["projectKind"] as? String == "local",
                  let id = value["projectId"] as? String, !id.isEmpty else { return }
            assignments[entry.key] = id
        }
    }

    private static func normalizedPath(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
    }
}
