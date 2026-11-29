import SwiftUI
import NovaCore

// MARK: - Tasks list

public struct TasksView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var statusBox = UIBox<TaskStatus?>(nil)
    private var statusFilter: TaskStatus? { statusBox.value }

    public init() {}

    private var rows: [SecurityTask] {
        var result = model.tasks
        if let statusFilter { result = result.filter { $0.status == statusFilter } }
        if !model.searchText.isEmpty {
            result = result.filter {
                $0.displayTitle.localizedCaseInsensitiveContains(model.searchText)
                || $0.goal.localizedCaseInsensitiveContains(model.searchText)
            }
        }
        return result
    }

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.tasks"), subtitle: L10n.f("tasks.subtitle", model.tasks.count, model.counts.runningTasks)) {
                Button {
                    model.showNewTask = true
                } label: {
                    Label(L10n.t("action.create"), systemImage: "plus").font(.novaHeadline)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("n", modifiers: [.command])
            }

            filterBar

            if rows.isEmpty && !model.hasLoadedOnce {
                UXLoading()
            } else if rows.isEmpty {
                EmptyState(symbol: "list.bullet.rectangle.portrait", title: L10n.t("tasks.empty.title"),
                           message: L10n.t("tasks.empty.message"),
                           actionTitle: L10n.t("action.newTask")) { model.showNewTask = true }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        tableHeader
                        ForEach(rows) { task in
                            TaskTableRow(task: task)
                                .contentShape(Rectangle())
                                .onTapGesture { model.selectTask(task.id) }
                            Divider().opacity(0.4)
                        }
                    }
                    .padding(.horizontal, Nova.Space.xl)
                    .padding(.bottom, Nova.Space.xl)
                }
            }
        }

    }

    private var filterBar: some View {
        HStack(spacing: Nova.Space.s) {
            SearchField(text: Binding(get: { model.searchText }, set: { model.searchText = $0 }), placeholder: L10n.t("tasks.search"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip(L10n.t("action.all"), active: statusFilter == nil) { statusBox.value = nil }
                    ForEach(TaskStatus.allCases, id: \.self) { status in
                        filterChip(status.l10nName, active: statusFilter == status) { statusBox.value = status }
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, Nova.Space.xl)
        .padding(.bottom, Nova.Space.m)
    }

    private func filterChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.novaCaption)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(active ? Nova.accent.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
                .foregroundStyle(active ? Nova.accent : .secondary)
        }
        .buttonStyle(.plain)
        .animation(.novaSnap, value: active)
    }

    private var tableHeader: some View {
        HStack(spacing: Nova.Space.m) {
            Text(L10n.t("settings.tasks")).sectionLabel().frame(maxWidth: .infinity, alignment: .leading)
            Text(L10n.t("label.status")).sectionLabel().frame(width: 92, alignment: .leading)
            Text(L10n.t("label.rounds")).sectionLabel().frame(width: 54, alignment: .trailing)
            Text(L10n.t("route.usage")).sectionLabel().frame(width: 76, alignment: .trailing)
            Text(L10n.t("label.created")).sectionLabel().frame(width: 88, alignment: .trailing)
            Text("").frame(width: 28)
        }
        .padding(.vertical, 6)
    }
}

struct TaskTableRow: View {
    var task: SecurityTask
    @EnvironmentObject private var model: AppModel
    @StateObject private var box = UIBox(false)
    @StateObject private var confirmDelete = UIBox(false)
    private var hovering: Bool { box.value }

