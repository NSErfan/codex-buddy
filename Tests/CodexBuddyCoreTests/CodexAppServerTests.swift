import Foundation
import XCTest
@testable import CodexBuddyCore

final class CodexAppServerTests: XCTestCase {
    func testReadsArchivedThreadsAndEveryMessagePage() async throws {
        let helper = try makeHelper(mode: "paginated")
        defer { try? FileManager.default.removeItem(at: helper.deletingLastPathComponent()) }
        let source = CodexAppServer(executableURL: helper)
        let threads = try await source.threads()
        XCTAssertEqual(threads.count, 2)
        XCTAssertEqual(threads.filter(\.isArchived).count, 1)
        XCTAssertEqual(threads.first?.model, "gpt-6.1-terra")
        XCTAssertEqual(threads.first?.reasoningEffort, "high")
        let messages = try await source.messages(for: Self.activeID)
        XCTAssertEqual(messages.map(\.role), [.user, .assistant])
        XCTAssertEqual(messages.map(\.text), ["First message", "Second page — 完成"])
        XCTAssertEqual(Set(messages.map(\.id)).count, 2)
        await source.shutdown()
    }

    func testFallsBackToLegacyHistoryWithoutStartingAThread() async throws {
        let helper = try makeHelper(mode: "legacy")
        defer { try? FileManager.default.removeItem(at: helper.deletingLastPathComponent()) }
        let source = CodexAppServer(executableURL: helper)
        let messages = try await source.messages(for: Self.activeID)
        XCTAssertEqual(messages.map(\.text), ["Legacy message"])
        await source.shutdown()
    }

    func testChatActionsUseCodexManagementMethods() async throws {
        let helper = try makeHelper(mode: "management")
        defer { try? FileManager.default.removeItem(at: helper.deletingLastPathComponent()) }
        let source = CodexAppServer(executableURL: helper)
        try await source.setArchived(true, threadID: Self.activeID)
        try await source.setArchived(false, threadID: Self.activeID)
        try await source.delete(threadID: Self.activeID)
        do {
            try await source.delete(threadID: "not-a-uuid")
            XCTFail("Invalid chat identifiers must not reach Codex")
        } catch CodexAppServerError.invalidThreadID {
        }
        await source.shutdown()
    }

    func testWriterConflictExplainsWhyTheActionCannotProceed() async throws {
        let helper = try makeHelper(mode: "management-locked")
        defer { try? FileManager.default.removeItem(at: helper.deletingLastPathComponent()) }
        let source = CodexAppServer(executableURL: helper)
        do {
            try await source.setArchived(true, threadID: Self.activeID)
            XCTFail("A writer conflict must stop the action")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Codex is still using this chat"))
            XCTAssertTrue(error.localizedDescription.contains("Codex’s chat list"))
        }
        await source.shutdown()
    }

