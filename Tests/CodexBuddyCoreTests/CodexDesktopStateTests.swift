import Foundation
import Testing
@testable import CodexBuddyCore

@Suite("Codex desktop project metadata")
struct CodexDesktopStateTests {
    @Test("Configured roots match descendants using the longest complete path")
    func projectRoots() throws {
        let state = try makeState([
            "local-projects": [
                "parent": ["name": "Parent", "rootPaths": ["/work/app/"]],
                "child": ["name": "Child", "rootPaths": ["/work/app/packages/ui"]]
            ]
        ])

        #expect(state.project(for: makeThread(path: "/work/app/Sources"))?.id == "parent")
        #expect(state.project(for: makeThread(path: "/work/app/packages/ui/Views"))?.id == "child")
        #expect(state.project(for: makeThread(path: "/work/app/../app/Sources"))?.id == "parent")
        #expect(state.project(for: makeThread(path: "/work/application")) == nil)
        #expect(state.project(for: makeThread(path: "")) == nil)
    }

    @Test("Explicit project assignment takes priority over working directory")
    func assignedProject() throws {
        let state = try makeState([
            "local-projects": [
                "assigned": ["name": "Assigned", "rootPaths": ["/work/assigned"]],
                "directory": ["name": "Directory", "rootPaths": ["/work/current"]]
            ],
            "thread-project-assignments": ["thread": ["projectKind": "local", "projectId": "assigned"]]
        ])

        #expect(state.project(for: makeThread(path: "/work/current"))?.id == "assigned")
    }

    @Test("Projectless chats stay projectless even when they execute inside a configured root")
    func projectlessChats() throws {
        let state = try makeState([
            "local-projects": ["project": ["name": "Project", "rootPaths": ["/work/app"]]],
            "thread-project-assignments": ["thread": ["projectKind": "local", "projectId": "project"]],
            "projectless-thread-ids": ["thread"]
        ])
        let thread = makeThread(path: "/work/app")

        #expect(state.project(for: thread) == nil)
        #expect(state.isProjectless(thread))
    }

    @Test("Canonical history assignment overrides stale desktop projectless flags")
    func canonicalAssignment() throws {
        let state = try makeState([
            "local-projects": ["legacy": ["name": "Project", "rootPaths": ["/work/app"]]],
            "projectless-thread-ids": ["thread"],
            "app-server-project-id-by-legacy-project-id-by-host": [
                "local:/test/codex": ["legacy": "canonical"]
            ]
        ])
        let thread = makeThread(path: "/other", projectID: "canonical")

        #expect(state.project(for: thread)?.name == "Project")
        #expect(state.project(for: thread)?.id == "canonical")
        #expect(!state.isProjectless(thread))
    }

    @Test("Canonical projectless history assignment overrides desktop assignments and root inference")
    func canonicalProjectlessAssignment() throws {
        let state = try makeState([
            "local-projects": ["project": ["name": "Project", "rootPaths": ["/work/app"]]],
            "thread-project-assignments": ["thread": ["projectKind": "local", "projectId": "project"]],
            "thread-workspace-root-hints": ["thread": "/work/app"],
            "app-server-projects-migration-by-host": [
                "local:/test/codex": ["projectsMigrated": true, "threadAssignmentsMigrated": true]
            ]
        ])
        var thread = makeThread(path: "/work/app/Sources")
        #expect(state.project(for: thread)?.id == "project")

        thread.isProjectAssignmentKnown = true

        #expect(state.project(for: thread) == nil)
        #expect(state.isProjectless(thread))

        thread.projectID = "project"
        #expect(state.project(for: thread)?.id == "project")
        #expect(!state.isProjectless(thread))
    }

