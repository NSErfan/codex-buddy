import Foundation
import Darwin

public struct LocalWorkMetadataProvider: WorkMetadataProviding {
    public typealias Runner = @Sendable (_ executable: String, _ arguments: [String], _ timeout: TimeInterval) async throws -> Data
    private let runner: Runner
    private let jiraSite: String?
    private let timeout: TimeInterval

    public init(jiraSite: String? = nil, timeout: TimeInterval = 20, runner: @escaping Runner = { try await LocalWorkMetadataProvider.run($0, $1, $2) }) {
        self.jiraSite = jiraSite
        self.timeout = max(0.1, timeout)
        self.runner = runner
    }

    public func metadata(for reference: WorkReference) async throws -> WorkMetadata {
        let validated = try WorkReference.parse(reference.url, kind: reference.kind)
        guard validated == reference else { throw ProviderError.invalidReference }
        switch reference.kind {
        case .jira:
            let host = URLComponents(string: reference.url)!.host!
            let data = try await runner("twg", ["jira", "workitem", "get", reference.key, "--site", host, "--fields", "summary,status,assignee", "-o", "json", "--output-summary", "none"], timeout)
            return try jiraMetadata(data, reference: reference)
        case .pullRequest:
            let data = try await runner("gh", ["pr", "view", reference.url, "--json", "title,state,isDraft,body,headRefName,url,number"], timeout)
            return try pullRequestMetadata(data, reference: reference)
        }
    }

    private func jiraMetadata(_ data: Data, reference: WorkReference) throws -> WorkMetadata {
        guard let payload = try? JSONDecoder().decode(JiraPayload.self, from: data), payload.data.count == 1, let item = payload.data.first,
              item.key?.uppercased() == reference.key, let title = item.summary, let status = item.status?.name else { throw ProviderError.invalidResponse }
        return WorkMetadata(reference: reference, title: title, status: status, statusCategory: item.status?.statusCategory?.key ?? "unknown", assignee: item.assignee?.displayName)
    }

    private func pullRequestMetadata(_ data: Data, reference: WorkReference) throws -> WorkMetadata {
        guard let item = try? JSONDecoder().decode(PullRequestPayload.self, from: data),
              let returned = try? WorkReference.parse(item.url, kind: .pullRequest), returned == reference else { throw ProviderError.invalidResponse }
        let state = item.isDraft && item.state.uppercased() == "OPEN" ? "Draft" : item.state.capitalized
        let candidates = WorkLinkDetector.detectPullRequest(title: item.title, branch: item.headRefName, body: item.body, jiraSite: jiraSite)
        return WorkMetadata(reference: reference, title: item.title, status: state, statusCategory: state.lowercased(), jiraCandidates: candidates)
    }

    public enum ProviderError: LocalizedError {
        case invalidReference, executableMissing(String), timedOut, commandFailed, authenticationRequired, invalidResponse, outputTooLarge
        public var errorDescription: String? {
            switch self {
            case .invalidReference: return "The work reference is invalid."
            case .executableMissing(let name): return "Install \(name) and ensure it is available on PATH."
            case .timedOut: return "The metadata request timed out."
            case .commandFailed: return "The metadata request failed. Check your connection and access."
            case .authenticationRequired: return "The local CLI needs authentication or access to this item."
            case .invalidResponse: return "The metadata service returned an unexpected response."
            case .outputTooLarge: return "The metadata response was too large."
            }
        }
    }

    private struct JiraPayload: Decodable {
        let data: [Item]
        struct Item: Decodable {
            let key: String?
            let summary: String?
            let status: Status?
            let assignee: Assignee?
        }
        struct Status: Decodable { let name: String?; let statusCategory: Category? }
        struct Category: Decodable { let key: String? }
        struct Assignee: Decodable { let displayName: String? }
    }

    private struct PullRequestPayload: Decodable {
        let title: String
        let state: String
        let isDraft: Bool
        let body: String
        let headRefName: String
        let url: String
    }

    public static func run(_ name: String, _ arguments: [String], _ timeout: TimeInterval) async throws -> Data {
        let control = ProcessControl()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    do { continuation.resume(returning: try runProcess(name, arguments, timeout, control: control)) }
                    catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: {
            control.cancel()
        }
    }

