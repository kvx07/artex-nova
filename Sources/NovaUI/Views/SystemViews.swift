import SwiftUI
import NovaCore

// MARK: - Agents


/// One recorded agent call: who ran, how long, how many tokens, and the reasoning.
struct AgentRunRow: View {
    var run: AgentRun
    @StateObject private var expanded = UIBox(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                expanded.value.toggle()
            } label: {
                HStack(spacing: Nova.Space.s) {
                    Text(run.agent)
                        .font(.novaMonoSmall)
                        .foregroundStyle(Nova.accent)
                        .frame(width: 62, alignment: .leading)
                    Text(run.model)
                        .font(.novaMicro)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if let duration = run.duration {
                        Text(String(format: "%.1fs", duration))
                            .font(.novaMicro).foregroundStyle(.tertiary)
                    }
                    Text("\(run.promptTokens)↑ \(run.completionTokens)↓")
                        .font(.novaMicro).foregroundStyle(.tertiary)
                    StatusChip(
                        run.status == "done" ? "OK" : "FAIL",
                        tint: run.status == "done" ? Color(red: 0.15, green: 0.68, blue: 0.55) : .red
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded.value {
                VStack(alignment: .leading, spacing: 6) {
                    if !run.reasoning.isEmpty {
                        Text(L10n.t("agents.reasoning")).font(.novaMicro).foregroundStyle(.tertiary)
                        // Same 12-line + expand treatment as the intent cards.
                        ReasoningText(text: run.reasoning)
                    }
                    if !run.output.isEmpty {
                        Text(L10n.t("agents.output")).font(.novaMicro).foregroundStyle(.tertiary)
                        Text(run.output)
                            .font(.novaMonoSmall).foregroundStyle(.secondary)
                            .lineLimit(8).textSelection(.enabled)
                    }
                    if !run.error.isEmpty {
                        Text(run.error).font(.novaMicro).foregroundStyle(.red).lineLimit(3)
                    }
                }
                .padding(.leading, 70)
            }
            Divider().opacity(0.3)
        }
    }
}

public struct AgentsView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var editingBox = UIBox<AgentProfile?>(nil)
    private var editing: AgentProfile? { editingBox.value }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.agents")) { EmptyView() }

            ScrollView {
                VStack(alignment: .leading, spacing: Nova.Space.l) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: Nova.Space.l), GridItem(.flexible(), spacing: Nova.Space.l)],
                              spacing: Nova.Space.l) {
                        ForEach(model.agents) { agent in
                            AgentCard(agent: agent) { editingBox.value = agent }
                        }
                    }

                    NovaCard {
                        VStack(alignment: .leading, spacing: Nova.Space.s) {
                            SectionHeader(L10n.t("agents.runs")) {
                                Text("\(model.recentRuns.count)")
                                    .font(.novaCaption).foregroundStyle(.secondary)
                            }
                            if model.recentRuns.isEmpty {
                                Text(L10n.t("agents.noRuns"))
                                    .font(.novaCallout).foregroundStyle(.tertiary)
                            } else {
                                ForEach(model.recentRuns.prefix(15)) { run in
                                    AgentRunRow(run: run)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.xl)
            }
        }
        .sheet(item: editingBox.binding) { agent in
            AgentEditor(agent: agent) { saved in model.saveAgent(saved) }
                .environmentObject(model)
        }
    }
}

struct AgentCard: View {
    var agent: AgentProfile
    var onEdit: () -> Void
    @StateObject private var box = UIBox(false)
    private var hovering: Bool { box.value }

    private var tint: Color {
        switch agent.role {
        case .planner: return Nova.accent
        case .worker: return Color(red: 0.15, green: 0.68, blue: 0.55)
        case .retester: return Color(red: 0.95, green: 0.66, blue: 0.15)
        case .reporter: return Color(red: 0.55, green: 0.42, blue: 0.95)
        }
    }

