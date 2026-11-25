import Foundation

public struct WorkReference: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case jira, pullRequest
    }

    public let kind: Kind
    public let url: String
    public let key: String

    public init(kind: Kind, url: String, key: String) {
        self.kind = kind
        self.url = url
        self.key = key
    }

    public static func parse(_ value: String, kind: Kind, jiraSite: String? = nil) throws -> WorkReference {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .jira, isJiraKey(trimmed) {
            guard let jiraSite, let site = validSite(jiraSite) else { throw ParseError.missingJiraSite }
            let key = trimmed.uppercased()
            return WorkReference(kind: kind, url: "https://\(site)/browse/\(key)", key: key)
        }
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https", let host = components.host?.lowercased(),
              !host.isEmpty, components.user == nil, components.password == nil, components.port == nil else { throw ParseError.invalidURL }
        let path = components.percentEncodedPath.hasSuffix("/") ? String(components.percentEncodedPath.dropLast()) : components.percentEncodedPath
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        switch kind {
        case .jira:
            guard parts.count == 3, parts[0].isEmpty, parts[1] == "browse", isJiraKey(parts[2]) else { throw ParseError.invalidJiraReference }
            let key = parts[2].uppercased()
            return WorkReference(kind: kind, url: "https://\(host)/browse/\(key)", key: key)
        case .pullRequest:
            guard host == "github.com" else { throw ParseError.unsupportedGitHubHost }
            guard parts.count == 5, parts[0].isEmpty, validGitHubComponent(parts[1]), validGitHubComponent(parts[2]), parts[3] == "pull", let number = Int(parts[4]), number > 0, String(number) == parts[4] else { throw ParseError.invalidPullRequest }
            let owner = parts[1].lowercased()
            let repository = parts[2].lowercased()
            let key = "\(owner)/\(repository)#\(number)"
            return WorkReference(kind: kind, url: "https://github.com/\(owner)/\(repository)/pull/\(number)", key: key)
        }
    }

    private static func isJiraKey(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z][A-Za-z0-9]*-[1-9][0-9]*$"#, options: .regularExpression) != nil
    }

    private static func validGitHubComponent(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil && value != "." && value != ".."
    }

    private static func validSite(_ site: String) -> String? {
        let raw = site.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = raw.contains("://") ? raw : "https://\(raw)"
        guard let components = URLComponents(string: candidate), components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(), !host.isEmpty, components.user == nil,
              components.password == nil, components.port == nil, components.path.isEmpty,
              components.query == nil, components.fragment == nil else { return nil }
        return host
    }

    public enum ParseError: LocalizedError {
        case missingJiraSite, invalidURL, invalidJiraReference, unsupportedGitHubHost, invalidPullRequest
        public var errorDescription: String? {
            switch self {
            case .missingJiraSite: return "A Jira site is required for an issue key."
            case .invalidURL: return "Enter a valid HTTPS URL without credentials or a custom port."
            case .invalidJiraReference: return "Enter a Jira URL in the form https://site/browse/KEY-123."
            case .unsupportedGitHubHost: return "Only github.com pull requests are supported."
            case .invalidPullRequest: return "Enter a GitHub pull request URL in the form https://github.com/owner/repository/pull/123."
            }
        }
    }
}
