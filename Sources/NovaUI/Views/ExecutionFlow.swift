import SwiftUI
import NovaCore

// MARK: - Execution flow model
//
// One intent is one unit of work: the planner dispatched it, a worker claimed it,
// the worker made model calls (agent_runs) and tool calls (activity), and the
// result landed in the exploration graph as facts / findings. This file turns that
// record into cards a person can open and read, instead of a flat log.

struct IntentFlow: Identifiable {
    var intent: GraphNode
    /// Position in dispatch order (priority desc, then id), 1-based.
    var order: Int
    var runs: [AgentRun]
    var toolEvents: [ActivityEvent]
    /// Tool calls guessed from a time window because the run left no record.
    var toolsEstimated: Bool
    var facts: [GraphNode]
    var findingNodes: [GraphNode]
    var findings: [Finding]

    var id: Int64 { intent.id }
    var owner: String? { intent.owner ?? runs.first?.agent }
    var isRunning: Bool { intent.state == .running }
    var isQueued: Bool { intent.state == .open }

    var startedAt: Date? {
        if let first = runs.first?.startedAt { return first }
        return isQueued ? nil : intent.createdAt
    }

    /// Nil while the intent is still in flight, so callers can time from "now".
    var endedAt: Date? {
        if isRunning { return nil }
        return intent.completedAt ?? runs.last?.end()
    }

    func duration(now: Date = Date()) -> TimeInterval? {
        guard let startedAt else { return nil }
        return max(0, (endedAt ?? now).timeIntervalSince(startedAt))
    }

    var reasoningRuns: [AgentRun] { runs.filter { !$0.reasoning.isEmpty } }
    var outputRuns: [AgentRun] { runs.filter { !$0.output.isEmpty } }
    var hasFinding: Bool { !findings.isEmpty || !findingNodes.isEmpty }
    var findingCount: Int { max(findings.count, findingNodes.count) }

    /// One-line result for the collapsed card.
    var summary: String {
        switch intent.state {
        case .blocked:
            return intent.blockedReason ?? L10n.t("tasks.flow.blocked")
        case .running:
            return L10n.t("tasks.flow.runningSummary")
        case .open:
            return L10n.t("tasks.flow.queuedSummary")
        default:
            if findingCount > 0 && facts.count > 0 {
                return L10n.f("tasks.flow.resultBoth", facts.count, findingCount)
            }
            if findingCount > 0 { return L10n.f("tasks.flow.resultFindings", findingCount) }
            if !facts.isEmpty { return L10n.f("tasks.flow.resultFacts", facts.count) }
            return L10n.t("tasks.flow.noResult")
        }
    }
}

enum ExecutionFlow {
    struct Board {
        var intents: [IntentFlow] = []
        /// Runs with no intent (planner rounds).
        var plannerRuns: [AgentRun] = []
        /// Task tool traffic that could not be attributed to any intent.
        var unattributedTools: [ActivityEvent] = []

        var runningCount: Int { intents.filter { $0.isRunning }.count }
        var totalRuns: Int { intents.reduce(0) { $0 + $1.runs.count } }
        var totalTools: Int { intents.reduce(0) { $0 + $1.toolEvents.count } }

        /// Changes whenever a new record lands, so the list can animate insertions.
        var signature: String {
            "\(intents.count)-\(totalRuns)-\(totalTools)-\(intents.map(\.intent.state.rawValue).joined(separator: ","))"
        }
    }