    var body: some View {
        HStack(spacing: Nova.Space.m) {
            HStack(spacing: Nova.Space.s) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Nova.statusColor(task.status).opacity(0.13))
                        .frame(width: 26, height: 26)
                    Image(systemName: task.status == .running ? "bolt.fill" : "scope")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Nova.statusColor(task.status))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.displayTitle).font(.novaBody.weight(.medium)).lineLimit(1)
                    Text(task.goal).font(.novaCaption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                if model.isStalled(task) {
                    StalledBadge(compact: true) { model.recover(task.id) }
                } else {
                    Dot(color: Nova.statusColor(task.status), pulsing: task.status == .running)
                    Text(task.status.l10nName).font(.novaCaption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 92, alignment: .leading)

            Text(task.turnsUsed == 0 ? "—" : "\(task.turnsUsed)").font(.novaMonoSmall).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 54, alignment: .trailing)

            Text(task.tokensUsed == 0 ? "—" : shortTokens(task.tokensUsed)).font(.novaMonoSmall).monospacedDigit()
                .foregroundStyle(.tertiary).frame(width: 76, alignment: .trailing)

            Text(task.createdAt.relativeLabel).font(.novaCaption)
                .foregroundStyle(.tertiary).frame(width: 88, alignment: .trailing)

            Menu {
                if model.isStalled(task) {
                    Button(L10n.t("ux.recover")) { model.recover(task.id) }
                } else if task.status == .running {
                    Button(L10n.t("action.pause")) { model.pause(task.id) }
                } else if task.status == .paused {
                    Button(L10n.t("action.resume")) { model.resume(task.id) }
                } else {
                    Button(L10n.t("action.proxyStart")) { model.start(task.id) }
                }
                Button(L10n.t("action.proxyStop")) { model.stop(task.id) }
                    .disabled(model.isBusy(task.id))
                Divider()
                Button(L10n.t("action.delete"), role: .destructive) { confirmDelete.value = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 20)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28)
            .disabled(model.isBusy(task.id))
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 8)
        .background(hovering ? Color.primary.opacity(0.035) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { box.value = $0 }
        .animation(.novaFade, value: hovering)
        .confirmationDialog(
            L10n.t("ux.deleteTaskTitle"),
            isPresented: confirmDelete.binding,
            titleVisibility: .visible
        ) {
            Button(L10n.t("action.delete"), role: .destructive) { model.deleteTask(task.id) }
            Button(L10n.t("action.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t("ux.deleteTaskMessage"))
        }
    }

    private func shortTokens(_ value: Int) -> String {
        if value > 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
        if value > 1_000 { return String(format: "%.1fK", Double(value) / 1_000) }
        return "\(value)"
    }
}

// MARK: - Page header

public struct PageHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    public init(title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.subtitle = subtitle; self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.novaTitle).tracking(-0.3)
                if let subtitle {
                    Text(subtitle).font(.novaCaption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            trailing
        }
        .padding(.horizontal, Nova.Space.xl)
        .padding(.top, Nova.Space.l)
        .padding(.bottom, Nova.Space.m)
    }
}

// MARK: - Task detail

public struct TaskDetailView: View {
    var taskID: Int64
    @EnvironmentObject private var model: AppModel
    @StateObject private var tabBox = UIBox(Tab.overview)
    @StateObject private var openFlows = UIBox<Set<Int64>>([])
    private var tab: Tab { tabBox.value }

    /// Which intent cards are open, by intent id. Held here so refreshes and the
    /// live timer cannot reset or misplace it.
    private func toggleFlow(_ id: Int64) {
        var open = openFlows.value
        if open.contains(id) { open.remove(id) } else { open.insert(id) }
        withAnimation(Motion.spring) { openFlows.value = open }
    }

    enum Tab: String, CaseIterable {
        case overview
        case timeline
        case findings

        var title: String {
            switch self {
            case .overview: return L10n.t("tab.overview")
            case .timeline: return L10n.t("tab.timeline")
            case .findings: return L10n.t("route.findings")
            }
        }
    }

    public init(taskID: Int64) { self.taskID = taskID }

