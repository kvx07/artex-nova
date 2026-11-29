import SwiftUI
import NovaCore

// MARK: - Dashboard

public struct DashboardView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var appeared = UIBox(false)

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Nova.Space.xl) {
                hero
                    .entrance(appeared.value, delay: 0)
                kpis
                    .entrance(appeared.value, delay: 0.04)
                HStack(alignment: .top, spacing: Nova.Space.l) {
                    VStack(spacing: Nova.Space.l) {
                        recentTasks
                        recentFindings
                    }
                    .frame(maxWidth: .infinity)
                    situationCard
                        .frame(width: 300)
                }
                .entrance(appeared.value, delay: 0.08)
                activityCard
                    .entrance(appeared.value, delay: 0.12)
                    .animation(Motion.spring, value: model.activity.first?.id)
            }
            .padding(Nova.Space.xl)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .scrollIndicators(.never)
        .onAppear { appeared.value = true }

    }

    private var hero: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("route.dashboard")).displayText()
            }
            Spacer()
            HStack(spacing: Nova.Space.s) {
                if !model.hasUsableLLM {
                    ActionChip(L10n.t("ux.noModelHint"), symbol: "cpu", tint: .orange) {
                        model.route = .llm
                    }
                    .help(L10n.t("ux.startNoModel"))
                }
                if model.counts.pendingApprovals > 0 {
                    ActionChip(L10n.f("dashboard.pendingApprovals", model.counts.pendingApprovals), symbol: "hand.raised.fill", tint: .orange) {
                        model.route = .intercept
                    }
                }
                Button {
                    model.showNewTask = true
                } label: {
                    Label(L10n.t("action.newTask"), systemImage: "plus")
                        .font(.novaHeadline)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut("n", modifiers: [.command])
            }
        }
    }

    private var kpis: some View {
        HStack(alignment: .top, spacing: Nova.Space.m) {
            StatTile(title: L10n.t("card.assets"), value: "\(model.counts.assets)", symbol: "cube.transparent", tint: Nova.accent)
            StatTile(title: L10n.t("route.tasks"), value: "\(model.counts.tasks)", caption: L10n.f("kpi.running", model.counts.runningTasks), symbol: "list.bullet.rectangle.portrait", tint: Color(red: 0.15, green: 0.68, blue: 0.55))
            StatTile(title: L10n.t("card.findings"), value: "\(model.counts.findings)", caption: L10n.f("kpi.confirmed", model.counts.confirmedFindings), symbol: "exclamationmark.shield", tint: Color(red: 0.92, green: 0.26, blue: 0.28))
            StatTile(title: L10n.t("route.traffic"), value: "\(model.counts.exchanges)", symbol: "arrow.left.arrow.right", tint: Color(red: 0.55, green: 0.42, blue: 0.95))
        }
    }

    private var recentTasks: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                SectionHeader(L10n.t("card.recentTasks")) {
                    Button(L10n.t("action.all")) { model.route = .tasks }
                        .buttonStyle(.plain)
                        .font(.novaCaption)
                        .foregroundStyle(Nova.accent)
                }
                if model.tasks.isEmpty && !model.hasLoadedOnce {
                    UXLoading()
                        .frame(height: 220)
                } else if model.tasks.isEmpty {
                    FirstRunCard()
                        .frame(height: 260)
                } else {
                    VStack(spacing: 0) {
                        ForEach(model.tasks.prefix(6)) { task in
                            TaskRowCompact(task: task)
                                .contentShape(Rectangle())
                                .onTapGesture { model.selectTask(task.id) }
                            if task.id != model.tasks.prefix(6).last?.id {
                                Divider().opacity(0.5)
                            }
                        }
                    }
                }
            }
        }
    }

    private var recentFindings: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                SectionHeader(L10n.t("card.recentFindings")) {
                    Button(L10n.t("action.all")) { model.route = .findings }
                        .buttonStyle(.plain)
                        .font(.novaCaption)
                        .foregroundStyle(Nova.accent)
                }
                if model.findings.isEmpty {
                    HStack(spacing: Nova.Space.s) {
                        Image(systemName: "checkmark.shield")
                            .foregroundStyle(.tertiary)
                        Text(L10n.t("empty.noFindings"))
                            .font(.novaCallout).foregroundStyle(.tertiary)
                        Spacer()
                    }
                    .padding(.vertical, Nova.Space.s)
                } else {
                    ForEach(model.findings.prefix(3)) { finding in
                        FindingRow(finding: finding)
                            .contentShape(Rectangle())
                            .onTapGesture { model.openFinding(finding.id) }
                    }
                }
            }
        }
    }

    private var situationCard: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                SectionHeader(L10n.t("card.situation"))
                let total = max(1, model.findings.count)
                ForEach(model.severitySummary, id: \.0) { severity, count in
                    HStack(spacing: Nova.Space.s) {
                        Circle().fill(Nova.severityColor(severity)).frame(width: 7, height: 7)
                        Text(severity.l10nName).font(.novaCallout).foregroundStyle(.secondary)
                        Spacer()
                        CoverageBar(value: Double(count) / Double(total), tint: Nova.severityColor(severity))
                            .frame(width: 70)
                        Text("\(count)").font(.novaMonoSmall).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 22, alignment: .trailing)
                    }
                }
                Divider().opacity(0.5)
                HStack(alignment: .firstTextBaseline) {
                    Text(L10n.t("card.coverage")).font(.novaCallout).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(model.coverageRatio * 100))")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("%").font(.novaCaption).foregroundStyle(.secondary)
                }
                CoverageBar(value: model.coverageRatio)
                ForEach(model.coverage, id: \.0) { type, total, covered in
                    HStack {
                        Text(type.l10nName).font(.novaCaption).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(covered)/\(total)").font(.novaMonoSmall).foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private var activityCard: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                SectionHeader(L10n.t("card.activity"))
                if model.activity.isEmpty {
                    Text(L10n.t("empty.noActivity")).font(.novaCallout).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, Nova.Space.l)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.activity.prefix(12)) { event in
                            ActivityRow(event: event)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Shared rows

struct TaskRowCompact: View {
    var task: SecurityTask
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: Nova.Space.m) {
            ZStack {
                Circle().fill(Nova.statusColor(task.status).opacity(0.14)).frame(width: 26, height: 26)
                Image(systemName: task.status == .running ? "bolt.fill" : "scope")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Nova.statusColor(task.status))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(task.displayTitle).font(.novaBody.weight(.medium)).lineLimit(1)
                Text(task.goal).font(.novaCaption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if model.isStalled(task) {
                StalledBadge { model.recover(task.id) }
            } else if task.status == .running {
                Text(L10n.t("status.running"))
                    .font(.novaMicro)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Nova.statusColor(.running).opacity(0.14), in: Capsule())
                    .foregroundStyle(Nova.statusColor(.running))
            }
            Text(task.createdAt.relativeLabel)
                .font(.novaCaption)
                .foregroundStyle(.tertiary)
                .frame(width: 70, alignment: .trailing)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.quaternary)
        }
        .padding(.vertical, 7)
    }
}

