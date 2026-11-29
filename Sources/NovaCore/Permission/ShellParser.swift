import Foundation

public struct ShellCommand: Sendable, Hashable {
    public var name: String
    public var args: [String]

    public init(name: String, args: [String]) {
        self.name = name
        self.args = args
    }

    public var basename: String { (name as NSString).lastPathComponent }
}

/// Minimal shell grammar: splits on top-level `|`, `;`, `&&`, `||` while respecting
/// quotes and escapes, then tokenises each segment. Enough to reason about argv
/// without executing anything.
public enum ShellParser {
    public static func commands(in script: String) -> [ShellCommand] {
        var segments: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        var index = script.startIndex

        while index < script.endIndex {
            let character = script[index]
            if escaped {
                current.append(character)
                escaped = false
                index = script.index(after: index)
                continue
            }
            if character == "\\" {
                escaped = true
                current.append(character)
                index = script.index(after: index)
                continue
            }
            if let active = quote {
                current.append(character)
                if character == active { quote = nil }
                index = script.index(after: index)
                continue
            }
            if character == "'" || character == "\"" {
                quote = character
                current.append(character)
                index = script.index(after: index)
                continue
            }
            if character == "|" || character == ";" || character == "&" {
                segments.append(current)
                current = ""
                var next = script.index(after: index)
                if next < script.endIndex, script[next] == character {
                    next = script.index(after: next)
                }
                index = next
                continue
            }
            current.append(character)
            index = script.index(after: index)
        }
        segments.append(current)
        return segments.compactMap(tokenize)
    }

    private static func tokenize(_ segment: String) -> ShellCommand? {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false

        for character in segment {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if character == "\\" {
                escaped = true
                continue
            }
            if let active = quote {
                if character == active { quote = nil } else { current.append(character) }
                continue
            }
            if character == "'" || character == "\"" {
                quote = character
                continue
            }
            if character == " " || character == "\t" || character == "\n" {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }
            current.append(character)
        }
        if !current.isEmpty { tokens.append(current) }
        guard let name = tokens.first else { return nil }
        return ShellCommand(name: name, args: Array(tokens.dropFirst()))
    }

    /// Extracts http(s) hosts from a command line (used by the target gate).
    public static func hosts(in script: String) -> [String] {
        var hosts: [String] = []
        let pattern = #"https?://([A-Za-z0-9._-]+)"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(script.startIndex..., in: script)
            for match in regex.matches(in: script, range: range) {
                if let hostRange = Range(match.range(at: 1), in: script) {
                    let host = String(script[hostRange]).lowercased()
                    if !hosts.contains(host) { hosts.append(host) }
                }
            }
        }
        return hosts
    }
}