    var body: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                HStack(spacing: Nova.Space.s) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(tint.opacity(0.15))
                            .frame(width: 34, height: 34)
                        Image(systemName: symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(agent.name).font(.novaHeadline)
                        Text(agent.role.l10nName).font(.novaCaption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusChip(agent.enabled ? L10n.t("agent.enabled") : L10n.t("agent.disabled"), tint: agent.enabled ? Color(red: 0.15, green: 0.68, blue: 0.55) : .secondary)
                }
                Text(agent.systemPrompt)
                    .font(.novaCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: Nova.Space.m) {
                    Label(L10n.f("agent.turns", agent.maxTurns), systemImage: "repeat")
                    Label(L10n.f("agent.toolCount", agent.tools.count), systemImage: "wrench.and.screwdriver")
                    Spacer()
                    Button(L10n.t("action.edit")) { onEdit() }
                        .buttonStyle(.plain)
                        .font(.novaCaption)
                        .foregroundStyle(Nova.accent)
                }
                .font(.novaCaption)
                .foregroundStyle(.tertiary)
            }
        }
        .hoverLift(1.004)
    }

    private var symbol: String {
        switch agent.role {
        case .planner: return "brain"
        case .worker: return "hammer"
        case .retester: return "checkmark.seal"
        case .reporter: return "doc.text"
        }
    }
}

struct AgentEditor: View {
    @StateObject private var agentBox: UIBox<AgentProfile>
    var onSave: (AgentProfile) -> Void
    @Environment(\.dismiss) private var dismiss

    init(agent: AgentProfile, onSave: @escaping (AgentProfile) -> Void) {
        _agentBox = StateObject(wrappedValue: UIBox(agent))
        self.onSave = onSave
    }

    private var agent: AgentProfile { agentBox.value }

    var body: some View {
        VStack(alignment: .leading, spacing: Nova.Space.l) {
            Text(L10n.f("agent.editTitle", agent.name)).font(.novaTitle)
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                Text(L10n.t("ui2.2")).sectionLabel()
                TextEditor(text: Binding(get: { agentBox.value.systemPrompt }, set: { agentBox.value.systemPrompt = $0 }))
                    .font(.novaMonoSmall)
                    .frame(height: 180)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(spacing: Nova.Space.l) {
                HStack(spacing: 6) {
                    Text(L10n.t("agent.maxTurnsLabel2")).font(.novaBody)
                    TextField("", value: Binding(get: { agentBox.value.maxTurns }, set: { agentBox.value.maxTurns = $0 }), format: .number)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .frame(width: 40)
                    Stepper("", value: Binding(get: { agentBox.value.maxTurns }, set: { agentBox.value.maxTurns = $0 }), in: 1...200)
                        .labelsHidden().controlSize(.mini).fixedSize()
                }
                Toggle(L10n.t("agent.toggleEnabled"), isOn: Binding(get: { agentBox.value.enabled }, set: { agentBox.value.enabled = $0 }))
                Spacer()
            }
            HStack {
                Text(L10n.f("agent.toolsLabel", agent.tools.joined(separator: ", ")))
                    .font(.novaCaption).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.t("action.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.t("action.save")) { onSave(agentBox.value); dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Nova.Space.xl)
        .frame(width: 620)
        .background(AppBackground())
    }
}

// MARK: - LLM

public struct LLMView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var editingBox = UIBox<LLMProfile?>(nil)
    private var editing: LLMProfile? { editingBox.value }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.llm"), subtitle: L10n.f("usage.profiles", model.profiles.count)) {
                Button {
                    editingBox.value = LLMProfile(name: L10n.t("ui2.3"), format: .openai, baseURL: "https://api.openai.com/v1", model: "gpt-4.1-mini")
                } label: {
                    Label(L10n.t("action.add"), systemImage: "plus").font(.novaHeadline)
                }
                .buttonStyle(.borderedProminent)
            }

            if model.profiles.isEmpty {
                EmptyState(symbol: "cpu", title: L10n.t("ui2.4"),
                           message: L10n.t("ui2.5"),
                           actionTitle: L10n.t("ui2.6")) {
                    editingBox.value = LLMProfile(name: "OpenAI", format: .openai, baseURL: "https://api.openai.com/v1", model: "gpt-4.1-mini")
                }
            } else {
                ScrollView {
                    VStack(spacing: Nova.Space.s) {
                        ForEach(model.profiles) { profile in
                            ProfileRow(profile: profile, health: model.health[profile.id]) {
                                editingBox.value = profile
                            }
                        }
                    }
                    .padding(.horizontal, Nova.Space.xl)
                    .padding(.bottom, Nova.Space.xl)
                }
            }
        }
        .sheet(item: editingBox.binding) { profile in
            ProfileEditor(profile: profile) { saved in model.saveProfile(saved) }
                .environmentObject(model)
        }
    }
}

