import SwiftUI
import Combine
import NovaCore

extension Route {
    /// Stable identity for view transitions: detail routes keep their own page.
    public var pageKey: String {
        switch self {
        case .dashboard: return "dashboard"
        case .tasks: return "tasks"
        case .task(let id): return "task-\(id)"
        case .findings: return "findings"
        case .finding(let id): return "finding-\(id)"
        case .assets: return "assets"
        case .graph: return "graph"
        case .traffic: return "traffic"
        case .chat: return "chat"
        case .agents: return "agents"
        case .llm: return "llm"
        case .intercept: return "intercept"
        case .tools: return "tools"
        case .logs: return "logs"
        case .usage: return "usage"
        case .workspace: return "workspace"
        case .extensions: return "extensions"
        case .settings: return "settings"
        }
    }
}

public enum Route: Hashable {
    case dashboard
    case tasks
    case task(Int64)
    case findings
    case finding(Int64)
    case assets
    case graph
    case traffic
    case chat
    case agents
    case llm
    case intercept
    case tools
    case logs
    case usage
    case workspace
    case extensions
    case settings

    public var title: String {
        switch self {
        case .dashboard: return L10n.t("route.dashboard")
        case .tasks: return L10n.t("route.tasks")
        case .task: return L10n.t("route.tasks")
        case .findings: return L10n.t("route.findings")
        case .finding: return L10n.t("route.findings")
        case .assets: return L10n.t("route.assets")
        case .graph: return L10n.t("route.graph")
        case .traffic: return L10n.t("route.traffic")
        case .chat: return L10n.t("route.chat")
        case .agents: return L10n.t("route.agents")
        case .llm: return L10n.t("route.llm")
        case .intercept: return L10n.t("route.intercept")
        case .tools: return L10n.t("route.tools")
        case .logs: return L10n.t("route.logs")
        case .usage: return L10n.t("route.usage")
        case .extensions: return L10n.t("route.extensions")
        case .workspace: return L10n.t("route.workspace")
        case .settings: return L10n.t("route.settings")
        }
    }
}

// MARK: - Snapshot loaded off the main thread

/// How much of the store a refresh touches. Engine events drive the smallest
/// sufficient scope so a busy proxy does not re-query eight tables per event.
public enum RefreshScope: Int, Sendable {
    case light = 0      // counts + activity
    case traffic = 1    // + exchanges
    case full = 2       // everything
}

public struct NovaSnapshot: Sendable {
    public var scope: RefreshScope = .full
    public var counts = DashboardCounts()
    public var tasks: [SecurityTask] = []
    public var findings: [Finding] = []
    public var assets: [Asset] = []
    public var exchanges: [Exchange] = []
    public var activity: [ActivityEvent] = []
    public var nodes: [GraphNode] = []
    public var edges: [GraphEdge] = []
    public var pending: [PendingApproval] = []
    public var profiles: [LLMProfile] = []
    public var health: [Int64: LLMHealth] = [:]
    public var agents: [AgentProfile] = []
    public var rules: [InterceptRule] = []
    public var coverage: [(AssetType, Int, Int)] = []
    public var selectedTask: SecurityTask?
    public var roundNo: Int = 0
    public var latestRetests: [Int64: Retest] = [:]
    public var loadError: String?
    /// Model calls of the selected task, oldest first: the execution flow reads
    /// these by intent, so it needs the task's whole history.
    public var agentRuns: [AgentRun] = []
    /// Newest calls across all tasks, for the Agents page.
    public var recentRuns: [AgentRun] = []
    public var mcpServers: [MCPServerConfig] = []
    public var skills: [SkillEntry] = []
    public var appearance: String = "system"
    public var language: String = "zh"
    public var notifyEnabled = false
    public var webhookURL = ""
}

public struct ReportPreview: Identifiable {
    public var id = UUID()
    public var title: String
    public var markdown: String

    public init(title: String, markdown: String) {
        self.title = title
        self.markdown = markdown
    }
}

@MainActor
public final class AppModel: ObservableObject {
    public let store: Store
    public let engine: Engine