    static func build(
        nodes: [GraphNode],
        edges: [GraphEdge],
        runs: [AgentRun],
        activity: [ActivityEvent],
        findings: [Finding],
        taskID: Int64,
        now: Date = Date()
    ) -> Board {
        var board = Board()
        let intents = nodes.filter { $0.kind == .intent }
        var byID: [Int64: GraphNode] = [:]
        for node in nodes { byID[node.id] = node }

        // Edges are the precise intent → output link: record_fact writes .yields,
        // record_finding writes .proves.
        var yields: [Int64: [Int64]] = [:]
        var proves: [Int64: [Int64]] = [:]
        for edge in edges {
            switch edge.rel {
            case .yields: yields[edge.src, default: []].append(edge.dst)
            case .proves: proves[edge.src, default: []].append(edge.dst)
            default: break
            }
        }

        var runsByIntent: [Int64: [AgentRun]] = [:]
        var planner: [AgentRun] = []
        for run in runs {
            if let intentID = run.intentID {
                runsByIntent[intentID, default: []].append(run)
            } else {
                planner.append(run)
            }
        }
        planner.sort { $0.startedAt < $1.startedAt }

        // Each tool event belongs to the run whose wall-clock window contains it,
        // so concurrent workers do not double-count each other's calls.
        let taskTools = activity
            .filter { $0.kind == .tool && $0.taskID == taskID }
            .sorted { $0.createdAt < $1.createdAt }
        var toolsByRun: [Int64: [ActivityEvent]] = [:]
        var leftover: [ActivityEvent] = []
        for event in taskTools {
            if let run = runs.first(where: { $0.startedAt <= event.createdAt && event.createdAt <= $0.end(now) }) {
                toolsByRun[run.id, default: []].append(event)
            } else {
                leftover.append(event)
            }
        }

        for (index, intent) in intents.enumerated() {
            let intentRuns = (runsByIntent[intent.id] ?? []).sorted { $0.startedAt < $1.startedAt }
            var tools = intentRuns.flatMap { toolsByRun[$0.id] ?? [] }
            var estimated = false
            if intentRuns.isEmpty && !tools.isEmpty {
                estimated = true
            }
            if intentRuns.isEmpty && intent.state != .open {
                // No model call recorded (heuristic worker, or an older run):
                // fall back to the intent's own window and say so.
                let end = intent.completedAt ?? now
                tools = leftover.filter { $0.createdAt >= intent.createdAt && $0.createdAt <= end }
                estimated = tools.isEmpty ? false : true
            }
            tools.sort { $0.createdAt < $1.createdAt }

            var factNodes: [GraphNode] = []
            for id in yields[intent.id] ?? [] {
                if let node = byID[id], node.kind == .fact { factNodes.append(node) }
            }
            // Older facts carry the worker session as origin ("worker-<intentID>").
            let origin = "worker-\(intent.id)"
            for node in nodes where node.kind == .fact && node.origin == origin {
                if !factNodes.contains(where: { $0.id == node.id }) { factNodes.append(node) }
            }
            factNodes.sort { $0.createdAt < $1.createdAt }

            var findingNodes: [GraphNode] = []
            for id in proves[intent.id] ?? [] {
                if let node = byID[id], node.kind == .finding { findingNodes.append(node) }
            }
            let intentFindings = findings.filter { $0.nodeID == intent.id }

            board.intents.append(IntentFlow(
                intent: intent,
                order: index + 1,
                runs: intentRuns,
                toolEvents: tools,
                toolsEstimated: estimated,
                facts: factNodes.sorted { $0.createdAt < $1.createdAt },
                findingNodes: findingNodes,
                findings: intentFindings
            ))
        }

        // Tools that no intent claims stay visible rather than silently vanished.
        let claimed = Set(board.intents.flatMap { $0.toolEvents.map(\.id) })
        board.unattributedTools = taskTools.filter { !claimed.contains($0.id) }
        board.plannerRuns = planner
        return board
    }
}

// MARK: - Formatting

enum FlowFormat {
    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return String(format: "%.1fs", seconds) }
        if seconds < 60 { return String(format: "%.0fs", seconds) }
        let minutes = Int(seconds) / 60
        return String(format: "%dm %02ds", minutes, Int(seconds) % 60)
    }

    static func tokens(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1fK", Double(value) / 1_000) }
        return "\(value)"
    }
}

// MARK: - Intent card

