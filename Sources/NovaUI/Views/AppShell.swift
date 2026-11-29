import SwiftUI
import NovaCore

// MARK: - Shell

public struct AppShell: View {
    @StateObject private var motion = MotionObserver.shared
    @EnvironmentObject private var model: AppModel
    @StateObject private var columns = UIBox<NavigationSplitViewVisibility>(.all)
    @StateObject private var errorSheet = UIBox(false)

    public init() {}

    private func applyLaunchRoute() {
        if let index = CommandLine.arguments.firstIndex(of: "--report"),
           index + 1 < CommandLine.arguments.count,
           let findingID = Int64(CommandLine.arguments[index + 1]) {
            model.openReport(findingID: findingID)
        }
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--route"), index + 1 < args.count else { return }
        switch args[index + 1] {
        case "tasks": model.route = .tasks
        case "findings": model.route = .findings
        case "assets": model.route = .assets
        case "graph": model.route = .graph
        case "traffic": model.route = .traffic
        case "chat": model.route = .chat
        case "agents": model.route = .agents
        case "llm": model.route = .llm
        case "intercept": model.route = .intercept
        case "tools": model.route = .tools
        case "logs": model.route = .logs
        case "usage": model.route = .usage
        case "workspace": model.route = .workspace
        case "extensions": model.route = .extensions
        case "settings": model.route = .settings
        case "task":
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 900_000_000)
                if let first = model.tasks.first { model.selectTask(first.id) }
            }
        case "retest":
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if let first = model.findings.first {
                    model.openFinding(first.id)
                    model.retest(first.id)
                }
            }
        case "report":
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                if let task = model.tasks.first { model.makeTaskReport(task) }
            }
        case "finding":
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 900_000_000)
                if let first = model.findings.first { model.openFinding(first.id) }
            }
        default: model.route = .dashboard
        }
    }

    public var body: some View {
        NavigationSplitView(columnVisibility: columns.binding) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 228, max: 300)
        } detail: {
            ContentRouter()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppBackground())
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear { Appearance.apply(model.appearance) }
        .environment(\.reduceMotion, motion.reduce)
        .overlay(alignment: .bottom) {
            if let banner = model.banner {
                // An error stays put and can be reopened; a confirmation fades.
                BannerToast(
                    text: banner,
                    isError: banner == model.lastError,
                    open: banner == model.lastError ? { errorSheet.value = true } : nil,
                    dismiss: {
                        if banner == model.lastError { model.dismissError() } else { model.clearBanner() }
                    }
                )
                .padding(.bottom, Nova.Space.xl)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .animation(.novaMomentum, value: banner)
            }
        }
        .sheet(isPresented: $model.showNewTask) {
            NewTaskSheet().environmentObject(model)
        }
        .sheet(isPresented: errorSheet.binding) {
            ErrorDetailSheet()
                .environmentObject(model)
        }
        .sheet(isPresented: Binding(
            get: { model.showCommandPalette },
            set: { model.showCommandPalette = $0 }
        )) {
            CommandPaletteView()
                .environmentObject(model)
        }
        .sheet(item: Binding(
            get: { model.report },
            set: { model.report = $0 }
        )) { preview in
            ReportSheet(preview: preview)
                .environmentObject(model)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: Nova.Space.xs) {
                    if model.isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                            .frame(width: 18, height: 18)
                            .help(L10n.t("ux.refreshing"))
                    }
                    if model.lastError != nil {
                        ToolbarIconButton("exclamationmark.triangle.fill", help: L10n.t("ux.errorHint"), tint: Color(red: 0.92, green: 0.26, blue: 0.28)) {
                            errorSheet.value = true
                        }
                    }
                    ToolbarIconButton("magnifyingglass", help: L10n.t("appShell.searchHelp")) {
                        model.showCommandPalette = true
                    }
                    ToolbarIconButton("arrow.clockwise", help: L10n.t("action.refresh")) {
                        model.refresh(force: true)
                    }
                    if model.counts.pendingApprovals > 0 {
                        ToolbarIconButton("hand.raised.fill", help: L10n.t("appShell.pendingHelp"), tint: .orange) {
                            model.route = .intercept
                        }
                    }
                }
            }
        }
        .onAppear {
            applyLaunchRoute()
            if ProcessInfo.processInfo.arguments.contains("--demo") {
                model.bootstrapDemo()
            } else {
                model.seedDemo()
            }
        }
    }
}

// MARK: - Content router