struct ProfileRow: View {
    var profile: LLMProfile
    var health: LLMHealth?
    var onEdit: () -> Void
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NovaCard(padding: Nova.Space.m) {
            HStack(spacing: Nova.Space.m) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Nova.accent.opacity(0.12)).frame(width: 32, height: 32)
                    Image(systemName: "cpu").font(.system(size: 13, weight: .semibold)).foregroundStyle(Nova.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Nova.Space.s) {
                        Text(profile.name).font(.novaBody.weight(.medium))
                        if profile.isDefault { StatusChip(L10n.t("label.default"), tint: Nova.accent) }
                        if let health, health.isTripped {
                            StatusChip(L10n.t("ui2.7"), tint: Color(red: 0.92, green: 0.26, blue: 0.28))
                        }
                    }
                    Text("\(profile.format.l10nName) · \(profile.model) · \(profile.baseURL)")
                        .font(.novaMonoSmall).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(profile.maskedKey).font(.novaMonoSmall).foregroundStyle(.tertiary)
                if model.isTesting(profile) {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 12, height: 12)
                        Text(L10n.t("ux.testingProfile")).font(.novaCaption).foregroundStyle(.secondary)
                    }
                } else {
                    Button(L10n.t("action.testShort")) {
                        model.testProfile(profile)
                    }
                    .buttonStyle(.plain).font(.novaCaption).foregroundStyle(Nova.accent)
                }
                Button(L10n.t("action.setDefault")) { model.setDefaultProfile(profile.id) }
                    .buttonStyle(.plain).font(.novaCaption).foregroundStyle(.secondary)
                    .disabled(profile.isDefault)
                HStack(spacing: 2) {
                    Button { model.moveProfile(profile.id, direction: -1) } label: {
                        Image(systemName: "chevron.up")
                    }
                    Button { model.moveProfile(profile.id, direction: 1) } label: {
                        Image(systemName: "chevron.down")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                Text("P\(profile.priority)")
                    .font(.novaMonoSmall)
                    .foregroundStyle(.tertiary)
                    .frame(width: 26, alignment: .trailing)
                Button { onEdit() } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 11))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
    }

}

