import Foundation

public enum WorkLinkDetector {
    public static func detect(thread: ChatThread, messages: [ChatMessage], jiraSite: String? = nil) -> [WorkLinkCandidate] {
        let site = jiraSite ?? inferredJiraSite(in: [thread.title] + messages.map(\.text))
        let title = titleCandidates(thread.title, messages: messages, jiraSite: site)
        let firstRequest = messages.first { $0.role == .user && isSubstantive($0.text) }
        let primary = firstRequest.flatMap { primaryPullRequest(in: $0.text) }
        let conversation = messages.flatMap { message in
            candidates(in: message.text, source: .message, confidence: .low, jiraSite: site).map { candidate in
                let isPrimary = message.id == firstRequest?.id && candidate.reference == primary
                return WorkLinkCandidate(reference: candidate.reference, source: .message, confidence: isPrimary ? .high : .low)
            }
        }
        return unique(title + conversation)
    }

    private static func titleCandidates(_ title: String, messages: [ChatMessage], jiraSite: String?) -> [WorkLinkCandidate] {
        let directLinks = candidates(in: title, source: .title, confidence: .low, jiraSite: nil).map(\.reference)
        let mentionedLinks = messages.flatMap { candidates(in: $0.text, source: .message, confidence: .low, jiraSite: nil) }.map(\.reference)
        return candidates(in: title, source: .title, confidence: .low, jiraSite: jiraSite).map { candidate in
            let bracketed = title.range(of: "[\(candidate.reference.key)]", options: .caseInsensitive) != nil
            let key = NSRegularExpression.escapedPattern(for: candidate.reference.key)
            let labelled = title.range(of: #"\b(?:jira|tickets?|issues?)\s*[:#-]?\s*"# + key + #"\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            let strong = directLinks.contains(candidate.reference) || mentionedLinks.contains(candidate.reference) || (candidate.reference.kind == .jira && (bracketed || labelled))
            return WorkLinkCandidate(reference: candidate.reference, source: .title, confidence: strong && !isReferenceContext(title) ? .high : .low)
        }
    }

    private static func isSubstantive(_ text: String) -> Bool {
        !withoutCodeBlocks(text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func primaryPullRequest(in text: String) -> WorkReference? {
        let request = withoutCodeBlocks(text).components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }
            .joined(separator: "\n")
        let context = request.replacingOccurrences(of: #"\]\(https://[^)]*\)"#, with: "] LINK", options: .regularExpression)
            .replacingOccurrences(of: #"\]\([^)]*\)"#, with: "]", options: .regularExpression)
            .replacingOccurrences(of: #"https://[^\s<>\"`]+"#, with: "LINK", options: .regularExpression)
        let actionBeforeLink = context.range(of: #"\b(review|implement|fix|update|continue)\b[^.!?\n]{0,200}\b(link|pull request|pr)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        let linkBeforeAction = context.range(of: #"\b(link|pull request|pr)\b[^.!?\n]{0,200}\b(review|implement|fix|update|continue)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        let reviewSkill = context.range(of: #"\[\$pr-review\]"#, options: [.regularExpression, .caseInsensitive]) != nil
        guard !isReferenceContext(context), actionBeforeLink || linkBeforeAction || reviewSkill else { return nil }
        let links = Set(candidates(in: request, source: .message, confidence: .low, jiraSite: nil).map(\.reference).filter { $0.kind == .pullRequest })
        guard links.count == 1 else { return nil }
        return links.first
    }

    private static func isReferenceContext(_ text: String) -> Bool {
        let prose = text.replacingOccurrences(of: #"https://[^\s<>\"`]+"#, with: "", options: [.regularExpression, .caseInsensitive])
        return prose.range(of: #"\b(examples?|references?|comparisons?|compare|compared|samples?|illustrations?|hypothetical|background)\b|for context"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    public static func detect(inPullRequestBody body: String, jiraSite: String? = nil) -> [WorkLinkCandidate] {
        let site = jiraSite ?? inferredJiraSite(in: [body])
        var inJiraSection = false
        var result: [WorkLinkCandidate] = []
        for line in withoutCodeBlocks(body).components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                inJiraSection = line.range(of: #"\b(jira|tickets?|issues?)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            }
            let confidence: WorkLinkCandidate.Confidence = inJiraSection || isJiraLabel(line) ? .high : .low
            result += candidates(in: line, source: .pullRequestBody, confidence: confidence, jiraSite: site)
        }
        return unique(result)
    }

    public static func detectPullRequest(title: String, branch: String, body: String, jiraSite: String? = nil) -> [WorkLinkCandidate] {
        let site = jiraSite ?? inferredJiraSite(in: [body])
        let bodyLinks = detect(inPullRequestBody: body, jiraSite: site).filter { $0.reference.kind == .jira }
        let titleLinks = candidates(in: title, source: .pullRequestBody, confidence: .low, jiraSite: site).filter { $0.reference.kind == .jira }
        let branchLinks = candidates(in: branch.replacingOccurrences(of: "/", with: " "), source: .pullRequestBody, confidence: .low, jiraSite: site).filter { $0.reference.kind == .jira }
        let confirmed = Set(bodyLinks.filter { $0.confidence == .high }.map(\.reference))
            .union(Set(titleLinks.map(\.reference)).intersection(branchLinks.map(\.reference)))
        let all = unique(bodyLinks + titleLinks + branchLinks).map { candidate in
            WorkLinkCandidate(reference: candidate.reference, source: candidate.source, confidence: confirmed.contains(candidate.reference) ? .high : candidate.confidence)
        }
        return all.sorted { $0.confidence.rawValue > $1.confidence.rawValue }
    }

    private static func isJiraLabel(_ line: String) -> Bool {
        line.range(of: #"^\s*(?:[-*+]\s*)?(?:\*\*|__)?(?:jira|tickets?|issues?)(?:\*\*|__)?\s*:"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func inferredJiraSite(in texts: [String]) -> String? {
        let links = texts.flatMap { candidates(in: $0, source: .message, confidence: .low, jiraSite: nil) }
        let sites = Set(links.filter { $0.reference.kind == .jira }.compactMap { URLComponents(string: $0.reference.url)?.host })
        return sites.count == 1 ? sites.first : nil
    }

    private static func candidates(in text: String, source: WorkLinkCandidate.Source, confidence: WorkLinkCandidate.Confidence, jiraSite: String?) -> [WorkLinkCandidate] {
        let text = withoutCodeBlocks(text)
        let urlPattern = #"https://[^\s<>\"`]+"#
        guard let urlRegex = try? NSRegularExpression(pattern: urlPattern, options: [.caseInsensitive]),
              let keyRegex = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9/-])[A-Za-z][A-Za-z0-9]*-[1-9][0-9]*\b"#) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        let urls = urlRegex.matches(in: text, range: range).compactMap { match -> WorkLinkCandidate? in
            guard let range = Range(match.range, in: text) else { return nil }
            let value = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?) ]"))
            guard let reference = (try? WorkReference.parse(value, kind: .jira)) ?? (try? WorkReference.parse(value, kind: .pullRequest)) else { return nil }
            return WorkLinkCandidate(reference: reference, source: source, confidence: confidence)
        }
        let withoutURLs = urlRegex.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
        let keys = keyRegex.matches(in: withoutURLs, range: NSRange(withoutURLs.startIndex..., in: withoutURLs)).compactMap { match -> WorkLinkCandidate? in
            guard let range = Range(match.range, in: withoutURLs), let reference = try? WorkReference.parse(String(withoutURLs[range]), kind: .jira, jiraSite: jiraSite) else { return nil }
            return WorkLinkCandidate(reference: reference, source: source, confidence: confidence)
        }
        return urls + keys
    }

    private static func withoutCodeBlocks(_ text: String) -> String {
        var fenced = false
        return text.components(separatedBy: .newlines).map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fenced.toggle(); return "" }
            if fenced { return "" }
            return line.replacingOccurrences(of: #"`[^`]*`"#, with: "", options: .regularExpression)
        }.joined(separator: "\n")
    }

    private static func unique(_ candidates: [WorkLinkCandidate]) -> [WorkLinkCandidate] {
        var positions: [WorkReference: Int] = [:]
        var result: [WorkLinkCandidate] = []
        for candidate in candidates {
            if let index = positions[candidate.reference] {
                if candidate.confidence.rawValue > result[index].confidence.rawValue { result[index] = candidate }
            } else {
                positions[candidate.reference] = result.count
                result.append(candidate)
            }
        }
        return result
    }
}