struct ContentRouter: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.reduceMotion) private var reduceMotion

    var body: some View {
        routed
            // Floor for the detail column: at the 1080pt window minimum the sidebar
            // takes 228 and the two-column pages need ~700 to keep their gutters.
            .frame(minWidth: 700)
            .id(model.route?.pageKey ?? "dashboard")
            .transition(.asymmetric(
                insertion: reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 10)),
                removal: .opacity
            ))
            .animation(reduceMotion ? .easeOut(duration: 0.18) : .novaSpring, value: model.route?.pageKey)
    }

    @ViewBuilder
    private var routed: some View {
        switch model.route ?? .dashboard {
        case .dashboard:
            DashboardView()
        case .tasks:
            TasksView()
        case .task(let id):
            TaskDetailView(taskID: id)
        case .findings:
            FindingsView()
        case .finding(let id):
            FindingDetailView(findingID: id)
        case .assets:
            AssetsView()
        case .graph:
            GraphView()
        case .traffic:
            TrafficView()
        case .chat:
            ChatView()
        case .agents:
            AgentsView()
        case .llm:
            LLMView()
        case .intercept:
            InterceptView()
        case .tools:
            ToolsView()
        case .logs:
            LogsView()
        case .usage:
            UsageView()
        case .workspace:
            WorkspaceView()
        case .extensions:
            ExtensionsView()
        case .settings:
            SettingsView()
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject private var model: AppModel

    private struct Item: Identifiable {
        var id: Route
        var title: String
        var symbol: String
        var badge: Int?
        var badgeTint: Color = Nova.accent
    }

    private var workItems: [Item] {
        [
            Item(id: .dashboard, title: L10n.t("route.dashboard"), symbol: "rectangle.3.group"),
            Item(id: .tasks, title: L10n.t("route.tasks"), symbol: "list.bullet.rectangle.portrait", badge: model.counts.runningTasks, badgeTint: Color(red: 0.15, green: 0.68, blue: 0.55)),
            Item(id: .findings, title: L10n.t("route.findings"), symbol: "exclamationmark.shield", badge: model.counts.findings > 0 ? model.counts.findings : nil),
            Item(id: .assets, title: L10n.t("route.assets"), symbol: "cube.transparent", badge: nil),
            Item(id: .graph, title: L10n.t("route.graph"), symbol: "point.3.connected.trianglepath.dotted", badge: nil),
            Item(id: .traffic, title: L10n.t("route.traffic"), symbol: "arrow.left.arrow.right", badge: nil),
            Item(id: .chat, title: L10n.t("route.chat"), symbol: "bubble.left.and.bubble.right", badge: nil),
        ]
    }

    private var systemItems: [Item] {
        [
            Item(id: .agents, title: L10n.t("route.agents"), symbol: "person.2.badge.gearshape", badge: nil),
            Item(id: .llm, title: L10n.t("route.llm"), symbol: "cpu", badge: nil),
            Item(id: .intercept, title: L10n.t("route.intercept"), symbol: "hand.raised", badge: model.counts.pendingApprovals > 0 ? model.counts.pendingApprovals : nil, badgeTint: .orange),
            Item(id: .tools, title: L10n.t("route.tools"), symbol: "wrench.and.screwdriver", badge: nil),
            Item(id: .logs, title: L10n.t("route.logs"), symbol: "list.bullet.rectangle", badge: nil),
            Item(id: .usage, title: L10n.t("route.usage"), symbol: "chart.bar", badge: nil),
            Item(id: .workspace, title: L10n.t("route.workspace"), symbol: "folder", badge: nil),
            Item(id: .extensions, title: L10n.t("route.extensions"), symbol: "puzzlepiece.extension", badge: nil),
            Item(id: .settings, title: L10n.t("route.settings"), symbol: "slider.horizontal.3", badge: nil),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            brand
            List(selection: Binding(get: { model.route }, set: { model.route = $0 })) {
                Section {
                    ForEach(workItems) { row($0) }
                } header: {
                    Text(L10n.t("group.workbench")).sectionLabel()
                }
                Section {
                    ForEach(systemItems) { row($0) }
                } header: {
                    Text(L10n.t("group.system")).sectionLabel()
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            footer
        }
    }

    private var brand: some View {
        HStack(spacing: Nova.Space.s) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Nova.brandGradient)
                    .frame(width: 26, height: 26)
                Image(systemName: "scope")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }
            .shadow(color: Nova.accent.opacity(0.35), radius: 6, y: 2)
            VStack(alignment: .leading, spacing: 0) {
                Text("ARTEX Nova")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(-0.2)
                Text("Offensive Console")
                    .font(.system(size: 9.5, weight: .medium))
                    .tracking(0.4)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, Nova.Space.m)
        .padding(.top, Nova.Space.m)
        .padding(.bottom, Nova.Space.s)
    }

    private func row(_ item: Item) -> some View {
        HStack(spacing: Nova.Space.s) {
            Image(systemName: item.symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 16)
                .foregroundStyle(.secondary)
            Text(item.title)
                .font(.novaBody)
            Spacer(minLength: 4)
            if let badge = item.badge, badge > 0 {
                Text("\(badge)")
                    .font(.novaMicro)
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(item.badgeTint.opacity(0.16), in: Capsule())
                    .foregroundStyle(item.badgeTint)
            }
        }
        .padding(.vertical, 1)
        .tag(item.id)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.5)
            HStack(spacing: 6) {
                Dot(color: model.counts.runningTasks > 0 ? Color(red: 0.15, green: 0.68, blue: 0.55) : .secondary,
                    pulsing: model.counts.runningTasks > 0)
                Text(model.counts.runningTasks > 0 ? L10n.f("appShell.engineRunning", model.counts.runningTasks) : L10n.t("ui.44"))
                    .font(.novaCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if model.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.6)
                        .frame(width: 12, height: 12)
                        .help(L10n.t("ux.refreshing"))
                }
                Text(String(format: "%.0f ms", model.startupMilliseconds))
                    .font(.novaMonoSmall)
                    .foregroundStyle(.tertiary)
                    .help(L10n.t("appShell.coldStart"))
            }
            .padding(.horizontal, Nova.Space.m)
            .padding(.vertical, Nova.Space.s)

            if !model.stalledTasks.isEmpty {
                Button {
                    model.route = .tasks
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.slash.fill").font(.system(size: 9, weight: .semibold))
                        Text(L10n.f("ux.stalledCount", model.stalledTasks.count)).font(.novaCaption)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, Nova.Space.m)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("ux.stalledHint"))
            }
        }
    }
}

