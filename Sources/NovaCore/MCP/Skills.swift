import Foundation

public struct SkillEntry: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var name: String
    public var path: String
    public var summary: String
    public var enabled: Bool
}

/// Local skill packs: one directory per skill containing SKILL.md.
public enum SkillStore {
    public static func root() -> URL {
        Paths.appSupport().appendingPathComponent("skills", isDirectory: true)
    }

    public static func scan() -> [(name: String, path: String, summary: String)] {
        let manager = FileManager.default
        try? manager.createDirectory(at: root(), withIntermediateDirectories: true)
        guard let items = try? manager.contentsOfDirectory(
            at: root(), includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        return items.compactMap { url in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return nil }
            let file = url.appendingPathComponent("SKILL.md")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let summary = text
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("---") }
                .prefix(3)
                .joined(separator: " ")
            return (url.lastPathComponent, url.path, String(summary.prefix(240)))
        }
        .sorted { $0.name < $1.name }
    }

    /// Compact fragment appended to the planner/worker system prompt.
    public static func promptFragment(store: Store) -> String {
        let enabled = (try? store.config.skills())?.filter(\.enabled) ?? []
        guard !enabled.isEmpty else { return "" }
        let lines = enabled.map { "- \($0.name)：\($0.summary)" }
        return "\n\n可用技能（按需参考，不要照抄）：\n" + lines.joined(separator: "\n")
    }
}
