import Foundation

/// Picks a usable LLM profile: preferred first, then the default, skipping any
/// profile whose circuit breaker is open. Mirrors ARTEX's health-aware rotation
/// without the full failover chain.
public enum LLMRouter {
    /// Ordered failover chain: preferred → default → others by priority, skipping
    /// profiles whose circuit breaker is open.
    public static func chain(store: Store, preferred: Int64? = nil) -> [LLMProfile] {
        let profiles = (try? store.config.llmProfiles()) ?? []
        let health = (try? store.config.allHealth()) ?? [:]
        let usable = profiles.filter { !(health[$0.id]?.isTripped ?? false) }
        var ordered: [LLMProfile] = []
        if let preferred, let match = usable.first(where: { $0.id == preferred }) {
            ordered.append(match)
        }
        if let fallback = usable.first(where: { $0.isDefault }),
           !ordered.contains(where: { $0.id == fallback.id }) {
            ordered.append(fallback)
        }
        for profile in usable.sorted(by: { $0.priority > $1.priority })
        where !ordered.contains(where: { $0.id == profile.id }) {
            ordered.append(profile)
        }
        return ordered
    }

    public static func select(store: Store, preferred: Int64? = nil) -> LLMProfile? {
        let profiles = (try? store.config.llmProfiles()) ?? []
        guard !profiles.isEmpty else { return nil }
        let health = (try? store.config.allHealth()) ?? [:]
        let usable = profiles.filter { !(health[$0.id]?.isTripped ?? false) }
        if let preferred, let match = usable.first(where: { $0.id == preferred }) {
            return match
        }
        return usable.first(where: { $0.isDefault }) ?? usable.first
    }
}