    @Test("Incomplete membership migration preserves legacy assignments despite canonical nulls")
    func incompleteAssignmentMigration() throws {
        let state = try makeState([
            "local-projects": ["project": ["name": "Project", "rootPaths": ["/work/app"]]],
            "thread-project-assignments": ["assigned": ["projectKind": "local", "projectId": "project"]],
            "thread-workspace-root-hints": ["hint": "/work/app"],
            "projectless-thread-ids": ["projectless"],
            "pinned-project-ids": ["project"],
            "app-server-projects-migration-by-host": [
                "local:/test/codex": ["projectsMigrated": true, "threadAssignmentsMigrated": false]
            ]
        ])
        let assigned = makeThread(path: "/other", isProjectAssignmentKnown: true, id: "assigned")
        let hinted = makeThread(path: "/worktrees/app", isProjectAssignmentKnown: true, id: "hint")
        let inferred = makeThread(path: "/work/app/Sources", isProjectAssignmentKnown: true, id: "root")
        let projectless = makeThread(path: "/work/app", isProjectAssignmentKnown: true, id: "projectless")

        #expect(state.project(for: assigned)?.id == "project")
        #expect(state.project(for: assigned)?.isPinned == true)
        #expect(!state.isProjectless(assigned))
        #expect(state.project(for: hinted)?.id == "project")
        #expect(state.project(for: inferred)?.id == "project")
        #expect(state.project(for: projectless) == nil)
        #expect(state.isProjectless(projectless))
    }

    @Test("Older desktop metadata without migration markers still owns legacy assignments")
    func legacyDesktopAssignments() throws {
        let state = try makeState([
            "local-projects": ["project": ["name": "Project", "rootPaths": ["/work/app"]]],
            "thread-project-assignments": ["thread": ["projectKind": "local", "projectId": "project"]]
        ])
        let thread = makeThread(path: "/other", isProjectAssignmentKnown: true)

        #expect(state.project(for: thread)?.id == "project")
        #expect(!state.isProjectless(thread))
    }

    @Test("A completed membership migration on another host does not supersede local assignments")
    func assignmentMigrationHostIsolation() throws {
        let state = try makeState([
            "local-projects": ["project": ["name": "Project", "rootPaths": ["/work/app"]]],
            "thread-project-assignments": ["thread": ["projectKind": "local", "projectId": "project"]],
            "app-server-projects-migration-by-host": [
                "local:/other/codex": ["threadAssignmentsMigrated": true]
            ]
        ])
        let thread = makeThread(path: "/other", isProjectAssignmentKnown: true)

        #expect(state.project(for: thread)?.id == "project")
        #expect(!state.isProjectless(thread))
    }

    @Test("An empty metadata snapshot honors explicit canonical projectless membership")
    func emptyCanonicalMembership() {
        let state = CodexDesktopState()
        let thread = makeThread(path: "/work/app", isProjectAssignmentKnown: true)

        #expect(state.project(for: thread) == nil)
        #expect(state.isProjectless(thread))
    }

    @Test("Pinned project membership follows canonical migration and ignores display order")
    func pinnedProjects() throws {
        let state = try makeState([
            "local-projects": [
                "legacy": ["name": "Legacy", "rootPaths": ["/legacy"]],
                "unified": ["name": "Unified", "rootPaths": ["/unified"]],
                "other": ["name": "Other", "rootPaths": ["/other"]]
            ],
            "pinned-project-ids": ["legacy"],
            "electron-persisted-atom-state": [
                "unified-sidebar-pinned-order-v1": ["codex:project:unified", "chatgpt:project:other"]
            ],
            "app-server-project-id-by-legacy-project-id-by-host": [
                "local:/test/codex": ["legacy": "canonical"]
            ]
        ])

        #expect(state.project(for: makeThread(path: "/legacy"))?.id == "canonical")
        #expect(state.project(for: makeThread(path: "/legacy"))?.isPinned == true)
        #expect(state.project(for: makeThread(path: "/unified"))?.isPinned == false)
        #expect(state.project(for: makeThread(path: "/other"))?.isPinned == false)
    }