struct ProfileEditor: View {
    @StateObject private var profileBox: UIBox<LLMProfile>
    @StateObject private var confirmDelete = UIBox(false)
    @StateObject private var modelListBox = UIBox<[String]>([])
    @StateObject private var fetching = UIBox(false)
    var onSave: (LLMProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    @FocusState private var nameFocused: Bool

    init(profile: LLMProfile, onSave: @escaping (LLMProfile) -> Void) {
        _profileBox = StateObject(wrappedValue: UIBox(profile))
        self.onSave = onSave
    }

    private var profile: LLMProfile { profileBox.value }

    private func bind<T>(_ keyPath: WritableKeyPath<LLMProfile, T>) -> Binding<T> {
        Binding(get: { profileBox.value[keyPath: keyPath] }, set: { profileBox.value[keyPath: keyPath] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Nova.Space.l) {
            Text(profile.id == 0 ? L10n.t("ui2.10") : L10n.t("ui2.11")).font(.novaTitle)

            HStack(spacing: Nova.Space.m) {
                field(L10n.t("label.name")) {
                    TextField(L10n.t("label.name"), text: bind(\.name))
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFocused)
                }
                field(L10n.t("llm.format")) {
                    Picker("", selection: bind(\.format)) {
                        ForEach(LLMFormat.allCases, id: \.self) { Text($0.l10nName).tag($0) }
                    }
                    .labelsHidden()
                }
            }
            field("Base URL") { TextField("https://api.openai.com/v1", text: bind(\.baseURL)).textFieldStyle(.roundedBorder) }
            HStack(spacing: Nova.Space.m) {
                field(L10n.t("llm.modelField")) { TextField("gpt-4.1-mini", text: bind(\.model)).textFieldStyle(.roundedBorder) }
                field("API Key") { SecureField("sk-…", text: bind(\.apiKey)).textFieldStyle(.roundedBorder) }
            }
            HStack(spacing: Nova.Space.s) {
                ActionChip(
                    fetching.value ? L10n.t("ux.loading") : L10n.t("llm.fetchModels"),
                    symbol: "arrow.down.circle",
                    tint: profile.baseURL.isEmpty ? .secondary : Nova.accent
                ) {
                    let snapshot = profileBox.value
                    fetching.value = true
                    Task {
                        let models = await model.fetchModels(for: snapshot)
                        modelListBox.value = models
                        fetching.value = false
                        if let first = models.first, profileBox.value.model.isEmpty {
                            profileBox.value.model = first
                        }
                    }
                }
                .disabled(fetching.value || profile.baseURL.isEmpty)
                if profile.baseURL.isEmpty {
                    Text(L10n.t("llm.needBaseURL"))
                        .font(.novaMicro).foregroundStyle(.tertiary)
                }
                Spacer()
            }
            if !modelListBox.value.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Nova.Space.xs) {
                        ForEach(modelListBox.value, id: \.self) { name in
                            Button {
                                profileBox.value.model = name
                            } label: {
                                Text(name)
                                    .font(.novaMonoSmall)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(
                                        Capsule().fill(profile.model == name ? Nova.accent.opacity(0.2) : Color.primary.opacity(0.06))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack(spacing: Nova.Space.l) {
HStack(spacing: 6) {
                    Text(L10n.t("llm.priorityLabel")).font(.novaBody)
                    Spacer()
                    TextField("", value: bind(\.priority), format: .number)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .frame(width: 56)
                    Stepper("", value: bind(\.priority), in: 0...100)
                        .labelsHidden().controlSize(.mini).fixedSize()
                }
                HStack(spacing: 6) {
                    Text(L10n.t("llm.contextLabel")).font(.novaBody)
                    Spacer()
                    TextField("", value: bind(\.contextWindowK), format: .number)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .frame(width: 56)
                    Stepper("", value: bind(\.contextWindowK), in: 0...2000, step: 8)
                        .labelsHidden().controlSize(.mini).fixedSize()
                }
                HStack(spacing: 6) {
                    Text(L10n.t("llm.maxTokensLabel")).font(.novaBody)
                    Spacer()
                    TextField("", value: bind(\.maxTokens), format: .number)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .frame(width: 56)
                    Stepper("", value: bind(\.maxTokens), in: 0...32000, step: 512)
                        .labelsHidden().controlSize(.mini).fixedSize()
                }
            }
            HStack(spacing: Nova.Space.l) {
                Toggle(L10n.t("llm.streaming"), isOn: bind(\.streaming))
                Toggle(L10n.t("action.setDefault"), isOn: bind(\.isDefault))
                Spacer()
                if profile.id != 0 {
                    Button(L10n.t("action.delete"), role: .destructive) { confirmDelete.value = true }
                }
                Button(model.isTesting(profile) ? L10n.t("ux.testingProfile") : L10n.t("action.test")) { model.testProfile(profile) }
                    .disabled(model.isTesting(profile))
                Button(L10n.t("action.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.t("action.save")) { onSave(profile); dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            Text(L10n.t("chat.keyHint"))
                .font(.novaMicro).foregroundStyle(.tertiary)
        }
        .padding(Nova.Space.xl)
        .frame(width: 560)
        .background(AppBackground())
        .onAppear { nameFocused = true }
        .confirmationDialog(
            L10n.t("ux.deleteProfileTitle"),
            isPresented: confirmDelete.binding,
            titleVisibility: .visible
        ) {
            Button(L10n.t("action.delete"), role: .destructive) {
                model.deleteProfile(profile.id)
                dismiss()
            }
            Button(L10n.t("action.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t("ux.deleteProfileMessage"))
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).sectionLabel()
            content()
        }
    }
}

// MARK: - Intercept

public struct InterceptView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var patternBox = UIBox("")
    @StateObject private var decisionBox = UIBox(InterceptDecision.allow)
    @StateObject private var ruleToDelete = UIBox<Int64?>(nil)
    private var pattern: String { patternBox.value }
    private var decision: InterceptDecision { decisionBox.value }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.intercept")) { EmptyView() }

            ScrollView {
                VStack(alignment: .leading, spacing: Nova.Space.l) {
                    pendingSection
                    rulesSection
                }
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.xl)
            }
        }
        .confirmationDialog(
            L10n.t("ux.deleteRuleTitle"),
            isPresented: Binding(
                get: { ruleToDelete.value != nil },
                set: { if !$0 { ruleToDelete.value = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L10n.t("action.delete"), role: .destructive) {
                if let id = ruleToDelete.value { model.deleteRule(id) }
                ruleToDelete.value = nil
            }
            Button(L10n.t("action.cancel"), role: .cancel) { ruleToDelete.value = nil }
        } message: {
            Text(L10n.t("ux.deleteRuleMessage"))
        }
    }

    private var pendingSection: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                SectionHeader(L10n.t("ui2.12")) {
                    Text(L10n.f("intercept.count", model.pending.count))
                        .font(.novaCaption).foregroundStyle(.secondary)
                }
                if model.pending.isEmpty {
                    Text(L10n.t("ui2.13"))
                        .font(.novaCallout).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, Nova.Space.m)
                } else {
                    ForEach(model.pending) { approval in
                        HStack(alignment: .top, spacing: Nova.Space.m) {
                            Image(systemName: "hand.raised.fill")
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(approval.tool) · \(approval.agent)")
                                    .font(.novaBody.weight(.medium))
                                Text(approval.command)
                                    .font(.novaMonoSmall).foregroundStyle(.secondary).lineLimit(2)
                                Text(approval.risk).font(.novaCaption).foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Button(L10n.t("action.permit")) { model.decide(approvalID: approval.id, approved: true) }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                            Button(L10n.t("action.deny")) { model.decide(approvalID: approval.id, approved: false) }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                        .padding(.vertical, 4)
                        Divider().opacity(0.4)
                    }
                }
            }
        }
    }

    private var rulesSection: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                SectionHeader(L10n.t("ui2.14"))
                HStack(spacing: Nova.Space.s) {
                    TextField(L10n.t("ui2.15"), text: patternBox.binding)
                        .textFieldStyle(.roundedBorder)
                    Picker("", selection: decisionBox.binding) {
                        Text(L10n.t("action.allow")).tag(InterceptDecision.allow)
                        Text(L10n.t("action.ask")).tag(InterceptDecision.ask)
                        Text(L10n.t("action.deny")).tag(InterceptDecision.deny)
                    }
                    .labelsHidden().frame(width: 86)
                    Button(L10n.t("action.add")) {
                        model.addRule(pattern: patternBox.value, decision: decisionBox.value)
                        patternBox.value = ""
                    }
                    .disabled(pattern.isEmpty)
                }
                VStack(spacing: 0) {
                    ForEach(model.rules) { rule in
                        HStack(spacing: Nova.Space.s) {
                            StatusChip(rule.decision == .allow ? L10n.t("action.allow") : (rule.decision == .deny ? L10n.t("action.deny") : L10n.t("action.ask")),
                                       tint: rule.decision == .allow ? Color(red: 0.15, green: 0.68, blue: 0.55) : (rule.decision == .deny ? .red : .orange))
                                .frame(width: 52, alignment: .leading)
                            Text(rule.pattern).font(.novaMonoSmall)
                            Spacer()
                            Button { ruleToDelete.value = rule.id } label: {
                                Image(systemName: "trash").font(.system(size: 10))
                            }
                            .buttonStyle(.plain).foregroundStyle(.tertiary)
                            .help(L10n.t("ux.deleteRuleTitle"))
                        }
                        .padding(.vertical, 4)
                        Divider().opacity(0.35)
                    }
                }
            }
        }
    }
}