    private var task: SecurityTask? {
        model.selectedTask?.id == taskID ? model.selectedTask : model.tasks.first(where: { $0.id == taskID })
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let task {
                header(task)
                Picker("", selection: tabBox.binding) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.m)

                switch tab {
                case .overview: overview(task)
                case .timeline: timeline(task)
                case .findings: findings(task)
                }
            } else {
                EmptyState(symbol: "questionmark.folder", title: L10n.t("tasks.notFound"), message: L10n.t("ui2.1"))
            }
        }
        .onAppear {
            if model.selectedTaskID != taskID {
                model.selectedTaskID = taskID
                model.refresh(force: true)
            }
        }
    }

    private func header(_ task: SecurityTask) -> some View {
        VStack(alignment: .leading, spacing: Nova.Space.m) {
            HStack {
                Button {
                    model.route = .tasks
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.05), in: Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("tasks.back"))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Nova.Space.s) {
                        Text(task.displayTitle).font(.novaTitle).tracking(-0.3)
                        StatusChip(task.status.l10nName, tint: Nova.statusColor(task.status))
                    }
                    Text(task.goal).font(.novaBody).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                controls(task)
            }

            if !model.hasUsableLLM {
                HStack(spacing: 6) {
                    Image(systemName: "cpu").font(.system(size: 10, weight: .semibold))
                    Text(L10n.t("ux.noModelHint")).font(.novaCaption)
                    Spacer(minLength: 8)
                    Button(L10n.t("ux.onboard.configureModel")) { model.route = .llm }
                        .buttonStyle(.plain)
                        .font(.novaCaption)
                        .foregroundStyle(Nova.accent)
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .help(L10n.t("ux.startNoModel"))
            }

            HStack(spacing: Nova.Space.l) {
                metric(L10n.t("label.rounds"), "\(model.roundNo)")
                metric("Token", "\(model.selectedTask?.tokensUsed ?? 0)")
                metric(L10n.t("kind.intent"), "\(model.nodes.filter { $0.kind == .intent }.count)")
                metric(L10n.t("kind.fact"), "\(model.nodes.filter { $0.kind == .fact }.count)")
                metric(L10n.t("route.findings"), "\(model.findings.filter { $0.taskID == taskID }.count)")
                Spacer()
            }
        }
        .padding(.horizontal, Nova.Space.xl)
        .padding(.top, Nova.Space.l)
        .padding(.bottom, Nova.Space.m)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).sectionLabel()
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
        }
    }

    private func controls(_ task: SecurityTask) -> some View {
        HStack(spacing: Nova.Space.s) {
            ActionChip(L10n.t("action.report"), symbol: "doc.text", tint: .secondary) { model.makeTaskReport(task) }
            ActionChip(L10n.t("route.traffic"), symbol: "arrow.left.arrow.right", tint: .secondary) { model.route = .traffic }
            Group {
                if model.isStalled(task) {
                    // Status says running but no loop owns it: reattaching is the only way out.
                    ActionChip(L10n.t("ux.recover"), symbol: "bolt.fill", tint: .orange) { model.recover(task.id) }
                } else {
                    switch task.status {
                    case .running:
                        ActionChip(L10n.t("action.pause"), symbol: "pause.fill", tint: .orange) { model.pause(task.id) }
                        ActionChip(L10n.t("action.proxyStop"), symbol: "stop.fill", tint: .red) { model.stop(task.id) }
                    case .paused:
                        ActionChip(L10n.t("action.resume"), symbol: "play.fill", tint: Color(red: 0.15, green: 0.68, blue: 0.55)) { model.resume(task.id) }
                        ActionChip(L10n.t("action.proxyStop"), symbol: "stop.fill", tint: .red) { model.stop(task.id) }
                    default:
                        ActionChip(model.isBusy(task.id) ? L10n.t("ux.starting") : L10n.t("action.proxyStart"), symbol: "play.fill") { model.start(task.id) }
                    }
                }
            }
            .disabled(model.isBusy(task.id))
            .opacity(model.isBusy(task.id) ? 0.6 : 1)
        }
    }

    private func overview(_ task: SecurityTask) -> some View {
        ScrollView {
            HStack(alignment: .top, spacing: Nova.Space.l) {
                VStack(spacing: Nova.Space.l) {
                    intentsCard
                    activityCard
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: Nova.Space.l) {
                    targetCard(task)
                    compositionCard
                }
                .frame(width: 280)
            }
            .padding(.horizontal, Nova.Space.xl)
            .padding(.bottom, Nova.Space.xl)
        }
    }

    private var intentsCard: some View {
        let board = ExecutionFlow.build(
            nodes: model.nodes, edges: model.edges, runs: model.agentRuns,
            activity: model.activity, findings: model.findings, taskID: taskID
        )
        let live = task?.status == .running && !(task.map { model.isStalled($0) } ?? false)
        return VStack(alignment: .leading, spacing: Nova.Space.s) {
            SectionHeader(L10n.t("card.intents")) {
                HStack(spacing: Nova.Space.s) {
                    if board.runningCount > 0 {
                        StatusChip(L10n.f("tasks.flow.runningChip", board.runningCount), tint: Nova.accent)
                    }
                    Text(L10n.f("count.items", board.intents.count))
                        .font(.novaCaption).foregroundStyle(.secondary)
                }
            }
            if board.intents.isEmpty {
                Text(L10n.t("empty.noIntents")).font(.novaCallout).foregroundStyle(.tertiary)
            } else {
                ForEach(board.intents.prefix(6)) { flow in
                    IntentFlowCard(
                        flow: flow,
                        live: live,
                        expanded: openFlows.value.contains(flow.id),
                        onToggle: { toggleFlow(flow.id) }
                    )
                }
                if board.intents.count > 6 {
                    Text(L10n.f("tasks.moreIntents", board.intents.count - 6))
                        .font(.novaMicro).foregroundStyle(.tertiary)
                }
            }
        }
        .animation(Motion.spring, value: board.signature)
    }

    private var activityCard: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                SectionHeader(L10n.t("card.recentActivity"))
                let events = model.activity.filter { $0.taskID == taskID }.prefix(10)
                if events.isEmpty {
                    Text(L10n.t("empty.noActivity")).font(.novaCallout).foregroundStyle(.tertiary)
                } else {
                    ForEach(Array(events)) { ActivityRow(event: $0) }
                }
            }
        }
    }

    private func targetCard(_ task: SecurityTask) -> some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                SectionHeader(L10n.t("card.target"))
                Text(task.goal).font(.novaCallout).textSelection(.enabled)
                if !task.detail.isEmpty {
                    Text(task.detail).font(.novaCaption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Divider().opacity(0.4)
                KVRow(L10n.t("task.exploration"), "#\(task.explorationID)", mono: true)
                KVRow(L10n.t("task.createdAt"), task.createdAt.shortTime)
            }
        }
    }

    private var compositionCard: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                SectionHeader(L10n.t("card.composition"))
                let counts = Dictionary(grouping: model.nodes, by: \.kind).mapValues(\.count)
                ForEach(NodeKind.allCases, id: \.self) { kind in
                    HStack(spacing: Nova.Space.xs) {
                        Circle().fill(Nova.kindColor(kind)).frame(width: 6, height: 6)
                        Text(kind.l10nName).font(.novaMicro).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(counts[kind] ?? 0)")
                            .font(.novaMonoSmall).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func timeline(_ task: SecurityTask) -> some View {
        let board = ExecutionFlow.build(
            nodes: model.nodes, edges: model.edges, runs: model.agentRuns,
            activity: model.activity, findings: model.findings, taskID: taskID
        )
        // A task the UI calls running but no loop owns is not live: no pulse, no timer.
        let live = task.status == .running && !model.isStalled(task)
        return ScrollView {
            VStack(alignment: .leading, spacing: Nova.Space.l) {
                liveStatus(task)
                if !board.plannerRuns.isEmpty {
                    plannerCard(board)
                }
                if board.intents.isEmpty && board.plannerRuns.isEmpty {
                    EmptyState(symbol: "clock", title: L10n.t("tasks.timelineEmpty.title"), message: L10n.t("tasks.timelineEmpty.message"))
                } else {
                    flowCard(board, live: live)
                }
                eventCard(task, board: board)
            }
            .padding(.horizontal, Nova.Space.xl)
            .padding(.bottom, Nova.Space.xl)
        }
    }

    /// One card per intent: the unit a person actually wants to open and read.
    private func flowCard(_ board: ExecutionFlow.Board, live: Bool) -> some View {
        VStack(alignment: .leading, spacing: Nova.Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Nova.Space.s) {
                Text(L10n.t("tasks.flow.title")).font(.novaSection).tracking(-0.1)
                Text(L10n.f("tasks.flow.summary", board.intents.count, board.totalRuns))
                    .font(.novaCaption).foregroundStyle(.secondary)
                Spacer()
                if board.runningCount > 0 {
                    StatusChip(L10n.f("tasks.flow.runningChip", board.runningCount), tint: Nova.accent)
                }
            }
            .padding(.horizontal, 2)

            if board.intents.isEmpty {
                Text(L10n.t("tasks.intentsEmpty.message"))
                    .font(.novaCallout).foregroundStyle(.tertiary)
                    .padding(.horizontal, 2)
            } else {
                ForEach(board.intents) { flow in
                    IntentFlowCard(
                        flow: flow,
                        live: live,
                        expanded: openFlows.value.contains(flow.id),
                        onToggle: { toggleFlow(flow.id) }
                    )
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: Motion.entranceOffset)),
                            removal: .opacity
                        ))
                }
            }
        }
        .animation(Motion.spring, value: board.signature)
    }

    private func plannerCard(_ board: ExecutionFlow.Board) -> some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.xs) {
                SectionHeader(L10n.t("tasks.flow.plannerCard")) {
                    Text("\(board.plannerRuns.count)")
                        .font(.novaCaption).foregroundStyle(.secondary)
                }
                ForEach(board.plannerRuns.suffix(4)) { run in
                    AgentRunRow(run: run)
                }
            }
        }
    }

    /// Raw tool/event stream. It stays because it is the unedited evidence trail.
    private func eventCard(_ task: SecurityTask, board: ExecutionFlow.Board) -> some View {
        let events = model.activity.filter { $0.taskID == taskID }
        return Group {
            if !events.isEmpty {
                NovaCard {
                    VStack(alignment: .leading, spacing: 0) {
                        SectionHeader(L10n.t("tasks.toolEvents")) {
                            Text("\(events.count)").font(.novaCaption).foregroundStyle(.secondary)
                        }
                        ForEach(events) { event in
                            HStack(alignment: .top, spacing: Nova.Space.m) {
                                Text(event.createdAt.clockTime)
                                    .font(.novaMonoSmall)
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 62, alignment: .trailing)
                                Rectangle().fill(Nova.hairline).frame(width: 1)
                                ActivityRow(event: event)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
    }

    /// Live strip while the engine is working: round, active workers, tokens burned.
    @ViewBuilder
    private func liveStatus(_ task: SecurityTask) -> some View {
        let runningIntents = model.nodes.filter { $0.kind == .intent && $0.state == .running }
        let allIntents = model.nodes.filter { $0.kind == .intent }
        let live = !model.isStalled(task)
        if task.status == .running {
            HStack(spacing: Nova.Space.s) {
                if live {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "bolt.slash.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.orange)
                }
                Text(L10n.f("tasks.liveRound", model.roundNo))
                    .font(.novaCaption)
                Text("·").font(.novaCaption).foregroundStyle(.tertiary)
                if runningIntents.isEmpty {
                    Text(L10n.t("tasks.livePlanning")).font(.novaCaption).foregroundStyle(.secondary)
                } else {
                    Text(L10n.f("tasks.liveWorkers", runningIntents.count))
                        .font(.novaCaption).foregroundStyle(.secondary)
                    ForEach(runningIntents.prefix(3)) { node in
                        Text("#\(node.id)")
                            .font(.novaMonoSmall)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Nova.accent.opacity(0.15)))
                    }
                }
                Text("·").font(.novaCaption).foregroundStyle(.tertiary)
                Text(L10n.f("tasks.liveIntents", allIntents.count))
                    .font(.novaCaption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(systemName: "cpu").font(.system(size: 9, weight: .semibold))
                    Text(L10n.f("tasks.liveTokens", FlowFormat.tokens(task.tokensUsed)))
                        .font(.novaMonoSmall).monospacedDigit()
                }
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Nova.Space.m)
            .padding(.vertical, Nova.Space.s)
            .background(
                RoundedRectangle(cornerRadius: Nova.Radius.chip, style: .continuous)
                    .fill(Nova.accent.opacity(live ? 0.08 : 0.04))
            )
            .animation(Motion.snap, value: runningIntents.count)
        }
    }

    private func findings(_ task: SecurityTask) -> some View {
        ScrollView {
            let items = model.findings.filter { $0.taskID == taskID }
            if items.isEmpty {
                EmptyState(symbol: "checkmark.shield", title: L10n.t("empty.noFindings"), message: L10n.t("tasks.findingsEmpty.message"))
            } else {
                VStack(spacing: Nova.Space.s) {
                    ForEach(items) { finding in
                        FindingRow(finding: finding, showTask: false)
                            .contentShape(Rectangle())
                            .onTapGesture { model.openFinding(finding.id) }
                    }
                }
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.xl)
            }
        }
    }

    private func traffic(_ task: SecurityTask) -> some View {
        ScrollView {
            let items = model.exchanges.filter { $0.taskID == taskID }
            if items.isEmpty {
                EmptyState(symbol: "arrow.left.arrow.right", title: L10n.t("tasks.trafficEmpty.title"), message: L10n.t("tasks.trafficEmpty.message"))
            } else {
                VStack(spacing: 0) {
                    ForEach(items) { exchange in
                        ExchangeRow(exchange: exchange)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                model.selectedExchangeID = exchange.id
                                model.route = .traffic
                            }
                        Divider().opacity(0.4)
                    }
                }
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.xl)
            }
        }
    }
}