struct IntentFlowCard: View {
    var flow: IntentFlow
    /// Task is running and an engine loop owns it.
    var live: Bool
    var compact: Bool = false
    /// Expansion lives in the list, keyed by intent id: a card can be rebuilt by a
    /// refresh or by the one-second live timer without losing or faking its state.
    var expanded: Bool = false
    var onToggle: (() -> Void)?

    @Environment(\.reduceMotion) private var reduceMotion

    private var pulsing: Bool { live && flow.isRunning }

    private var stateTint: Color {
        switch flow.intent.state {
        case .running: return Nova.accent
        case .done: return Color(red: 0.15, green: 0.68, blue: 0.55)
        case .blocked, .stopped: return Color(red: 0.92, green: 0.26, blue: 0.28)
        case .exhausted: return .secondary
        default: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if pulsing { liveLine }
            header
            if expanded && !compact {
                detail
            }
        }
        .padding(.horizontal, Nova.Space.m)
        .padding(.vertical, Nova.Space.s)
        .background(
            RoundedRectangle(cornerRadius: Nova.Radius.card, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(pulsing ? 0.75 : 0.5))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Nova.Radius.card, style: .continuous)
                .strokeBorder(
                    pulsing ? Nova.accent.opacity(0.35) : Nova.hairline,
                    lineWidth: pulsing ? 1.4 : 1
                )
        )
        .overlay(PulseRing(active: pulsing))
        .animation(Motion.snap, value: pulsing)
        .animation(Motion.spring, value: flow.intent.state)
        .animation(Motion.spring, value: expanded)
        // New model calls / tool calls arrive mid-run: fade them in on a spring
        // instead of snapping the card height.
        .animation(Motion.spring, value: flow.runs.count)
        .animation(Motion.spring, value: flow.toolEvents.count)
    }

    // MARK: Header

    private var header: some View {
        Button {
            guard !compact else { return }
            onToggle?()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Nova.Space.s) {
                    indexBadge
                    Text(flow.intent.title)
                        .font(.novaBody.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if flow.intent.priority > 0 {
                        Text("P\(flow.intent.priority)")
                            .font(.novaMonoSmall)
                            .foregroundStyle(.tertiary)
                    }
                    StatusChip(flow.intent.state.l10nName, tint: stateTint)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    if let owner = flow.owner {
                        ownerBadge(owner)
                    }
                    Spacer(minLength: 6)
                    HStack(spacing: 6) {
                        if let seconds = flow.duration() {
                            Text(FlowFormat.duration(seconds))
                                .font(.novaMonoSmall)
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                        }
                        if !compact {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.quaternary)
                        }
                    }
                }
                HStack(spacing: Nova.Space.s) {
                    Text(flow.summary)
                        .font(.novaCaption)
                        .foregroundStyle(summaryTint)
                        .lineLimit(1)
                    if !flow.runs.isEmpty {
                        Text(L10n.f("tasks.flow.runCount", flow.runs.count))
                            .font(.novaMicro).foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(compact)
    }

    private var summaryTint: Color {
        switch flow.intent.state {
        case .blocked, .stopped: return Color(red: 0.92, green: 0.26, blue: 0.28).opacity(0.9)
        default: return flow.hasFinding ? Nova.kindColor(.finding) : .secondary
        }
    }

    private var indexBadge: some View {
        ZStack {
            Circle()
                .fill(Nova.kindColor(.intent).opacity(flow.isRunning ? 0.22 : 0.13))
                .frame(width: 22, height: 22)
            Text(String(format: "%02d", flow.order))
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(Nova.kindColor(.intent))
        }
    }

    private func ownerBadge(_ owner: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "person.fill").font(.system(size: 7.5, weight: .semibold))
            Text(owner).font(.novaMicro)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .foregroundStyle(.secondary)
    }

    /// "worker-2 正在执行 · 12s", ticking once a second with no Timer.
    private var liveLine: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 11, height: 11)
            if let start = flow.startedAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(L10n.f("tasks.flow.liveLine",
                                flow.owner ?? L10n.t("ui2.21"),
                                FlowFormat.duration(context.date.timeIntervalSince(start))))
                        .font(.novaCaption)
                        .monospacedDigit()
                        .foregroundStyle(Nova.accent)
                }
            } else {
                Text(L10n.t("tasks.flow.liveLineNoClock")).font(.novaCaption).foregroundStyle(Nova.accent)
            }
            Spacer(minLength: 0)
            if !flow.toolEvents.isEmpty {
                Text(L10n.f("tasks.flow.toolCount", flow.toolEvents.count))
                    .font(.novaMicro).foregroundStyle(.tertiary)
            }
        }
        .padding(.bottom, 5)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
    }

    // MARK: Detail — four sections

    private var detail: some View {
        VStack(alignment: .leading, spacing: Nova.Space.m) {
            section(L10n.t("tasks.flow.handoff"), symbol: "arrow.triangle.branch") { handoff }
            section(L10n.t("tasks.flow.thinking"), symbol: "brain") { thinking }
            section(L10n.t("tasks.flow.output"), symbol: "text.alignleft") { output }
            section(L10n.t("tasks.flow.produced"), symbol: "tray.and.arrow.down") { produced }
        }
        .padding(.top, Nova.Space.m)
        .padding(.leading, 34)
        .transition(.opacity)
    }

    @ViewBuilder
    private func section<Content: View>(
        _ title: String, symbol: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Nova.Space.xs) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
                Text(title).sectionLabel()
                Rectangle().fill(Nova.hairline).frame(height: 1)
            }
            .foregroundStyle(.secondary)
            content()
        }
    }

    // 1. Role and hand-off: a vertical stream from dispatch to result.
    private var handoff: some View {
        let steps = handoffSteps
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { step in
                HStack(alignment: .center, spacing: Nova.Space.s) {
                    ZStack(alignment: .top) {
                        if !step.last {
                            Rectangle()
                                .fill(Nova.hairlineStrong)
                                .frame(width: 1)
                                .frame(maxHeight: .infinity)
                                .offset(y: 8)
                        }
                        Circle().fill(step.tint).frame(width: 6, height: 6)
                            .offset(y: 5)
                    }
                    .frame(width: 10, height: 22)
                    Image(systemName: step.symbol)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(step.tint)
                        .frame(width: 12)
                    Text(step.text)
                        .font(.novaCallout)
                        .foregroundStyle(step.dim ? .secondary : .primary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let note = step.note {
                        Text(note).font(.novaMonoSmall).foregroundStyle(.tertiary)
                    }
                }
                .frame(height: 22)
            }
        }
    }

    private struct Step: Identifiable {
        var id: Int
        var symbol: String
        var text: String
        var note: String?
        var tint: Color
        var dim: Bool = false
        var last: Bool = false
    }

    private var handoffSteps: [Step] {
        var steps: [Step] = []
        let priority = flow.intent.priority > 0 ? " (P\(flow.intent.priority))" : ""
        steps.append(Step(
            id: 0, symbol: "brain",
            text: L10n.t("tasks.flow.plannerDispatched") + priority,
            note: flow.intent.createdAt.clockTime,
            tint: Nova.accent
        ))
        let owner = flow.owner
        steps.append(Step(
            id: 1, symbol: "person.fill",
            text: owner.map { L10n.f("tasks.flow.workerClaimed", $0) } ?? L10n.t("tasks.flow.notClaimed"),
            note: flow.runs.first?.startedAt.clockTime ?? (flow.isQueued ? nil : flow.intent.createdAt.clockTime),
            tint: owner == nil ? .secondary : Color(red: 0.15, green: 0.68, blue: 0.55),
            dim: owner == nil
        ))
        let toolText = flow.toolEvents.isEmpty
            ? L10n.t("tasks.flow.noTools")
            : L10n.f("tasks.flow.toolCount", flow.toolEvents.count)
        steps.append(Step(
            id: 2, symbol: "wrench.and.screwdriver",
            text: flow.toolsEstimated ? toolText + " · " + L10n.t("tasks.flow.estimated") : toolText,
            note: flow.toolEvents.last?.createdAt.clockTime,
            tint: .secondary,
            dim: flow.toolEvents.isEmpty
        ))
        let wrote = L10n.f("tasks.flow.factsWritten", flow.facts.count)
        steps.append(Step(
            id: 3, symbol: "square.and.arrow.down",
            text: flow.hasFinding ? wrote + " · " + L10n.f("tasks.flow.findingsWritten", flow.findingCount) : wrote,
            note: flow.facts.last?.createdAt.clockTime,
            tint: flow.facts.isEmpty && !flow.hasFinding ? Color.secondary : Nova.kindColor(.fact),
            dim: flow.facts.isEmpty && !flow.hasFinding
        ))
        if let seconds = flow.duration(), flow.intent.state != .open {
            steps.append(Step(
                id: 4, symbol: flow.intent.state == .done ? "checkmark.circle" : "flag",
                text: flow.intent.state == .running
                    ? L10n.t("tasks.flow.stillRunning")
                    : L10n.f("tasks.flow.closed", flow.intent.state.l10nName, FlowFormat.duration(seconds)),
                note: nil,
                tint: stateTint,
                last: true
            ))
        } else {
            steps[steps.count - 1].last = true
        }
        return steps
    }

    // 2. Thinking: every reasoning block the intent's runs produced.
    private var thinking: some View {
        VStack(alignment: .leading, spacing: Nova.Space.s) {
            if flow.reasoningRuns.isEmpty {
                Text(thinkingEmptyText)
                    .font(.novaCaption)
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(flow.reasoningRuns) { run in
                    VStack(alignment: .leading, spacing: 3) {
                        runCaption(run)
                        ReasoningText(text: run.reasoning)
                    }
                }
            }
        }
    }

    private var thinkingEmptyText: String {
        if flow.isQueued { return L10n.t("tasks.flow.notStarted") }
        return flow.runs.isEmpty ? L10n.t("tasks.flow.noRecords") : L10n.t("tasks.flow.noReasoning")
    }

    private func runCaption(_ run: AgentRun) -> some View {
        HStack(spacing: 6) {
            Text(run.agent).font(.novaMicro).foregroundStyle(Nova.accent)
            Text(run.model).font(.novaMicro).foregroundStyle(.tertiary).lineLimit(1)
            Spacer(minLength: 6)
            if let seconds = run.duration {
                Text(FlowFormat.duration(seconds)).font(.novaMonoSmall).foregroundStyle(.tertiary)
            }
            Text(L10n.f("tasks.flow.runTokens", FlowFormat.tokens(run.tokensUsed)))
                .font(.novaMonoSmall).foregroundStyle(.tertiary)
        }
    }

    // 3. Output: what the model answered.
    private var output: some View {
        VStack(alignment: .leading, spacing: Nova.Space.xs) {
            if flow.outputRuns.isEmpty {
                Text(L10n.t("tasks.flow.noOutput")).font(.novaCaption).foregroundStyle(.tertiary)
            } else {
                ForEach(flow.outputRuns) { run in
                    PaneText(text: run.output, maxHeight: 180)
                }
            }
            if let failed = flow.runs.first(where: { !$0.error.isEmpty }) {
                Text(failed.error).font(.novaMonoSmall).foregroundStyle(.red.opacity(0.9)).lineLimit(3)
            }
        }
    }

    // 4. What landed in the graph.
    private var produced: some View {
        VStack(alignment: .leading, spacing: 3) {
            if flow.facts.isEmpty && flow.findings.isEmpty && flow.findingNodes.isEmpty {
                Text(L10n.t("tasks.flow.noResultLong")).font(.novaCaption).foregroundStyle(.tertiary)
            }
            ForEach(flow.facts.prefix(12)) { node in
                HStack(alignment: .top, spacing: 6) {
                    Circle().fill(Nova.kindColor(.fact)).frame(width: 5, height: 5).padding(.top, 5)
                    Text(node.title).font(.novaCallout).lineLimit(2)
                    Spacer(minLength: 6)
                    if let confidence = node.payload["confidence"], !confidence.isEmpty {
                        Text(confidence).font(.novaMicro).foregroundStyle(.tertiary)
                    }
                }
            }
            ForEach(flow.findings) { finding in
                HStack(alignment: .top, spacing: 6) {
                    Circle().fill(Nova.kindColor(.finding)).frame(width: 5, height: 5).padding(.top, 5)
                    Text(finding.name).font(.novaCallout.weight(.medium)).lineLimit(2)
                    Spacer(minLength: 6)
                    Text(finding.severity.l10nName).font(.novaMicro)
                        .foregroundStyle(Nova.severityColor(finding.severity))
                }
            }
            if flow.findings.isEmpty {
                ForEach(flow.findingNodes.prefix(6)) { node in
                    HStack(alignment: .top, spacing: 6) {
                        Circle().fill(Nova.kindColor(.finding)).frame(width: 5, height: 5).padding(.top, 5)
                        Text(node.title).font(.novaCallout.weight(.medium)).lineLimit(2)
                        Spacer(minLength: 6)
                        if let severity = node.payload["severity"] {
                            Text(severity).font(.novaMicro).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            if flow.facts.count > 12 {
                Text(L10n.f("tasks.flow.moreFacts", flow.facts.count - 12))
                    .font(.novaMicro).foregroundStyle(.tertiary)
            }
            if flow.toolsEstimated {
                Text(L10n.t("tasks.flow.estimateNote"))
                    .font(.novaMicro).foregroundStyle(.tertiary)
            }
        }
    }
}

// MARK: - Bounded text blocks

/// Reasoning is long; show 12 lines, then let the reader open the rest.
struct ReasoningText: View {
    var text: String
    var collapsedLines: Int = 12
    @StateObject private var expanded = UIBox(false)

    private var lineCount: Int {
        text.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
    }

    private var truncated: Bool { lineCount > collapsedLines }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.novaMonoSmall)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .lineLimit(expanded.value ? nil : collapsedLines)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Nova.Space.s)
                .background(Color.primary.opacity(0.045),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            if truncated {
                Button {
                    withAnimation(Motion.spring) { expanded.value.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: expanded.value ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                        Text(expanded.value
                             ? L10n.t("tasks.flow.collapse")
                             : L10n.f("tasks.flow.expandAll", lineCount))
                            .font(.novaMicro)
                    }
                    .foregroundStyle(Nova.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct PaneText: View {
    var text: String
    var maxHeight: CGFloat = 180

    var body: some View {
        ScrollView {
            Text(text)
                .font(.novaMonoSmall)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Nova.Space.s)
        }
        .frame(maxHeight: maxHeight)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.5),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Nova.hairline, lineWidth: 1)
        )
    }
}

// MARK: - Pulse

/// Breathing accent ring for the intent that is executing right now. Static
/// (never animated) under Reduce Motion.
struct PulseRing: View {
    var active: Bool
    @Environment(\.reduceMotion) private var reduceMotion
    @StateObject private var box = UIBox(false)

    var body: some View {
        RoundedRectangle(cornerRadius: Nova.Radius.card, style: .continuous)
            .strokeBorder(
                Nova.accent.opacity(active ? (box.value ? 0.62 : 0.18) : 0),
                lineWidth: active ? 2 : 0
            )
            .shadow(color: Nova.accent.opacity(active ? 0.18 : 0), radius: active ? 7 : 0)
            .animation(animation, value: box.value)
            .onAppear { box.value = active }
            .onChange(of: active) { _, newValue in box.value = newValue }
            .allowsHitTesting(false)
    }

    private var animation: Animation? {
        // Same motion vocabulary as the rest of the app, and Reduce Motion turns
        // the breathing into a one-shot change so the ring still reads as "running".
        active && !reduceMotion ? Motion.spring.repeatForever(autoreverses: true) : Motion.snap
    }
}
