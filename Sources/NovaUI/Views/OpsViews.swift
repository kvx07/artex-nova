import SwiftUI
import NovaCore

// MARK: - Tools

public struct ToolsView: View {
    @EnvironmentObject private var model: AppModel

    public init() {}

    private var planner: [(name: String, description: String, mutating: Bool)] {
        ToolRegistry.planner().summaries()
    }
    private var worker: [(name: String, description: String, mutating: Bool)] {
        ToolRegistry.worker().summaries()
    }

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.tools"), subtitle: L10n.f("tools.subtitle", planner.count + worker.count)) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: Nova.Space.l) {
                    section(L10n.t("ui2.20"), planner)
                    section(L10n.t("ui2.21"), worker)
                }
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.xl)
            }
        }
    }

    private func section(_ title: String, _ items: [(name: String, description: String, mutating: Bool)]) -> some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                SectionHeader(title) {
                    Text("\(items.count)").font(.novaCaption).foregroundStyle(.secondary)
                }
                ForEach(items, id: \.name) { tool in
                    HStack(alignment: .top, spacing: Nova.Space.m) {
                        Text(tool.name)
                            .font(.novaMonoSmall)
                            .foregroundStyle(Nova.accent)
                            .frame(width: 140, alignment: .leading)
                        Text(tool.description)
                            .font(.novaCaption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        Text(tool.mutating ? L10n.t("tool.write") : L10n.t("tool.read"))
                            .font(.novaMicro)
                            .foregroundStyle(tool.mutating ? .orange : .secondary)
                    }
                    .padding(.vertical, 3)
                    Divider().opacity(0.3)
                }
            }
        }
    }
}

// MARK: - Logs

public struct LogsView: View {
    @EnvironmentObject private var model: AppModel

    public init() {}

    private var filtered: [ActivityEvent] {
        guard model.logLevelFilter != "all" else { return model.activity }
        return model.activity.filter { $0.level == model.logLevelFilter }
    }

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.logs"), subtitle: L10n.f("logs.subtitle", filtered.count)) {
                Picker("", selection: Binding(get: { model.logLevelFilter }, set: { model.logLevelFilter = $0 })) {
                    Text(L10n.t("action.all")).tag("all")
                    Text(L10n.t("sev.info")).tag("info")
                    Text(L10n.t("log.warn")).tag("warn")
                    Text(L10n.t("log.error")).tag("error")
                }
                .labelsHidden()
                .frame(width: 110)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(filtered) { event in
                        ActivityRow(event: event)
                            .padding(.vertical, 2)
                    }
                }
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.xl)
            }
        }
    }
}

// MARK: - Usage

public struct UsageView: View {
    @EnvironmentObject private var model: AppModel

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.usage"), subtitle: L10n.f("usage.profiles", model.profiles.count)) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: Nova.Space.l) {
                    NovaCard {
                        VStack(alignment: .leading, spacing: Nova.Space.m) {
                            SectionHeader(L10n.t("ui2.22"))
                            if model.profiles.isEmpty {
                                Text(L10n.t("llm.noProfiles")).font(.novaCallout).foregroundStyle(.tertiary)
                            }
                            ForEach(model.profiles) { profile in
                                let health = model.health[profile.id]
                                HStack(spacing: Nova.Space.s) {
                                    Text(profile.name).font(.novaBody)
                                    Text(profile.format.rawValue)
                                        .font(.novaMicro).foregroundStyle(.tertiary)
                                    if profile.isDefault {
                                        Text(L10n.t("label.default")).font(.novaMicro).foregroundStyle(Nova.accent)
                                    }
                                    Spacer()
                                    Text(L10n.f("health.fails", health?.fails ?? 0))
                                        .font(.novaMonoSmall).foregroundStyle(.secondary)
                                    if health?.isTripped == true {
                                        StatusChip(L10n.t("health.circuitOpen"), tint: .red)
                                    } else {
                                        StatusChip(L10n.t("health.ok"), tint: Color(red: 0.15, green: 0.68, blue: 0.55))
                                    }
                                }
                                if let error = health?.lastError, !error.isEmpty {
                                    Text(error)
                                        .font(.novaMicro).foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                                Divider().opacity(0.3)
                            }
                        }
                    }
                }
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.xl)
            }
        }
    }
}

// MARK: - Workspace

public struct WorkspaceView: View {
    @EnvironmentObject private var model: AppModel

    public init() {}

