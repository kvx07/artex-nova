import Foundation
import NovaCore

/// Localised display names for model enums (NovaCore stays language-agnostic).
/// Unknown cases fall back to the core `displayName`.
extension Severity {
    var l10nName: String {
        switch self {
        case .critical: return L10n.t("sev.critical")
        case .high: return L10n.t("sev.high")
        case .medium: return L10n.t("sev.medium")
        case .low: return L10n.t("sev.low")
        default: return L10n.t("sev.info")
        }
    }
}

extension PermissionMode {
    var l10nName: String {
        switch self {
        case .strict: return L10n.t("mode.strict")
        case .balanced: return L10n.t("mode.balanced")
        default: return L10n.t("mode.autonomous")
        }
    }
}

extension AssetType {
    var l10nName: String {
        switch self {
        case .rootDomain: return L10n.t("asset.rootDomain")
        case .subdomain: return L10n.t("asset.subdomain")
        case .ip: return L10n.t("asset.ip")
        case .service: return L10n.t("asset.service")
        case .endpoint: return L10n.t("asset.endpoint")
        default: return L10n.t("asset.app")
        }
    }
}

extension VerificationStatus {
    var l10nName: String {
        switch self {
        case .verified: return L10n.t("verify.verified")
        case .unverified: return L10n.t("verify.unverified")
        default: return L10n.t("verify.notAssessed")
        }
    }
}

extension FindingStatus {
    var l10nName: String {
        switch self {
        case .pending: return L10n.t("finding.pending")
        case .inProgress: return L10n.t("findingStatus.inProgress")
        case .confirmed: return L10n.t("finding.confirmed")
        case .resolved: return L10n.t("findingStatus.resolved")
        case .fixed: return L10n.t("finding.fixed")
        case .falsePositive: return L10n.t("findingStatus.falsePositive")
        case .ignored: return L10n.t("findingStatus.ignored")
        case .duplicate: return L10n.t("findingStatus.duplicate")
        case .riskAccepted: return L10n.t("findingStatus.riskAccepted")
        }
    }
}

extension TaskStatus {
    var l10nName: String {
        switch self {
        case .created: return L10n.t("taskStatus.created")
        case .running: return L10n.t("status.running")
        case .paused: return L10n.t("status.paused")
        case .done: return L10n.t("status.done")
        case .failed: return L10n.t("status.failed")
        case .timeout: return L10n.t("taskStatus.timeout")
        }
    }
}

extension RetestVerdict {
    var l10nName: String {
        switch self {
        case .reproduced: return L10n.t("verdict.reproduced")
        case .fixed: return L10n.t("finding.fixed")
        case .inconclusive: return L10n.t("verdict.inconclusive")
        }
    }
}

extension RetestStatus {
    var l10nName: String {
        switch self {
        case .pending: return L10n.t("retestStatus.pending")
        case .running: return L10n.t("retestStatus.running")
        case .completed: return L10n.t("status.done")
        case .failed: return L10n.t("status.failed")
        }
    }
}

extension AgentRole {
    var l10nName: String {
        switch self {
        case .planner: return L10n.t("ui2.20")
        case .worker: return L10n.t("ui2.21")
        case .retester: return L10n.t("role.retester")
        case .reporter: return L10n.t("role.reporter")
        }
    }
}

extension LLMFormat {
    var l10nName: String {
        switch self {
        case .openai: return L10n.t("format.openai")
        case .anthropic: return L10n.t("format.anthropic")
        case .ollama: return L10n.t("format.ollama")
        case .responses: return L10n.t("format.responses")
        }
    }
}

extension NodeKind {
    var l10nName: String {
        switch self {
        case .goal: return L10n.t("kind.goal")
        case .intent: return L10n.t("kind.intent")
        case .fact: return L10n.t("kind.fact")
        case .finding: return L10n.t("kind.finding")
        case .hint: return L10n.t("kind.hint")
        case .begin: return L10n.t("kind.root")
        case .digest: return L10n.t("kind.summary")
        default: return displayName
        }
    }
}

extension NodeState {
    var l10nName: String {
        switch self {
        case .open: return L10n.t("nstate.open")
        case .running: return L10n.t("nstate.running")
        case .paused: return L10n.t("nstate.paused")
        case .done: return L10n.t("nstate.done")
        case .blocked: return L10n.t("nstate.blocked")
        case .exhausted: return L10n.t("nstate.exhausted")
        case .stopped: return L10n.t("nstate.stopped")
        case .deleted: return L10n.t("nstate.deleted")
        case .met: return L10n.t("nstate.met")
        case .abandoned: return L10n.t("nstate.abandoned")
        case .confirmed: return L10n.t("nstate.confirmed")
        case .dismissed: return L10n.t("nstate.dismissed")
        case .origin: return L10n.t("nstate.origin")
        case .active: return L10n.t("nstate.active")
        case .consumed: return L10n.t("nstate.consumed")
        case .superseded: return L10n.t("nstate.superseded")
        }
    }
}