// MARK: - Settings

public struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.settings")) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: Nova.Space.l) {
                    runtimeCard
                    securityCard
                    aboutCard
                }
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.xl)
            }
        }
    }

    private var runtimeCard: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                SectionHeader(L10n.t("settings.runtime"))
                HStack {
                    Text(L10n.t("settings.mode")).font(.novaBody)
                    Spacer()
                    Picker("", selection: Binding(get: { model.permissionMode }, set: { model.setPermissionMode($0) })) {
                        ForEach(PermissionMode.allCases, id: \.self) { Text($0.l10nName).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                HStack {
                    Text(L10n.t("settings.maxRounds")).font(.novaBody)
                    Spacer()
                    HStack(spacing: 4) {
                        TextField("", value: Binding(get: { model.maxRounds }, set: { model.setMaxRounds($0) }), format: .number)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .frame(width: 34)
                        Stepper("", value: Binding(get: { model.maxRounds }, set: { model.setMaxRounds($0) }), in: 1...20)
                            .labelsHidden()
                            .controlSize(.mini)
                            .fixedSize()
                    }
                }
                HStack {
                    Text(L10n.t("settings.perRound")).font(.novaBody)
                    Spacer()
                    HStack(spacing: 4) {
                        TextField("", value: Binding(get: { model.intentsPerRound }, set: { model.setIntentsPerRound($0) }), format: .number)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .frame(width: 34)
                        Stepper("", value: Binding(get: { model.intentsPerRound }, set: { model.setIntentsPerRound($0) }), in: 1...8)
                            .labelsHidden()
                            .controlSize(.mini)
                            .fixedSize()
                    }
                }
                HStack {
                    Text(L10n.t("settings.appearance")).font(.novaBody)
                    Spacer()
                    Picker("", selection: Binding(get: { model.appearance }, set: { model.setAppearance($0) })) {
                        Text(L10n.t("settings.system")).tag("system")
                        Text(L10n.t("settings.light")).tag("light")
                        Text(L10n.t("settings.dark")).tag("dark")
                    }
                    .labelsHidden().fixedSize()
                }
                HStack {
                    Text(L10n.t("settings.language")).font(.novaBody)
                    Spacer()
                    Picker("", selection: Binding(get: { model.language }, set: { model.setLanguage($0) })) {
                        Text("简体中文").tag("zh")
                        Text("English").tag("en")
                        Text("Русский").tag("ru")
                    }
                    .labelsHidden().fixedSize()
                }
                HStack {
                    Text(L10n.t("settings.parallel")).font(.novaBody)
                    Spacer()
                    HStack(spacing: 4) {
                        TextField("", value: Binding(get: { model.concurrency }, set: { model.setConcurrency($0) }), format: .number)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .frame(width: 34)
                        Stepper("", value: Binding(get: { model.concurrency }, set: { model.setConcurrency($0) }), in: 1...5)
                            .labelsHidden()
                            .controlSize(.mini)
                            .fixedSize()
                    }
                }
                Divider().opacity(0.5)
                KVRow(L10n.t("settings.tasks"), L10n.f("settings.tasksValue", model.counts.runningTasks, model.tasks.count))
                KVRow(L10n.t("settings.defaultModel"), model.profiles.first(where: \.isDefault)?.name ?? L10n.t("state.notConfigured"))
                KVRow(L10n.t("settings.shell"), ShellService.current.displayName, mono: true)
                KVRow(L10n.t("settings.database"), model.store.db.path, mono: true)
                KVRow(L10n.t("settings.workspace"), Workspace.root().path, mono: true)
                KVRow(L10n.t("settings.startup"), String(format: "%.1f ms", model.startupMilliseconds), mono: true)
                KVRow(L10n.t("settings.refreshTime"), model.lastRefreshMS == 0 ? "—" : String(format: "%.1f ms", model.lastRefreshMS), mono: true)
                HStack {
                    ActionChip(L10n.t("action.reveal"), symbol: "folder", tint: .secondary) { model.revealDatabase() }
                    Spacer()
                }
            }
        }
    }

    private var securityCard: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                SectionHeader(L10n.t("settings.security"))
                HStack(spacing: Nova.Space.s) {
                    Text(L10n.t("settings.proxy")).font(.novaBody)
                    Text(model.proxyRunning ? ":\(model.proxyPort)" : L10n.t("state.stopped"))
                        .font(.novaMonoSmall)
                        .foregroundStyle(model.proxyRunning ? Color(red: 0.15, green: 0.68, blue: 0.55) : .secondary)
                    Spacer()
                    if model.proxyRunning {
                        ActionChip(L10n.t("action.copyEnv"), symbol: "doc.on.doc", tint: .secondary) { model.copyProxyHint() }
                    }
                    ActionChip(model.proxyRunning ? L10n.t("action.proxyStop") : L10n.t("action.proxyStart"),
                               symbol: model.proxyRunning ? "stop.circle" : "play.circle",
                               tint: model.proxyRunning ? .red : Nova.accent) { model.toggleProxy() }
                }
                Divider().opacity(0.5)
                HStack(spacing: Nova.Space.s) {
                    Text(L10n.t("settings.ca")).font(.novaBody)
                    Text(model.caFingerprint.isEmpty ? L10n.t("ui2.16") : String(model.caFingerprint.prefix(16)) + "…")
                        .font(.novaMonoSmall)
                        .foregroundStyle(.secondary)
                    Spacer()
                    ActionChip(L10n.t("action.copyCA"), symbol: "doc.on.doc", tint: .secondary) { model.copyCAPEM() }
                    ActionChip(L10n.t("action.openDir"), symbol: "folder", tint: .secondary) { model.revealCADirectory() }
                }
                if let notAfter = model.caNotAfter {
                    KVRow(L10n.t("settings.validUntil"), notAfter.shortTime)
                }
            }
        }
    }

    private var aboutCard: some View {
        NovaCard {
            HStack(spacing: Nova.Space.s) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Nova.brandGradient).frame(width: 34, height: 34)
                    Image(systemName: "scope").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                }
                Text("ARTEX Nova").font(.novaHeadline)
                Spacer()
                Text("v0.1.0").font(.novaMonoSmall).foregroundStyle(.tertiary)
            }
        }
    }
}

