import Foundation

public enum CodexAppServerError: LocalizedError {
    case executableNotFound
    case launchFailed(String)
    case connectionClosed
    case malformedResponse
    case requestFailed(code: Int, message: String)
    case timedOut
    case incompatibleHistory
    case invalidThreadID

    public var errorDescription: String? {
        switch self {
        case .executableNotFound:
            return "Codex was not found. Install the Codex CLI or choose its executable in Settings."
        case .launchFailed(let message):
            return "Codex could not be started: \(message)"
        case .connectionClosed:
            return "The connection to local Codex history closed. Try refreshing."
        case .malformedResponse:
            return "Codex returned history in an unexpected format. Try updating the Codex CLI."
        case .requestFailed(_, let message):
            return "Codex could not read the local history: \(message)"
        case .timedOut:
            return "Codex took too long to respond. Try refreshing."
        case .incompatibleHistory:
            return "This Codex helper cannot read the saved history format. Update the Codex CLI, or choose a newer executable in Settings."
        case .invalidThreadID:
            return "This is not a local Codex chat identifier."
        }
    }

    var permitsHistoryFallback: Bool {
        guard case .requestFailed(let code, let message) = self else { return false }
        let normalizedMessage = message.lowercased()
        return code == -32601 || normalizedMessage.contains("not supported") || normalizedMessage.contains("unsupported") || normalizedMessage.contains("requires experimentalapi")
    }
}