// MARK: - Finding row

struct FindingRow: View {
    var finding: Finding
    var showTask: Bool = true

    var body: some View {
        NovaCard(padding: Nova.Space.m) {
            HStack(alignment: .top, spacing: Nova.Space.m) {
                SeverityPill(finding.severity)
                    .frame(width: 58, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: Nova.Space.s) {
                        Text(finding.name).font(.novaBody.weight(.medium)).lineLimit(1)
                        if !finding.vulnClass.isEmpty {
                            Text(finding.vulnClass).font(.novaMonoSmall).foregroundStyle(.secondary)
                        }
                    }
                    Text(finding.summary).font(.novaCaption).foregroundStyle(.secondary).lineLimit(2)
                    HStack(spacing: Nova.Space.s) {
                        StatusChip(finding.status.l10nName, tint: finding.status == .confirmed ? Color(red: 0.15, green: 0.68, blue: 0.55) : .secondary)
                        if finding.poeLevel > 0 {
                            StatusChip("POE \(finding.poeLevel)", tint: Nova.accent)
                        }
                        Text(finding.createdAt.relativeLabel).font(.novaMicro).foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.quaternary)
            }
        }
    }
}

// MARK: - Exchange row

struct ExchangeRow: View {
    var exchange: Exchange

    private var statusColor: Color {
        switch exchange.statusCode {
        case 200..<300: return Color(red: 0.15, green: 0.68, blue: 0.55)
        case 300..<400: return .orange
        case 400..<500: return Color(red: 0.92, green: 0.36, blue: 0.28)
        case 500...: return Color(red: 0.92, green: 0.26, blue: 0.28)
        default: return .secondary
        }
    }

    var body: some View {
        HStack(spacing: Nova.Space.m) {
            Text(exchange.method)
                .font(.novaMicro)
                .foregroundStyle(Nova.accent)
                .frame(width: 54, alignment: .leading)
            Text(exchange.path.isEmpty ? "/" : exchange.path)
                .font(.novaMonoSmall)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(exchange.host).font(.novaCaption).foregroundStyle(.secondary).lineLimit(1)
            Text("\(exchange.statusCode)")
                .font(.novaMonoSmall)
                .foregroundStyle(statusColor)
                .frame(width: 30, alignment: .trailing)
            Text("\(exchange.durationMS)ms")
                .font(.novaMonoSmall)
                .foregroundStyle(.tertiary)
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
    }
}