struct ActivityRow: View {
    var event: ActivityEvent

    private var symbol: String {
        switch event.kind {
        case .task: return "flag"
        case .planner: return "brain"
        case .worker: return "hammer"
        case .tool: return "terminal"
        case .finding: return "exclamationmark.triangle"
        case .traffic: return "arrow.left.arrow.right"
        case .approval: return "hand.raised"
        case .system: return "gearshape"
        case .error: return "xmark.octagon"
        }
    }

    private var tint: Color {
        switch event.kind {
        case .finding, .error: return Color(red: 0.92, green: 0.26, blue: 0.28)
        case .approval: return .orange
        case .traffic: return Color(red: 0.55, green: 0.42, blue: 0.95)
        case .planner: return Nova.accent
        default: return .secondary
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Nova.Space.s) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16, height: 16)
                .background(tint.opacity(0.10), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.novaCallout).lineLimit(2)
                if !event.detail.isEmpty {
                    Text(event.detail).font(.novaCaption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            Text(event.createdAt.clockTime)
                .font(.novaMonoSmall)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 5)
    }
}

// MARK: - New task sheet

public struct NewTaskForm {
    public var name = ""
    public var goal = ""
    public var detail = ""
    public init() {}
}

public struct NewTaskSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var form = UIBox(NewTaskForm())
    private var name: String { form.value.name }
    private var goal: String { form.value.goal }
    private var detail: String { form.value.detail }
    @FocusState private var goalFocused: Bool

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: Nova.Space.l) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("action.newTask")).font(.novaTitle).tracking(-0.3)
                    Text(L10n.t("ui.18"))
                        .font(.novaCaption).foregroundStyle(.secondary)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: Nova.Space.s) {
                Text(L10n.t("ui.19")).sectionLabel()
                TextEditor(text: Binding(get: { form.value.goal }, set: { form.value.goal = $0 }))
                    .font(.novaBody)
                    .frame(height: 84)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(goalFocused ? Nova.accent.opacity(0.5) : Color.clear, lineWidth: 1)
                    )
                    .focused($goalFocused)
                    .overlay(alignment: .topLeading) {
                        if goal.isEmpty {
                            Text(L10n.t("ui.20"))
                                .font(.novaBody).foregroundStyle(.tertiary)
                                .padding(.horizontal, 13).padding(.vertical, 12)
                                .allowsHitTesting(false)
                        }
                    }
            }

            HStack(spacing: Nova.Space.m) {
                VStack(alignment: .leading, spacing: Nova.Space.s) {
                    Text(L10n.t("ui.21")).sectionLabel()
                    TextField(L10n.t("ui.22"), text: Binding(get: { form.value.name }, set: { form.value.name = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: Nova.Space.s) {
                    Text(L10n.t("ui.23")).sectionLabel()
                    TextField(L10n.t("ui.24"), text: Binding(get: { form.value.detail }, set: { form.value.detail = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: Nova.Space.m) {
                if model.hasUsableLLM {
                    Text(L10n.f("dashboard.defaultModel", model.defaultProfile?.name ?? L10n.t("ui.25")))
                        .font(.novaCaption).foregroundStyle(.secondary)
                } else {
                    Label(L10n.t("ux.noModelHint"), systemImage: "cpu")
                        .font(.novaCaption).foregroundStyle(.orange)
                        .help(L10n.t("ux.startNoModel"))
                }
                Spacer()
                Button(L10n.t("action.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(model.creatingTask ? L10n.t("ux.creating") : L10n.t("ui.26")) {
                    let title = name.isEmpty ? String(goal.prefix(28)) : name
                    // Start the task that was just created, not whatever sorts first.
                    model.createTask(name: title, goal: goal, detail: detail, startImmediately: true)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(goalIsEmpty || model.creatingTask)
                .help(goalIsEmpty ? L10n.t("ux.goalRequired") : "")
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(Nova.Space.xl)
        .frame(width: 560)
        .background(AppBackground())
        .onExitCommand { dismiss() }
        .onAppear { goalFocused = true }
    }

    private var goalIsEmpty: Bool {
        goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