// MARK: - Command palette

public struct CommandPaletteView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var queryBox = UIBox("")
    @StateObject private var hitsBox = UIBox<[SearchHit]>([])
    private var query: String { queryBox.value }
    private var hits: [SearchHit] { hitsBox.value }
    @FocusState private var focused: Bool

    private var commands: [(String, String, Route)] {
        [
            (L10n.t("route.dashboard"), "rectangle.3.group", .dashboard),
            (L10n.t("route.tasks"), "list.bullet.rectangle.portrait", .tasks),
            (L10n.t("route.findings"), "exclamationmark.shield", .findings),
            (L10n.t("route.assets"), "cube.transparent", .assets),
            (L10n.t("route.graph"), "point.3.connected.trianglepath.dotted", .graph),
            (L10n.t("route.traffic"), "arrow.left.arrow.right", .traffic),
            (L10n.t("route.chat"), "bubble.left.and.bubble.right", .chat),
            ("Agent", "person.2.badge.gearshape", .agents),
            (L10n.t("route.llm"), "cpu", .llm),
            (L10n.t("route.intercept"), "hand.raised", .intercept),
            (L10n.t("route.settings"), "slider.horizontal.3", .settings),
        ]
    }

    private var filteredCommands: [(String, String, Route)] {
        guard !query.isEmpty else { return commands }
        return commands.filter { $0.0.localizedCaseInsensitiveContains(query) }
    }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Nova.Space.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L10n.t("ui2.17"), text: queryBox.binding)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($focused)
                    .onSubmit(activateFirst)
            }
            .padding(Nova.Space.l)
            Divider().opacity(0.5)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !filteredCommands.isEmpty {
                        Text(L10n.t("palette.jump")).sectionLabel().padding(.horizontal, Nova.Space.l).padding(.top, Nova.Space.s)
                        ForEach(filteredCommands, id: \.0) { title, symbol, route in
                            row(title: title, subtitle: L10n.t("palette.page"), symbol: symbol) {
                                model.route = route
                                dismiss()
                            }
                        }
                    }
                    if !hits.isEmpty {
                        Text(L10n.t("ui2.18")).sectionLabel().padding(.horizontal, Nova.Space.l).padding(.top, Nova.Space.s)
                        ForEach(hits) { hit in
                            row(title: hit.title, subtitle: hit.subtitle, symbol: symbol(for: hit.kind)) {
                                switch hit.kind {
                                case "finding": model.openFinding(hit.id)
                                case "asset": model.route = .assets
                                case "intent": model.route = .graph
                                default: model.route = .traffic
                                }
                                dismiss()
                            }
                        }
                    }
                    if filteredCommands.isEmpty && hits.isEmpty && !query.isEmpty {
                        Text(L10n.t("ui2.19")).font(.novaCallout).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity).padding(Nova.Space.l)
                    }
                }
                .padding(.vertical, Nova.Space.s)
            }
            .frame(maxHeight: 360)
        }
        .frame(width: 520)
        .background(.regularMaterial)
        .onAppear { focused = true }
        .onExitCommand { dismiss() }
        .onChange(of: query) { _, value in
            hitsBox.value = (try? model.store.search(value, limit: 12)) ?? []
        }
    }

    private func activateFirst() {
        if let first = filteredCommands.first {
            model.route = first.2
            dismiss()
        }
    }

    private func row(title: String, subtitle: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Nova.Space.s) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Nova.accent).frame(width: 16)
                Text(title).font(.novaBody).lineLimit(1)
                Spacer()
                Text(subtitle).font(.novaCaption).foregroundStyle(.tertiary).lineLimit(1)
            }
            .padding(.horizontal, Nova.Space.l)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func symbol(for kind: String) -> String {
        switch kind {
        case "finding": return "exclamationmark.triangle"
        case "asset": return "cube.transparent"
        case "intent": return "point.3.connected.trianglepath.dotted"
        default: return "arrow.left.arrow.right"
        }
    }
}