    @Published public var route: Route? = .dashboard
    @Published public var counts = DashboardCounts()
    @Published public var tasks: [SecurityTask] = []
    @Published public var findings: [Finding] = []
    @Published public var assets: [Asset] = []
    @Published public var exchanges: [Exchange] = []
    @Published public var activity: [ActivityEvent] = []
    @Published public var nodes: [GraphNode] = []
    @Published public var edges: [GraphEdge] = []
    @Published public var pending: [PendingApproval] = []
    @Published public var profiles: [LLMProfile] = []
    @Published public var health: [Int64: LLMHealth] = [:]
    @Published public var agents: [AgentProfile] = []
    @Published public var rules: [InterceptRule] = []
    @Published public var coverage: [(AssetType, Int, Int)] = []
    @Published public var selectedTask: SecurityTask?
    @Published public var roundNo: Int = 0
    @Published public var latestRetests: [Int64: Retest] = [:]
    @Published public var agentRuns: [AgentRun] = []
    @Published public var recentRuns: [AgentRun] = []
    @Published public var mcpServers: [MCPServerConfig] = []
    @Published public var skills: [SkillEntry] = []
    @Published public var appearance: String = "system"
    @Published public var language: String = "zh"
    @Published public var notifyEnabled = false
    @Published public var webhookURL = ""
    @Published public var retesting: Set<Int64> = []
    @Published public var report: ReportPreview?
    @Published public var caFingerprint: String = ""
    @Published public var caNotAfter: Date?
    @Published public var proxyPort: UInt16 = 0
    @Published public var proxyRunning = false
    private var proxyServer: ProxyServer?

    @Published public var selectedTaskID: Int64?
    @Published public var selectedFindingID: Int64?
    @Published public var selectedExchangeID: Int64?
    @Published public var selectedNodeID: Int64?

    @Published public var searchText = ""
    @Published public var trafficQuery = ""
    @Published public var assetTypeFilter: AssetType?
    @Published public var severityFilter: Severity?

    @Published public var isRefreshing = false
    @Published public var banner: String?
    /// Last failure, kept until the operator acknowledges it. `banner` alone is
    /// overwritten by the next message, so the full text needs a second home.
    @Published public var lastError: String?
    @Published public var lastErrorAt: Date?
    /// True once the first snapshot has been applied: an empty list before that
    /// is "still loading", not "nothing here".
    @Published public var hasLoadedOnce = false
    /// Task ids the engine is really looping on. A task whose status says
    /// `running` but that is missing here is stalled (crash / restart).
    @Published public var engineTaskIDs: Set<Int64> = []
    /// Task ids with an action in flight, so the same button cannot be pressed twice.
    @Published public var busyTasks: Set<Int64> = []
    @Published public var creatingTask = false
    @Published public var testingProfiles: Set<Int64> = []
    @Published public var permissionMode: PermissionMode = .balanced
    @Published public var maxRounds: Int = 6
    @Published public var intentsPerRound: Int = 3
    @Published public var concurrency: Int = 2
    @Published public var startupMilliseconds: Double = 0
    @Published public var showCommandPalette = false
    @Published public var showNewTask = false
    @Published public var searchFocusToken = 0

    public func focusSearch() { searchFocusToken += 1 }
    @Published public var logLevelFilter = "all"

    private var refreshTask: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
    private var lastRefresh = Date.distantPast
    /// Monotonic counter: a slow snapshot must never overwrite a newer one.
    private var refreshGeneration = 0
    private var pendingScope: RefreshScope = .light
    @Published public var lastRefreshMS: Double = 0