    @Test("Unpinning the last project clears membership despite stale unified display order")
    func stalePinnedDisplayOrder() throws {
        let state = try makeState([
            "local-projects": ["project": ["name": "Project", "rootPaths": ["/work/app"]]],
            "pinned-project-ids": [],
            "electron-persisted-atom-state": [
                "unified-sidebar-pinned-order-v1": ["codex:project:project"]
            ]
        ])

        #expect(state.project(for: makeThread(path: "/work/app"))?.isPinned == false)
    }

    @Test("Unknown assigned projects keep their identity instead of inheriting a directory project")
    func unknownProject() throws {
        let state = try makeState([
            "local-projects": ["directory": ["name": "Directory", "rootPaths": ["/work/app"]]],
            "thread-project-assignments": ["thread": ["projectKind": "local", "projectId": "unknown"]],
            "pinned-project-ids": ["unknown"]
        ])
        let project = state.project(for: makeThread(path: "/work/app"))

        #expect(project?.id == "unknown")
        #expect(project?.name == "Unknown project")
        #expect(project?.rootPaths == [])
        #expect(project?.isPinned == true)
    }

    @Test("Workspace hints resolve worktree chats before directory inference")
    func workspaceHints() throws {
        let state = try makeState([
            "local-projects": ["main": ["name": "Main", "rootPaths": ["/work/main"]]],
            "thread-workspace-root-hints": ["thread": "/work/main"]
        ])

        #expect(state.project(for: makeThread(path: "/codex/worktrees/123/main"))?.id == "main")
    }

    @Test("Custom home isolates migration aliases from other Codex hosts")
    func hostIsolation() throws {
        let state = try makeState([
            "local-projects": ["legacy": ["name": "Project", "rootPaths": ["/work/app"]]],
            "app-server-project-id-by-legacy-project-id-by-host": [
                "local:/other/codex": ["legacy": "other-host-project"]
            ]
        ])

        #expect(state.projects.first?.id == "legacy")
    }

    @Test("Missing desktop metadata is empty and malformed JSON remains diagnosable")
    func unavailableMetadata() throws {
        let missingHome = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        #expect(try CodexDesktopState.load(homeURL: missingHome).projects.isEmpty)
        #expect(CodexDesktopState().project(for: makeThread(path: "/work/app")) == nil)
        #expect(throws: (any Error).self) { try CodexDesktopState(data: Data("{".utf8)) }
        #expect(throws: (any Error).self) { try CodexDesktopState(data: Data("[]".utf8)) }
    }

    @Test("Read-only loading respects an explicit Codex home")
    func loadsCustomHome() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(".codex-global-state.json")
        let data = try JSONSerialization.data(withJSONObject: [
            "local-projects": ["project": ["name": "Custom", "rootPaths": ["/custom"]]]
        ])
        try data.write(to: url)

        let state = try CodexDesktopState.load(homeURL: directory)

        #expect(state.projects.first?.name == "Custom")
        #expect(try Data(contentsOf: url) == data)
    }

    @Test("Malformed optional entries do not hide other valid projects")
    func partialMetadata() throws {
        let state = try makeState([
            "local-projects": [
                "valid": ["name": "Valid", "rootPaths": ["/valid", "relative/path"]],
                "invalid": "invalid",
                "unnamed": ["rootPaths": ["/unnamed"]]
            ],
            "thread-project-assignments": ["thread": "invalid"]
        ])

        #expect(state.projects.count == 1)
        #expect(state.projects.first?.rootPaths == ["/valid"])
        #expect(state.project(for: makeThread(path: "/valid"))?.id == "valid")
    }

    private func makeState(_ object: [String: Any]) throws -> CodexDesktopState {
        try CodexDesktopState(
            data: JSONSerialization.data(withJSONObject: object),
            homeURL: URL(fileURLWithPath: "/test/codex", isDirectory: true)
        )
    }

    private func makeThread(
        path: String, projectID: String? = nil, isProjectAssignmentKnown: Bool = false, id: String = "thread"
    ) -> ChatThread {
        ChatThread(
            id: id, title: "Chat", preview: "", workingDirectory: path,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            isArchived: false, projectID: projectID, isProjectAssignmentKnown: isProjectAssignmentKnown
        )
    }
}