    func testDisconnectedActionReportsAnUnconfirmedOutcome() async throws {
        let helper = try makeHelper(mode: "management-disconnect")
        defer { try? FileManager.default.removeItem(at: helper.deletingLastPathComponent()) }
        let source = CodexAppServer(executableURL: helper)
        do {
            try await source.delete(threadID: Self.activeID)
            XCTFail("A disconnected action must report an unknown outcome")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("didn’t confirm"))
            XCTAssertTrue(error.localizedDescription.contains("Refresh"))
        }
        await source.shutdown()
    }

    func testTimeoutClosesAnUnresponsiveHelper() async throws {
        let helper = try makeHelper(mode: "silent")
        defer { try? FileManager.default.removeItem(at: helper.deletingLastPathComponent()) }
        let process = try JSONRPCProcess(executableURL: helper, arguments: [], environment: ProcessInfo.processInfo.environment, timeout: 0.1)
        do {
            _ = try await process.request("initialize", params: [:])
            XCTFail("An unresponsive helper should time out")
        } catch CodexAppServerError.timedOut {
        }
        process.close()
    }

    func testCancellingARequestResumesItsWaiter() async throws {
        let helper = try makeHelper(mode: "silent")
        defer { try? FileManager.default.removeItem(at: helper.deletingLastPathComponent()) }
        let process = try JSONRPCProcess(executableURL: helper, arguments: [], environment: ProcessInfo.processInfo.environment)
        let request = Task { try await process.request("initialize", params: [:]) }
        request.cancel()
        do {
            _ = try await request.value
            XCTFail("A cancelled request should finish with cancellation")
        } catch is CancellationError {
        }
        process.close()
    }

    func testLocalHistoryWhenExplicitlyEnabled() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let threadID = environment["CODEX_BUDDY_TEST_THREAD_ID"] else {
            throw XCTSkip("Set CODEX_BUDDY_TEST_THREAD_ID to opt into a read-only integration check.")
        }
        let source = CodexAppServer()
        let threads = try await source.threads()
        XCTAssertTrue(threads.contains { $0.id == threadID }, "The known local chat should be present")
        let messages = try await source.messages(for: threadID)
        XCTAssertFalse(messages.isEmpty, "The known local chat should have visible messages")
        if let phrase = environment["CODEX_BUDDY_TEST_PHRASE"] {
            XCTAssertTrue(messages.contains { $0.text.contains(phrase) }, "The expected user-visible text should be readable")
        }
        await source.shutdown()
    }

    private static let activeID = "00000000-0000-0000-0000-000000000001"

    private func makeHelper(mode: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("codex-buddy-rpc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let executable = directory.appendingPathComponent("fake-codex")
        let script = """
        #!/usr/bin/python3
        import sys, json, os, time
        mode = '\(mode)'
        for line in sys.stdin:
            request = json.loads(line)
            if 'id' not in request: continue
            if mode == 'silent':
                time.sleep(10)
                continue
            method = request['method']
            params = request.get('params', {})
            response = {'id': request['id']}
            if method == 'initialize':
                response['result'] = {}
            elif mode == 'management-disconnect' and method == 'thread/delete':
                os._exit(0)
            elif mode in ['management', 'management-locked'] and method in ['thread/archive', 'thread/unarchive', 'thread/delete']:
                if params != {'threadId': '00000000-0000-0000-0000-000000000001'}:
                    raise RuntimeError('Wrong management target')
                if mode == 'management-locked':
                    response['error'] = {'code': -32600, 'message': 'thread already has an active writer'}
                else:
                    response['result'] = {}
            elif method == 'thread/list':
                if params.get('useStateDbOnly') is not True:
                    raise RuntimeError('The reader must avoid scan-and-repair')
                archived = params.get('archived', False)
                response['result'] = {'data': [{'id': '00000000-0000-0000-0000-00000000000' + ('2' if archived else '1'), 'name': 'Archived' if archived else 'Active', 'cwd': '/tmp/project', 'preview': 'Preview', 'createdAt': 1, 'updatedAt': 2, 'model': 'gpt-6.1-terra', 'reasoningEffort': 'high'}], 'nextCursor': None}
            elif mode == 'legacy' and method in ['thread/items/list', 'thread/turns/list']:
                response['error'] = {'code': -32601, 'message': 'Method not supported'}
            elif method == 'thread/read':
                response['result'] = {'thread': {'turns': [{'id': 't1', 'items': [{'id': 'm1', 'type': 'agentMessage', 'text': 'Legacy message'}]}]}}
            elif method == 'thread/items/list':
                if params.get('cursor'):
                    response['result'] = {'data': [{'turnId': 't2', 'item': {'id': 'm1', 'type': 'agentMessage', 'text': 'Second page — 完成'}}, {'turnId': 't2', 'item': {'id': 'private', 'type': 'reasoning', 'text': 'Do not index this'}}], 'nextCursor': None}
                else:
                    response['result'] = {'data': [{'turnId': 't1', 'item': {'id': 'm1', 'type': 'userMessage', 'content': [{'type': 'text', 'text': 'First message'}]}}], 'nextCursor': 'page2'}
            else:
                response['error'] = {'code': -32601, 'message': 'Unexpected method; no mutation is allowed'}
            notification = json.dumps({'method': 'thread/status/changed', 'params': {}}) + '\\n'
            data = (notification + json.dumps(response) + '\\n').encode()
            midpoint = len(data) // 2
            os.write(1, data[:midpoint])
            os.write(1, data[midpoint:])
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        return executable
    }
}