    public init() {
        let started = CFAbsoluteTimeGetCurrent()
        do {
            let store = try Store.openDefault()
            self.store = store
            self.engine = Engine(store: store)
            if let recovered = try? store.recoverOrphanedRuns(),
               recovered.taskIDs.count > 0 || recovered.intents > 0 {
                // Informational, and it used to sit there forever; give it a long
                // but finite life and the ✕ in the toast.
                self.noteInfo(L10n.f("banner.restored", recovered.taskIDs.count, recovered.intents), hold: 8)
                // Resume interrupted work automatically unless the operator opted out.
                let autoResume = ((try? store.config.setting("auto_resume_on_launch")) ?? "1") != "0"
                if autoResume, !recovered.taskIDs.isEmpty {
                    let ids = recovered.taskIDs
                    Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        guard let self else { return }
                        for id in ids { self.start(id) }
                        self.noteInfo(L10n.f("banner.autoResumed", ids.count), hold: 6)
                    }
                }
            }
        } catch {
            let store = try! Store(path: ":memory:")
            self.store = store
            self.engine = Engine(store: store)
            self.noteError(L10n.f("banner.dbFallback", error.localizedDescription))
        }
        self.startupMilliseconds = (CFAbsoluteTimeGetCurrent() - started) * 1000
        self.permissionMode = PermissionMode(rawValue: (try? store.config.setting("permission_mode", default: "balanced")) ?? "balanced") ?? .balanced
        self.maxRounds = Int((try? store.config.setting("max_rounds", default: "6")) ?? "6") ?? 6
        self.intentsPerRound = Int((try? store.config.setting("intents_per_round", default: "3")) ?? "3") ?? 3
        let engine = self.engine
        let mode = self.permissionMode
        let rounds = self.maxRounds
        let perRound = self.intentsPerRound
        Task {
            await engine.setPermissionMode(mode)
            await engine.configure(maxRounds: rounds, intentsPerRound: perRound)
        }
        refresh(force: true)
        subscribe()
        observeApprovals()
        refreshCA()
    }

    // MARK: Subscription

    private func observeApprovals() {
        NotificationCenter.default.addObserver(
            forName: .novaApprovalPending, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.refresh(scope: .full)
        }
    }

    private func subscribe() {
        let engine = self.engine
        eventTask = Task { [weak self] in
            let stream = await engine.events()
            for await event in stream {
                guard let self else { return }
                self.scheduleRefresh(scope: Self.scope(for: event))
            }
        }
    }

    private func scheduleRefresh(scope: RefreshScope) {
        if scope.rawValue > pendingScope.rawValue { pendingScope = scope }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self else { return }
            let scope = self.pendingScope
            self.pendingScope = .light
            self.refresh(scope: scope, force: false)
        }
    }

    private static func scope(for event: EngineEvent) -> RefreshScope {
        switch event {
        case .traffic: return .traffic
        case .log, .engine: return .light
        case .task, .graph, .finding, .approval: return .full
        }
    }

    // MARK: Refresh

    public func refresh(scope: RefreshScope = .full, force: Bool = true) {
        // Debounce happens in scheduleRefresh; a second throttle here dropped .full
        // events whenever the two windows happened to line up.
        lastRefresh = Date()
        isRefreshing = true
        refreshGeneration += 1
        let generation = refreshGeneration
        let store = self.store
        let taskID = selectedTaskID
        let started = Date()
        Task.detached(priority: .userInitiated) {
            let snapshot = Self.load(store: store, taskID: taskID, scope: scope)
            await MainActor.run { [weak self] in
                guard let self, generation == self.refreshGeneration else { return }
                self.apply(snapshot)
                self.lastRefreshMS = Date().timeIntervalSince(started) * 1000
            }
        }
    }

    nonisolated static func load(store: Store, taskID: Int64?, scope: RefreshScope = .full) -> NovaSnapshot {
        var snap = NovaSnapshot()
        snap.scope = scope
        do {
            snap.counts = try store.counts()
            snap.activity = try store.activity.recent(limit: scope == .light ? 40 : 90)
            if scope.rawValue >= RefreshScope.traffic.rawValue {
                snap.exchanges = try store.traffic.all(limit: 120)
            }
            if scope == .full {
                snap.tasks = try store.tasks.all(limit: 120)
                snap.findings = try store.findings.all(limit: 240)
                snap.assets = try store.graph.assets(limit: 240)
                snap.pending = try store.config.pendingApprovals()
                snap.profiles = try store.config.llmProfiles()
                snap.health = try store.config.allHealth()
                snap.agents = try store.config.agents()
                snap.rules = try store.config.rules()
                snap.coverage = try store.graph.coverageByType()
                snap.latestRetests = try store.findings.latestRetests()
                snap.recentRuns = try store.agentRuns.recent(limit: 30)
                snap.mcpServers = try store.config.mcpServers()
                snap.skills = try store.config.skills()
                snap.appearance = ((try? store.config.setting("appearance")) ?? "system")
                snap.language = ((try? store.config.setting("language")) ?? "zh")
                snap.notifyEnabled = ((try? store.config.setting("notify_enabled")) ?? "") == "1"
                snap.webhookURL = (try? store.config.setting("webhook_url")) ?? ""
                let effectiveTaskID = taskID ?? snap.tasks.first?.id
                if let effectiveTaskID, let task = try store.tasks.get(effectiveTaskID) {
                    snap.selectedTask = task
                    snap.roundNo = (try? store.graph.exploration(task.explorationID))?.roundNo ?? 0
                    snap.nodes = try store.graph.nodes(explorationID: task.explorationID, limit: 4000)
                    snap.edges = try store.graph.edges(explorationID: task.explorationID)
                    snap.agentRuns = try store.agentRuns.runs(forTask: task.id, limit: 200)
                }
            }
        } catch {
            snap.loadError = error.localizedDescription
        }
        return snap
    }

    private func apply(_ snap: NovaSnapshot) {
        counts = snap.counts
        activity = snap.activity
        if snap.scope.rawValue >= RefreshScope.traffic.rawValue {
            exchanges = snap.exchanges
        }
        if snap.scope == .full {
            tasks = snap.tasks
            findings = snap.findings
            assets = snap.assets
            pending = snap.pending
            profiles = snap.profiles
            health = snap.health
            agents = snap.agents
            rules = snap.rules
            coverage = snap.coverage
            selectedTask = snap.selectedTask
            roundNo = snap.roundNo
            latestRetests = snap.latestRetests
            agentRuns = snap.agentRuns
            recentRuns = snap.recentRuns
            mcpServers = snap.mcpServers
            skills = snap.skills
            appearance = snap.appearance
            language = snap.language
            L10n.language = snap.language
            notifyEnabled = snap.notifyEnabled
            webhookURL = snap.webhookURL
            nodes = snap.nodes
            edges = snap.edges
            if selectedTaskID == nil, let task = snap.selectedTask {
                selectedTaskID = task.id
            }
        }
        isRefreshing = false
        hasLoadedOnce = true
        probeEngineState()
        if let error = snap.loadError { noteError(error) }
    }

    /// The engine emits no event when it is *not* running a task, so the stalled
    /// case has to be probed on every snapshot instead of pushed.
    private func probeEngineState() {
        let engine = self.engine
        let running = tasks.filter { $0.status == .running }.map(\.id)
        if running.isEmpty {
            if !engineTaskIDs.isEmpty { engineTaskIDs = [] }
            return
        }
        Task { [weak self] in
            var live: Set<Int64> = []
            for id in running {
                if await engine.isRunning(id) { live.insert(id) }
            }
            guard let self else { return }
            if self.engineTaskIDs != live { self.engineTaskIDs = live }
        }
    }

    // MARK: Derived

    public var openFindings: [Finding] {
        findings.filter { [.pending, .inProgress, .confirmed].contains($0.status) }
    }

    public var filteredFindings: [Finding] {
        var result = findings
        if let severityFilter { result = result.filter { $0.severity == severityFilter } }
        if !searchText.isEmpty {
            result = result.filter {
                $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.summary.localizedCaseInsensitiveContains(searchText)
                || $0.vulnClass.localizedCaseInsensitiveContains(searchText)
            }
        }
        return result
    }

    public var filteredAssets: [Asset] {
        var result = assets
        if let assetTypeFilter { result = result.filter { $0.type == assetTypeFilter } }
        if !searchText.isEmpty {
            result = result.filter { $0.displayName.localizedCaseInsensitiveContains(searchText) }
        }
        return result
    }

    public var filteredExchanges: [Exchange] {
        guard !trafficQuery.isEmpty else { return exchanges }
        return exchanges.filter {
            $0.url.localizedCaseInsensitiveContains(trafficQuery)
            || $0.method.localizedCaseInsensitiveContains(trafficQuery)
            || "\($0.statusCode)".contains(trafficQuery)
        }
    }

    public var runningTaskCount: Int {
        tasks.filter { $0.status == .running }.count
    }

    public var severitySummary: [(Severity, Int)] {
        Severity.allCases.map { severity in
            (severity, findings.filter { $0.severity == severity }.count)
        }
    }

    public var coverageRatio: Double {
        let total = coverage.reduce(0) { $0 + $1.1 }
        let covered = coverage.reduce(0) { $0 + $1.2 }
        guard total > 0 else { return 0 }
        return Double(covered) / Double(total)
    }

    public var currentTask: SecurityTask? {
        selectedTask ?? tasks.first(where: { $0.id == selectedTaskID })
    }

    /// The profile a new task would use, if any survives health tripping.
    public var defaultProfile: LLMProfile? {
        profiles.first(where: \.isDefault) ?? profiles.first
    }

    /// False when every configured profile is health-tripped (or none is configured),
    /// in which case the planner silently degrades to rules.
    public var hasUsableLLM: Bool {
        profiles.contains { !(health[$0.id]?.isTripped ?? false) }
    }

    public func isBusy(_ id: Int64) -> Bool { busyTasks.contains(id) }

    public func isTesting(_ profile: LLMProfile) -> Bool { testingProfiles.contains(profile.id) }

    /// The task claims to be running but no engine loop owns it: after a restart or
    /// a crash the row stays `running` while nothing advances it.
    public func isStalled(_ task: SecurityTask) -> Bool {
        task.status == .running && !engineTaskIDs.contains(task.id)
    }

    public var stalledTasks: [SecurityTask] {
        tasks.filter { isStalled($0) }
    }

    // MARK: Messages
    //
    // Two channels: `banner` for transient confirmations, `lastError` for failures
    // that must survive the next message and stay readable in full.

    /// A confirmation that goes away on its own.
    public func noteInfo(_ message: String, hold: Double = 2.2) {
        banner = message
        clearBannerLater(hold)
    }

    /// A failure: stays on screen until acknowledged, and stays reopenable after that
    /// until `dismissError()`.
    public func noteError(_ message: String) {
        lastError = message
        lastErrorAt = Date()
        banner = message
    }

    public func dismissError() {
        if let lastError, banner == lastError { banner = nil }
        lastError = nil
        lastErrorAt = nil
    }

    /// Dismiss the transient banner without touching the stored error.
    public func clearBanner() {
        banner = nil
    }

    // MARK: Actions

    /// Switches the active task without navigating (used by the graph page).
    public func switchSelectedTask(_ id: Int64) {
        selectedTaskID = id
        refresh(scope: .full)
    }

    public func selectTask(_ id: Int64) {
        selectedTaskID = id
        route = .task(id)
        refresh(force: true)
    }

    public func openFinding(_ id: Int64) {
        selectedFindingID = id
        route = .finding(id)
    }

    /// `startImmediately` starts *this* task: the sheet used to start
    /// `tasks.first`, which was whatever the list happened to sort first.
    public func createTask(name: String, goal: String, detail: String, startImmediately: Bool = false) {
        let trimmedGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedGoal.isEmpty, !creatingTask else { return }
        creatingTask = true
        let engine = self.engine
        Task {
            defer { self.creatingTask = false }
            do {
                let task = try await engine.createTask(
                    name: name, goal: trimmedGoal, detail: detail,
                    profileID: defaultProfile?.id
                )
                self.selectedTaskID = task.id
                self.route = .task(task.id)
                self.refresh(force: true)
                if startImmediately { self.start(task.id) }
            } catch {
                self.noteError(L10n.f("banner.createTaskFailed", error.localizedDescription))
            }
        }
    }

    public func start(_ id: Int64) {
        guard !busyTasks.contains(id) else { return }
        busyTasks.insert(id)
        // Not a block, just honesty: the run still happens, on the rule planner.
        if !hasUsableLLM {
            noteInfo(L10n.t("ux.startNoModel"), hold: 6)
        } else {
            noteInfo(L10n.t("ui.1"))
        }
        let engine = self.engine
        Task {
            await engine.start(id)
            self.busyTasks.remove(id)
            self.refresh(force: true)
        }
    }

    public func pause(_ id: Int64) {
        guard !busyTasks.contains(id) else { return }
        busyTasks.insert(id)
        let engine = self.engine
        Task {
            await engine.pause(id)
            self.busyTasks.remove(id)
            self.refresh(force: true)
        }
        noteInfo(L10n.t("ui.2"))
    }

    public func resume(_ id: Int64) {
        guard !busyTasks.contains(id) else { return }
        busyTasks.insert(id)
        let engine = self.engine
        Task {
            await engine.resume(id)
            self.busyTasks.remove(id)
            self.refresh(force: true)
        }
        noteInfo(L10n.t("ui.3"))
    }

    public func stop(_ id: Int64) {
        guard !busyTasks.contains(id) else { return }
        busyTasks.insert(id)
        let engine = self.engine
        Task {
            await engine.stop(id)
            self.busyTasks.remove(id)
            self.refresh(force: true)
        }
        noteInfo(L10n.t("ui.4"))
    }

    /// A task the UI shows as running while no engine loop owns it: hang it back on
    /// the loop. `Engine.start` is idempotent and requeues stale intents on its own.
    public func recover(_ id: Int64) {
        guard !busyTasks.contains(id) else { return }
        // start() posts its own confirmation; the recovery note goes last so it wins.
        start(id)
        noteInfo(L10n.t("ux.recovering"), hold: 3)
    }

    public func deleteTask(_ id: Int64) {
        // A deleted row must not leave a worker writing into it.
        let engine = self.engine
        if engineTaskIDs.contains(id) {
            engineTaskIDs.remove(id)
            Task { await engine.pause(id) }
        }
        busyTasks.remove(id)
        try? store.tasks.delete(id)
        if selectedTaskID == id { selectedTaskID = nil; route = .tasks }
        refresh(force: true)
    }

    public func decide(approvalID: Int64, approved: Bool) {
        let engine = self.engine
        Task {
            await engine.decide(approvalID: approvalID, approved: approved)
            self.refresh(force: true)
        }
    }

    public func retest(_ id: Int64) {
        guard !retesting.contains(id) else { return }
        retesting.insert(id)
        let engine = self.engine
        Task {
            let outcome = await engine.runRetest(findingID: id)
            self.retesting.remove(id)
            self.noteInfo(L10n.f("banner.retest", outcome.verdict.l10nName, outcome.summary), hold: 5)
            self.refresh(force: true)
        }
    }

    public func toggleProxy() {
        if let running = proxyServer {
            Task {
                await running.stop()
                self.proxyServer = nil
                self.proxyRunning = false
                self.proxyPort = 0
                self.noteInfo(L10n.t("ui.5"))
            }
            return
        }
        let server = ProxyServer(store: store, taskID: selectedTaskID)
        Task {
            do {
                let bound = try await server.start(port: 8888)
                self.proxyServer = server
                self.proxyRunning = true
                self.proxyPort = bound
                self.noteInfo(L10n.f("banner.proxyStarted", Int(bound)))
            } catch {
                self.noteError(L10n.f("banner.proxyFailed", error.localizedDescription))
            }
        }
    }

    public func copyProxyHint() {
        let hint = "export http_proxy=http://127.0.0.1:\(proxyPort)\nexport https_proxy=http://127.0.0.1:\(proxyPort)\n"
        PlatformRegistry.shared.services.copyToClipboard(hint)
        banner = L10n.t("ui.6")
        clearBannerLater()
    }

    public func refreshCA() {
        let authority = CertificateAuthority()
        Task {
            if let identity = try? await authority.ensureCA() {
                self.caFingerprint = identity.fingerprintSHA256
                self.caNotAfter = identity.notAfter
            }
        }
    }

    public func copyCAPEM() {
        let authority = CertificateAuthority()
        Task {
            if let pem = try? await authority.caPEM() {
                PlatformRegistry.shared.services.copyToClipboard(pem)
                self.banner = L10n.t("ui.7")
                self.clearBannerLater()
            }
        }
    }

    public func revealCADirectory() {
        PlatformRegistry.shared.services.revealInFileManager(Paths.appSupport().appendingPathComponent("ca").path)
    }

    public func importHAR() {
        guard let path = PlatformRegistry.shared.services.pickFile(extensions: ["har", "json"]) else { return }
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let result = try HARImporter.importData(data, taskID: selectedTaskID, store: store)
            banner = L10n.f("banner.harImported", result.imported, result.skipped)
            clearBannerLater()
            refresh(force: true)
        } catch {
            noteError(L10n.f("banner.harImportFailed", error.localizedDescription))
        }
    }

    public func exportHAR() {
        do {
            let data = try HARExporter.export(store: store, taskID: selectedTaskID)
            let text = String(data: data, encoding: .utf8) ?? "{}"
            if let path = PlatformRegistry.shared.services.exportText(text, suggestedName: "traffic", fileExtension: "har") {
                banner = L10n.f("banner.harExported", (path as NSString).lastPathComponent)
            }
        } catch {
            noteError(L10n.f("banner.harExportFailed", error.localizedDescription))
        }
        clearBannerLater()
    }

    public func exportPDF(markdown: String, title: String) {
        banner = L10n.t("ui.8")
        Task.detached(priority: .userInitiated) {
            do {
                let html = HTMLReport.document(title: title, markdown: markdown)
                let directory = Paths.reports()
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let safe = title.replacingOccurrences(of: "/", with: "-")
                let url = directory.appendingPathComponent("\(safe).pdf")
                try PDFExporter.export(html: html, to: url)
                await MainActor.run {
                    self.banner = L10n.f("banner.pdfExported", url.lastPathComponent)
                    PlatformRegistry.shared.services.revealInFileManager(url.path)
                }
            } catch {
                await MainActor.run { self.noteError(L10n.f("banner.pdfFailed", error.localizedDescription)) }
            }
        }
    }

    public func exportPDFReport(_ task: SecurityTask) {
        let store = self.store
        let title = task.name
        let taskID = task.id
        banner = L10n.t("ui.8")
        Task.detached(priority: .userInitiated) {
            do {
                let markdown = try ReportGenerator.taskReport(store: store, task: task)
                let html = HTMLReport.document(title: title, markdown: markdown)
                let directory = Paths.reports()
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let url = directory.appendingPathComponent("task-\(taskID).pdf")
                try PDFExporter.export(html: html, to: url)
                await MainActor.run {
                    self.banner = L10n.f("banner.pdfExported", url.lastPathComponent)
                    PlatformRegistry.shared.services.revealInFileManager(url.path)
                }
            } catch {
                await MainActor.run { self.noteError(L10n.f("banner.pdfFailed", error.localizedDescription)) }
            }
        }
    }

    /// Debug/QA helper: open a report for a finding id (used by `--report N`).
    public func openReport(findingID: Int64) {
        if let finding = try? store.findings.get(findingID) {
            makeFindingReport(finding)
        }
    }

    public func makeTaskReport(_ task: SecurityTask) {
        do {
            let markdown = try ReportGenerator.taskReport(store: store, task: task)
            report = ReportPreview(title: L10n.f("report.title.task", task.displayTitle), markdown: markdown)
        } catch {
            noteError(L10n.f("banner.reportFailed", error.localizedDescription))
        }
    }

    public func makeFindingReport(_ finding: Finding) {
        do {
            let markdown = try ReportGenerator.findingReport(store: store, finding: finding)
            report = ReportPreview(title: L10n.f("report.title.finding", finding.name), markdown: markdown)
        } catch {
            noteError(L10n.f("banner.reportFailed", error.localizedDescription))
        }
    }

    public func saveReport() {
        guard let report else { return }
        do {
            let url = try ReportGenerator.write(report.markdown, name: report.title)
            banner = L10n.f("banner.saved", url.lastPathComponent)
            clearBannerLater()
        } catch {
            noteError(L10n.f("banner.saveFailed", error.localizedDescription))
        }
    }

    public func setMaxRounds(_ value: Int) {
        maxRounds = max(1, value)
        try? store.config.setSetting("max_rounds", "\(maxRounds)")
        let engine = self.engine
        let perRound = intentsPerRound
        let rounds = maxRounds
        Task { await engine.configure(maxRounds: rounds, intentsPerRound: perRound) }
    }

    public func reloadMCP() {
        let store = self.store
        Task {
            let result = await MCPHub.shared.reload(store: store)
            banner = L10n.f("banner.mcp", result.servers, result.tools)
            refresh(scope: .full)
        }
    }

    public func syncSkills() {
        _ = try? store.config.syncSkills()
        refresh(scope: .full)
    }

    public func setMCPServer(_ id: Int64, enabled: Bool) {
        try? store.config.setMCPServerEnabled(id: id, enabled: enabled)
        refresh(scope: .full)
    }

    public func setSkill(_ id: Int64, enabled: Bool) {
        try? store.config.setSkillEnabled(id: id, enabled: enabled)
        refresh(scope: .full)
    }

    public func setLanguage(_ code: String) {
        language = code
        L10n.language = code
        try? store.config.setSetting("language", code)
        refresh(scope: .full)
    }

    public func setAppearance(_ mode: String) {
        appearance = mode
        try? store.config.setSetting("appearance", mode)
        Appearance.apply(mode)
    }

    public func setNotify(_ on: Bool) {
        notifyEnabled = on
        try? store.config.setSetting("notify_enabled", on ? "1" : "0")
    }

    public func saveWebhook(_ url: String) {
        webhookURL = url
        try? store.config.setSetting("webhook_url", url)
    }

    public func setConcurrency(_ value: Int) {
        concurrency = max(1, min(5, value))
        let engine = self.engine
        let rounds = maxRounds
        let perRound = intentsPerRound
        let parallel = concurrency
        Task { await engine.configure(maxRounds: rounds, intentsPerRound: perRound, concurrency: parallel) }
    }

    public func setIntentsPerRound(_ value: Int) {
        intentsPerRound = max(1, value)
        try? store.config.setSetting("intents_per_round", "\(intentsPerRound)")
        let engine = self.engine
        let perRound = intentsPerRound
        let rounds = maxRounds
        Task { await engine.configure(maxRounds: rounds, intentsPerRound: perRound) }
    }

    public func saveFindingStatus(_ id: Int64, status: FindingStatus) {
        try? store.findings.setStatus(id, status)
        refresh(force: true)
    }

    public func verifyFinding(_ id: Int64) {
        do {
            let result = try store.findings.verify(id)
            banner = L10n.f("banner.verified", result.0.l10nName, result.1)
            clearBannerLater()
            refresh(force: true)
        } catch {
            noteError(L10n.f("banner.verifyFailed", error.localizedDescription))
        }
    }

    /// Moves a profile up (-1) or down (+1) in the failover chain by swapping priorities.
    public func moveProfile(_ id: Int64, direction: Int) {
        let ordered = profiles.sorted { $0.priority > $1.priority }
        guard let index = ordered.firstIndex(where: { $0.id == id }) else { return }
        let target = index + direction
        guard ordered.indices.contains(target) else { return }
        let current = ordered[index]
        let other = ordered[target]
        var currentPriority = other.priority
        var otherPriority = current.priority
        if currentPriority == otherPriority {
            currentPriority += direction > 0 ? -1 : 1
            otherPriority = current.priority
        }
        try? store.config.updatePriority(id: current.id, priority: currentPriority)
        try? store.config.updatePriority(id: other.id, priority: otherPriority)
        refresh(scope: .full)
    }

    public func fetchModels(for profile: LLMProfile) async -> [String] {
        (try? await LLMProbe.listModels(profile: profile)) ?? []
    }

    public func testProfile(_ profile: LLMProfile) {
        let id = profile.id
        guard !testingProfiles.contains(id) else { return }
        testingProfiles.insert(id)
        noteInfo(L10n.f("banner.testing", profile.name), hold: 12)
        Task.detached(priority: .userInitiated) {
            do {
                let result = try await LLMProbe.ping(profile: profile)
                let preview = result.reply.isEmpty ? L10n.t("label.emptyReply") : String(result.reply.prefix(40))
                await MainActor.run {
                    self.testingProfiles.remove(id)
                    self.noteInfo("\(profile.name) · \(result.milliseconds)ms · \(preview)", hold: 5)
                }
            } catch {
                await MainActor.run {
                    self.testingProfiles.remove(id)
                    self.noteError(L10n.f("banner.testFailed", profile.name, error.localizedDescription))
                }
            }
        }
    }

    public func saveProfile(_ profile: LLMProfile) {
        do {
            try store.config.saveProfile(profile)
            noteInfo(L10n.t("ui.9"))
            refresh(force: true)
        } catch {
            noteError(L10n.f("banner.saveFailed", error.localizedDescription))
        }
    }

    public func deleteProfile(_ id: Int64) {
        testingProfiles.remove(id)
        try? store.config.deleteProfile(id)
        refresh(force: true)
    }

    public func setDefaultProfile(_ id: Int64) {
        try? store.config.setDefaultProfile(id)
        refresh(force: true)
    }

    public func saveAgent(_ agent: AgentProfile) {
        try? store.config.saveAgent(agent)
        banner = L10n.t("ui.10")
        clearBannerLater()
        refresh(force: true)
    }

    public func addRule(pattern: String, decision: InterceptDecision) {
        guard !pattern.isEmpty else { return }
        try? store.config.addRule(scope: "argv", pattern: pattern, decision: decision)
        refresh(force: true)
    }

    public func deleteRule(_ id: Int64) {
        try? store.config.deleteRule(id)
        refresh(force: true)
    }

    /// `persist: false` is used by the demo launcher so a demo run never changes the
    /// operator's saved approval mode.
    public func setPermissionMode(_ mode: PermissionMode, persist: Bool = true) {
        permissionMode = mode
        if persist { try? store.config.setSetting("permission_mode", mode.rawValue) }
        let engine = self.engine
        Task { await engine.setPermissionMode(mode) }
        banner = L10n.f("banner.mode", mode.l10nName)
        clearBannerLater()
    }

    public func runDemoTask() {
        guard let demo = tasks.first(where: { $0.name.contains("示例") }) else {
            createTask(name: "示例侦察", goal: "对 https://example.com 做被动指纹", detail: "演示任务")
            return
        }
        start(demo.id)
    }

    /// --demo: seed the sample task and start it so a first launch shows live data.
    public func bootstrapDemo() {
        for task in tasks where task.name.contains("示例") {
            try? store.tasks.delete(task.id)
        }
        refresh(force: true)
        seedDemo()
        setPermissionMode(.autonomous, persist: false)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self else { return }
            self.refresh(force: true)
            if let task = self.tasks.first(where: { $0.status == .created }) ?? self.tasks.first {
                self.start(task.id)
            }
        }
    }

    public func seedDemo() {
        let engine = self.engine
        Task {
            await engine.seedDemoIfNeeded()
            self.refresh(force: true)
        }
    }

    public func exportFinding(_ finding: Finding) {
        let markdown = """
        # \(finding.name)

        - 严重程度：\(finding.severity.displayName)
        - 类别：\(finding.vulnClass)
        - 状态：\(finding.status.displayName)
        - 证据等级：POE \(finding.poeLevel) / \(finding.verification.displayName)

        ## 摘要
        \(finding.summary)

        ## 证据
        ```
        \(finding.evidence)
        ```

        ## 报告
        \(finding.report)
        """
        if let path = PlatformRegistry.shared.services.exportText(markdown, suggestedName: "finding-\(finding.id)", fileExtension: "md") {
            banner = L10n.f("banner.exportedTo", (path as NSString).lastPathComponent)
            clearBannerLater()
        }
    }

    public func revealDatabase() {
        PlatformRegistry.shared.services.revealInFileManager(store.db.path)
    }

    public func copy(_ text: String) {
        PlatformRegistry.shared.services.copyToClipboard(text)
    }

    private func clearBannerLater(_ hold: Double = 2.2) {
        let current = banner
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(hold * 1_000_000_000))
            guard let self, self.banner == current else { return }
            self.banner = nil
        }
    }
}