    private var entries: [(url: URL, files: Int, bytes: Int64)] {
        let root = Workspace.root()
        let manager = FileManager.default
        guard let items = try? manager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        return items.compactMap { url in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return nil }
            let files = (try? manager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey], options: [])) ?? []
            var bytes: Int64 = 0
            for file in files {
                bytes += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
            return (url, files.count, bytes)
        }
        .sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.workspace"), subtitle: L10n.f("workspace.subtitle", entries.count)) {
                ActionChip(L10n.t("action.reveal"), symbol: "folder", tint: .secondary) {
                    PlatformRegistry.shared.services.revealInFileManager(Workspace.root().path)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Nova.Space.l) {
                    NovaCard {
                        VStack(alignment: .leading, spacing: Nova.Space.s) {
                            SectionHeader(L10n.t("workspace.taskFolders"))
                            if entries.isEmpty {
                                Text(L10n.t("workspace.noTaskFolders")).font(.novaCallout).foregroundStyle(.tertiary)
                            }
                            ForEach(entries, id: \.url) { entry in
                                HStack(spacing: Nova.Space.s) {
                                    Image(systemName: "folder")
                                        .foregroundStyle(Nova.accent)
                                    Text(entry.url.lastPathComponent).font(.novaBody)
                                    Spacer()
                                    Text(L10n.f("workspace.files", entry.files, ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file)))
                                        .font(.novaMonoSmall).foregroundStyle(.tertiary)
                                }
                                Divider().opacity(0.3)
                            }
                        }
                    }
                }
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.xl)
            }
        }
    }
}

// MARK: - Extensions (MCP / skills / notifications)

public struct ExtensionsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var box = UIBox("")

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.extensions")) {
                ActionChip(L10n.t("action.reloadMCP"), symbol: "arrow.clockwise", tint: .secondary) { model.reloadMCP() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Nova.Space.l) {
                    NovaCard {
                        VStack(alignment: .leading, spacing: Nova.Space.m) {
                            SectionHeader(L10n.t("extensions.mcp")) {
                                Text("\(model.mcpServers.count)").font(.novaCaption).foregroundStyle(.secondary)
                            }
                            if model.mcpServers.isEmpty {
                                Text(L10n.t("empty.noMCP")).font(.novaCallout).foregroundStyle(.tertiary)
                            }
                            ForEach(model.mcpServers) { server in
                                HStack(spacing: Nova.Space.s) {
                                    Text(server.name).font(.novaBody)
                                    Text("\(server.command) \(server.args.joined(separator: " "))")
                                        .font(.novaMonoSmall).foregroundStyle(.tertiary).lineLimit(1)
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { server.enabled },
                                        set: { model.setMCPServer(server.id, enabled: $0) }
                                    )).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                                }
                            }
                        }
                    }

                    NovaCard {
                        VStack(alignment: .leading, spacing: Nova.Space.m) {
                            SectionHeader(L10n.t("extensions.skills")) {
                                ActionChip(L10n.t("action.scanSkills"), symbol: "arrow.triangle.2.circlepath", tint: .secondary) { model.syncSkills() }
                            }
                            if model.skills.isEmpty {
                                Text(L10n.f("extensions.skillsEmpty", SkillStore.root().path))
                                    .font(.novaCaption).foregroundStyle(.tertiary).lineLimit(1)
                            }
                            ForEach(model.skills) { skill in
                                HStack(spacing: Nova.Space.s) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(skill.name).font(.novaBody)
                                        Text(skill.summary).font(.novaMicro).foregroundStyle(.tertiary).lineLimit(1)
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { skill.enabled },
                                        set: { model.setSkill(skill.id, enabled: $0) }
                                    )).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                                }
                            }
                        }
                    }

                    NovaCard {
                        VStack(alignment: .leading, spacing: Nova.Space.m) {
                            SectionHeader(L10n.t("extensions.notifications"))
                            HStack {
                                Text(L10n.t("extensions.notifyOnFinish")).font(.novaBody)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { model.notifyEnabled },
                                    set: { model.setNotify($0) }
                                )).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                            }
                            HStack {
                                Text("Webhook").font(.novaBody)
                                TextField("https://…", text: Binding(
                                    get: { box.value.isEmpty ? model.webhookURL : box.value },
                                    set: { box.value = $0 }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 320)
                                ActionChip(L10n.t("action.save"), symbol: "checkmark", tint: .secondary) {
                                    model.saveWebhook(box.value)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Nova.Space.xl)
                .padding(.bottom, Nova.Space.xl)
            }
        }
    }
}