    private static func runProcess(_ name: String, _ arguments: [String], _ timeout: TimeInterval, control: ProcessControl) throws -> Data {
        guard !control.cancelled else { throw CancellationError() }
        guard let executable = executablePath(name) else { throw ProviderError.executableMissing(name) }
        let child = try spawn(executable, arguments: arguments)
        let output = CapturedOutput()
        let errors = CapturedOutput()
        let readers = DispatchGroup()
        for (descriptor, buffer) in [(child.stdout, output), (child.stderr, errors)] {
            readers.enter()
            DispatchQueue.global(qos: .utility).async {
                drain(descriptor, into: buffer, control: control)
                readers.leave()
            }
        }
        let outcome = waitForChild(child.pid, timeout: timeout, control: control)
        if outcome.cancelled || outcome.timedOut { kill(-child.pid, SIGKILL) }
        if readers.wait(timeout: .now() + 0.5) == .timedOut {
            kill(-child.pid, SIGKILL)
            control.stopReading()
            readers.wait()
        }
        if outcome.cancelled { throw CancellationError() }
        if outcome.timedOut { throw ProviderError.timedOut }
        if output.exceededLimit { throw ProviderError.outputTooLarge }
        guard outcome.succeeded else {
            let error = String(decoding: errors.data, as: UTF8.self).lowercased()
            if error.contains("auth") || error.contains("unauthorized") || error.contains("forbidden") || error.contains("401") || error.contains("403") { throw ProviderError.authenticationRequired }
            throw ProviderError.commandFailed
        }
        return output.data
    }

    private static func spawn(_ executable: String, arguments: [String]) throws -> Child {
        var stdout: [Int32] = [0, 0]
        var stderr: [Int32] = [0, 0]
        guard pipe(&stdout) == 0 else { throw ProviderError.commandFailed }
        guard pipe(&stderr) == 0 else { close(stdout[0]); close(stdout[1]); throw ProviderError.commandFailed }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
            close(stdout[1]); close(stderr[1])
        }
        guard posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0 else {
            close(stdout[0]); close(stderr[0])
            throw ProviderError.commandFailed
        }
        posix_spawn_file_actions_adddup2(&actions, stdout[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, stderr[1], STDERR_FILENO)
        for descriptor in stdout + stderr { posix_spawn_file_actions_addclose(&actions, descriptor) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)
        var environment = ProcessInfo.processInfo.environment
        environment["TWG_AGENT_DEFAULTS"] = "1"
        var argv = ([executable] + arguments).map { strdup($0) } + [nil]
        var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var pid: pid_t = 0
        let result = posix_spawn(&pid, executable, &actions, &attributes, &argv, &envp)
        guard result == 0 else { close(stdout[0]); close(stderr[0]); throw ProviderError.commandFailed }
        return Child(pid: pid, stdout: stdout[0], stderr: stderr[0])
    }

    private static func drain(_ descriptor: Int32, into output: CapturedOutput, control: ProcessControl) {
        defer { close(descriptor) }
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) >= 0 else { return }
        var bytes = [UInt8](repeating: 0, count: 16_384)
        while !control.readingStopped {
            let count = read(descriptor, &bytes, bytes.count)
            if count > 0 { output.append(Data(bytes.prefix(count))) }
            else if count == 0 { return }
            else if errno == EAGAIN || errno == EINTR { usleep(10_000) }
            else { return }
        }
    }

    private static func waitForChild(_ pid: pid_t, timeout: TimeInterval, control: ProcessControl) -> ChildOutcome {
        let deadline = ProcessInfo.processInfo.systemUptime + max(0.1, timeout)
        var termination: TimeInterval?
        var timedOut = false
        var cancelled = false
        var status: Int32 = 0
        while true {
            let result = waitpid(pid, &status, WNOHANG)
            if result == pid { break }
            if result < 0 && errno != EINTR { return ChildOutcome(succeeded: false, timedOut: timedOut, cancelled: cancelled) }
            let now = ProcessInfo.processInfo.systemUptime
            if termination == nil && (control.cancelled || now >= deadline) {
                cancelled = control.cancelled
                timedOut = !cancelled
                kill(-pid, SIGTERM)
                termination = now
            } else if let termination, now - termination >= 1 {
                kill(-pid, SIGKILL)
            }
            usleep(10_000)
        }
        return ChildOutcome(succeeded: status & 0x7f == 0 && (status >> 8) & 0xff == 0, timedOut: timedOut, cancelled: cancelled || control.cancelled)
    }

    private struct Child { let pid: pid_t; let stdout: Int32; let stderr: Int32 }
    private struct ChildOutcome { let succeeded: Bool; let timedOut: Bool; let cancelled: Bool }

    private static func executablePath(_ name: String) -> String? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let directories = path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin"]
        return directories.map { ($0 as NSString).appendingPathComponent(name) }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private final class CapturedOutput: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = Data()
        private var overflow = false
        var data: Data { lock.lock(); defer { lock.unlock() }; return storage }
        var exceededLimit: Bool { lock.lock(); defer { lock.unlock() }; return overflow }
        func append(_ data: Data) {
            lock.lock(); defer { lock.unlock() }
            let remaining = max(0, 2_000_000 - storage.count)
            storage.append(data.prefix(remaining))
            if data.count > remaining { overflow = true }
        }
    }

    private final class ProcessControl: @unchecked Sendable {
        private let lock = NSLock()
        private var cancellationRequested = false
        private var stopRequested = false
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancellationRequested }
        var readingStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopRequested }
        func cancel() { lock.lock(); defer { lock.unlock() }; cancellationRequested = true }
        func stopReading() { lock.lock(); defer { lock.unlock() }; stopRequested = true }
    }
}
