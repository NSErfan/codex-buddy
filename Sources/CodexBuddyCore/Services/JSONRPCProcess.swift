import Foundation
import Darwin

final class JSONRPCProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let queue = DispatchQueue(label: "com.erfan.codex-buddy.history-rpc")
    private let timeout: TimeInterval
    private var buffer = Data()
    private var pending: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var isClosed = false

    init(executableURL: URL, arguments: [String], environment: [String: String], timeout: TimeInterval = 45) throws {
        self.timeout = timeout
        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.queue.async { [weak self] in self?.consume(data) }
        }
        process.terminationHandler = { [weak self] _ in
            self?.queue.async { [weak self] in self?.finish(with: CodexAppServerError.connectionClosed) }
        }
        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            throw CodexAppServerError.launchFailed(error.localizedDescription)
        }
    }

    deinit {
        output.fileHandleForReading.readabilityHandler = nil
        process.terminationHandler = nil
        if process.isRunning { process.terminate() }
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
    }

    func request(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        let id = UUID().uuidString
        let cancellation = CancellationState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    guard !cancellation.isCancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    guard !self.isClosed else {
                        continuation.resume(throwing: CodexAppServerError.connectionClosed)
                        return
                    }
                    self.pending[id] = continuation
                    do {
                        try self.write(["id": id, "method": method, "params": params])
                    } catch {
                        self.finish(with: error)
                        return
                    }
                    self.queue.asyncAfter(deadline: .now() + self.timeout) { [weak self] in
                        self?.expire(id)
                    }
                }
            }
        } onCancel: {
            cancellation.cancel()
            self.queue.async {
                self.pending.removeValue(forKey: id)?.resume(throwing: CancellationError())
            }
        }
    }

    func notify(_ method: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    guard !self.isClosed else { throw CodexAppServerError.connectionClosed }
                    try self.write(["method": method, "params": [:]])
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func close() {
        queue.async { self.finish(with: CodexAppServerError.connectionClosed) }
    }

    private func write(_ message: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0A)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    private func consume(_ data: Data) {
        guard !isClosed else { return }
        guard !data.isEmpty else {
            finish(with: CodexAppServerError.connectionClosed)
            return
        }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if !line.isEmpty { receive(line) }
        }
        if buffer.count > 256 * 1_024 * 1_024 {
            finish(with: CodexAppServerError.malformedResponse)
        }
    }

    private func receive(_ data: Data) {
        guard let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            finish(with: CodexAppServerError.malformedResponse)
            return
        }
        guard let id = message["id"] as? String else { return }
        guard let continuation = pending.removeValue(forKey: id) else {
            if message["method"] != nil {
                try? write(["id": id, "error": ["code": -32601, "message": "This client does not support server requests."]])
            }
            return
        }
        if let error = message["error"] as? [String: Any] {
            continuation.resume(throwing: CodexAppServerError.requestFailed(
                code: error["code"] as? Int ?? 0,
                message: error["message"] as? String ?? "Unknown error"
            ))
        } else if let result = message["result"] as? [String: Any] {
            continuation.resume(returning: result)
        } else {
            continuation.resume(throwing: CodexAppServerError.malformedResponse)
        }
    }

    private func expire(_ id: String) {
        guard pending[id] != nil else { return }
        finish(with: CodexAppServerError.timedOut)
    }

    private func finish(with error: Error) {
        guard !isClosed else { return }
        isClosed = true
        output.fileHandleForReading.readabilityHandler = nil
        process.terminationHandler = nil
        if process.isRunning { process.terminate() }
        try? input.fileHandleForWriting.close()
        let continuations = pending.values
        pending.removeAll()
        for continuation in continuations { continuation.resume(throwing: error) }
        buffer.removeAll()
    }

    private final class CancellationState: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func cancel() {
            lock.lock()
            defer { lock.unlock() }
            value = true
        }
    }
}
