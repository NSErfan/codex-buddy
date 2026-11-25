import Foundation

enum SearchExpression {
    static func make(from query: String) -> String? {
        var phrases: [(String, Bool)] = []
        var current = ""
        var isQuoted = false

        func appendCurrent(prefix: Bool) {
            if current.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) {
                phrases.append((current, prefix))
            }
            current = ""
        }

        for character in query {
            if character == "\"" {
                appendCurrent(prefix: !isQuoted)
                isQuoted.toggle()
            } else if character.isWhitespace && !isQuoted {
                appendCurrent(prefix: true)
            } else {
                current.append(character)
            }
        }
        appendCurrent(prefix: !isQuoted)
        guard !phrases.isEmpty else { return nil }

        // FTS operators are quoted as ordinary text; only our phrase/prefix syntax is executable.
        return phrases.map { value, prefix in
            "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\"\(prefix ? "*" : "")"
        }.joined(separator: " AND ")
    }
}