// MARK: - Banner

/// One toast for both channels: a confirmation fades by itself, an error stays
/// until it is dismissed and can be reopened in full.
struct BannerToast: View {
    var text: String
    var isError: Bool
    var open: (() -> Void)?
    var dismiss: () -> Void

    var body: some View {
        HStack(spacing: Nova.Space.s) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isError ? Color(red: 0.92, green: 0.26, blue: 0.28) : Nova.accent)
            Text(text)
                .font(.novaBody)
                .lineLimit(isError ? 3 : 2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let open {
                Button(L10n.t("ux.errorDetails")) { open() }
                    .buttonStyle(.plain)
                    .font(.novaCaption)
                    .foregroundStyle(Nova.accent)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .help(L10n.t("ux.dismiss"))
        }
        .padding(.horizontal, Nova.Space.l)
        .padding(.vertical, Nova.Space.m)
        .frame(width: isError ? 560 : 420)
        .materialPanel(.regularMaterial, corner: 12)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isError ? Color(red: 0.92, green: 0.26, blue: 0.28).opacity(0.35) : .clear, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 20, y: 8)
        .onTapGesture { open?() }
    }
}

// MARK: - Error detail

struct ErrorDetailSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Nova.Space.l) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.t("ux.errorDetails")).font(.novaTitle).tracking(-0.3)
                Spacer()
                if let at = model.lastErrorAt {
                    Text(at.shortTime).font(.novaMonoSmall).foregroundStyle(.tertiary)
                }
            }
            ScrollView {
                Text(model.lastError ?? "")
                    .font(.novaMono)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 180)
            .padding(Nova.Space.m)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack {
                Button(L10n.t("ux.copy")) { model.copy(model.lastError ?? "") }
                Spacer()
                Button(L10n.t("ux.dismiss")) {
                    model.dismissError()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(L10n.t("action.close")) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Nova.Space.xl)
        .frame(width: 560)
        .background(AppBackground())
        .onExitCommand { dismiss() }
    }
}

// MARK: - Loading / first-run helpers

/// Lists render empty before the first snapshot lands; that gap is "loading",
/// not "nothing here", and needs to look different.
struct UXLoading: View {
    var text: String = L10n.t("ux.loading")

    var body: some View {
        VStack(spacing: Nova.Space.m) {
            ProgressView().controlSize(.small)
            Text(text).font(.novaCaption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Nova.Space.xxl)
    }
}

/// A task the UI calls running while no engine loop owns it: say so, and offer
/// the one action that fixes it. `compact` fits the 74pt status column; the whole
/// badge is the button, so the fix is one click from wherever it is shown.
struct StalledBadge: View {
    var compact = false
    var onRecover: () -> Void

    var body: some View {
        Button(action: onRecover) {
            HStack(spacing: 4) {
                Image(systemName: "bolt.slash.fill").font(.system(size: 9, weight: .semibold))
                Text(compact ? L10n.t("ux.stalledShort") : L10n.t("ux.stalled"))
                    .font(.novaMicro)
                    .lineLimit(1)
                if !compact {
                    Text(L10n.t("ux.recover"))
                        .font(.novaMicro)
                        .foregroundStyle(Nova.accent)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.orange.opacity(0.14), in: Capsule())
            .foregroundStyle(.orange)
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L10n.t("ux.stalledHint"))
    }
}

/// First-run empty state: an empty list is not guidance, two next steps are.
struct FirstRunCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: Nova.Space.m) {
            Image(systemName: "scope")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Nova.accent.opacity(0.55))
                .frame(width: 60, height: 60)
                .background(Nova.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Text(L10n.t("ux.onboard.title")).font(.novaTitle).tracking(-0.3)
            Text(L10n.t("ux.onboard.message"))
                .font(.novaBody)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: Nova.Space.s) {
                Button(L10n.t("action.newTask")) { model.showNewTask = true }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("n", modifiers: [.command])
                Button(L10n.t("ux.onboard.configureModel")) { model.route = .llm }
                    .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Nova.Space.xxl)
    }
}
