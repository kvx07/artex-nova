import SwiftUI
import NovaCore

// MARK: - Traffic (master / detail, request vs response)

public struct TrafficView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var selectionBox = UIBox<Int64?>(nil)
    private var selection: Int64? { selectionBox.value }

    public init() {}

    private var selected: Exchange? {
        if let selection, let hit = model.exchanges.first(where: { $0.id == selection }) { return hit }
        return model.exchanges.first
    }

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.traffic"), subtitle: L10n.f("traffic.subtitle", model.counts.exchanges)) {
                HStack(spacing: Nova.Space.s) {
                    ActionChip(L10n.t("ui.27"), symbol: "square.and.arrow.down", tint: .secondary) { model.importHAR() }
                    ActionChip(L10n.t("ui.28"), symbol: "square.and.arrow.up", tint: .secondary) { model.exportHAR() }
                    SearchField(text: Binding(get: { model.trafficQuery }, set: { model.trafficQuery = $0 }), placeholder: L10n.t("ui.29"), focusToken: model.searchFocusToken)
                }
            }

            HSplitView {
                list
                    .frame(minWidth: 320, idealWidth: 420)
                detail
                    .frame(minWidth: 380)
            }
            .padding(.horizontal, Nova.Space.l)
            .padding(.bottom, Nova.Space.m)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(model.filteredExchanges) { exchange in
                    HStack(spacing: Nova.Space.s) {
                        Text(exchange.method)
                            .font(.novaMicro)
                            .foregroundStyle(Nova.accent)
                            .frame(width: 54, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(exchange.path.isEmpty ? "/" : exchange.path)
                                .font(.novaMonoSmall)
                                .lineLimit(1)
                            Text(exchange.host).font(.novaCaption).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text("\(exchange.statusCode)")
                            .font(.novaMonoSmall)
                            .foregroundStyle(statusColor(exchange.statusCode))
                        Text("\(exchange.durationMS)ms")
                            .font(.novaMonoSmall).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .background(selected?.id == exchange.id ? Nova.accent.opacity(0.10) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { selectionBox.value = exchange.id }
                }
            }
            .padding(Nova.Space.s)
        }
        .background(Color.primary.opacity(0.02), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var detail: some View {
        if let exchange = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: Nova.Space.m) {
                    HStack(spacing: Nova.Space.s) {
                        Text(exchange.method).font(.novaMicro).foregroundStyle(Nova.accent)
                        Text(exchange.url).font(.novaMonoSmall).textSelection(.enabled).lineLimit(2)
                        Spacer()
                    }
                    HStack(spacing: Nova.Space.m) {
                        StatusChip("\(exchange.statusCode)", tint: statusColor(exchange.statusCode))
                        StatusChip("\(exchange.durationMS) ms", tint: .secondary)
                        StatusChip(exchange.mime.isEmpty ? L10n.t("ui.30") : exchange.mime, tint: .secondary)
                        Spacer()
                    }

                    HStack(alignment: .top, spacing: Nova.Space.m) {
                        section(L10n.t("ui.31"), headers: exchange.requestHeaders, body: exchange.requestPreview)
                        section(L10n.t("ui.32"), headers: exchange.responseHeaders, body: exchange.responsePreview)
                    }
                }
                .padding(Nova.Space.l)
            }
        } else {
            EmptyState(symbol: "arrow.left.arrow.right", title: L10n.t("ui.33"), message: L10n.t("ui.34"))
        }
    }

    private func section(_ title: String, headers: [String: String], body: String) -> some View {
        VStack(alignment: .leading, spacing: Nova.Space.s) {
            Text(title).sectionLabel()
            VStack(alignment: .leading, spacing: 2) {
                ForEach(headers.sorted(by: { $0.key < $1.key }), id: \.key) { key, value in
                    HStack(alignment: .top, spacing: 4) {
                        Text(key).font(.novaMonoSmall).foregroundStyle(Nova.accent.opacity(0.9))
                        Text(value).font(.novaMonoSmall).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                if headers.isEmpty { Text("—").font(.novaMonoSmall).foregroundStyle(.tertiary) }
            }
            CodeBlock(body.isEmpty ? L10n.t("ui.12") : body, maxHeight: 320)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusColor(_ code: Int) -> Color {
        switch code {
        case 200..<300: return Color(red: 0.15, green: 0.68, blue: 0.55)
        case 300..<400: return .orange
        case 400..<500: return Color(red: 0.92, green: 0.36, blue: 0.28)
        case 500...: return Color(red: 0.92, green: 0.26, blue: 0.28)
        default: return .secondary
        }
    }
}

// MARK: - Chat

public final class ChatState: ObservableObject {
    @Published public var draft = ""
    @Published public var messages: [ChatMessage] = []
    @Published public var streaming = false
    public let sessionID = "main"
    public init() {}
}

public struct ChatView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var chat = ChatState()
    private var messages: [ChatMessage] {
        get { chat.messages }
        nonmutating set { chat.messages = newValue }
    }
    private var draft: String {
        get { chat.draft }
        nonmutating set { chat.draft = newValue }
    }
    private var streaming: Bool {
        get { chat.streaming }
        nonmutating set { chat.streaming = newValue }
    }
    private var sessionID: String { chat.sessionID }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.chat")) { EmptyView() }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Nova.Space.m) {
                        ForEach(messages) { message in
                            bubble(message).id(message.id)
                        }
                        if messages.isEmpty {
                            EmptyState(symbol: "bubble.left.and.bubble.right",
                                       title: L10n.t("ui.35"),
                                       message: L10n.t("chat.emptyExample"))
                                .frame(height: 300)
                        }
                    }
                    .padding(Nova.Space.xl)
                }
                .onChange(of: messages.count) {
                    if let last = messages.last { withAnimation(.novaSpring) { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }

            composer
        }
        .onAppear(perform: loadHistory)
    }

    private func bubble(_ message: ChatMessage) -> some View {
        HStack(alignment: .top, spacing: Nova.Space.s) {
            if message.role == "user" { Spacer(minLength: 60) }
            VStack(alignment: .leading, spacing: 4) {
                Text(message.role == "user" ? L10n.t("chat.roleYou") : "Nova")
                    .font(.novaMicro)
                    .foregroundStyle(.tertiary)
                ChatText(content: message.content)
                    .font(.novaBody)
                    .textSelection(.enabled)
                    .padding(.horizontal, Nova.Space.m)
                    .padding(.vertical, Nova.Space.s)
                    .background(
                        message.role == "user" ? Nova.accent.opacity(0.14) : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
            }
            if message.role != "user" { Spacer(minLength: 60) }
        }
    }

    private var composer: some View {
        HStack(spacing: Nova.Space.s) {
            TextField(streaming ? L10n.t("ui.36") : L10n.t("ui.37"),
                      text: Binding(get: { chat.draft }, set: { chat.draft = $0 }), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.novaBody)
                .lineLimit(1...4)
                .padding(.horizontal, Nova.Space.m)
                .padding(.vertical, Nova.Space.s)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onSubmit(send)
                .disabled(streaming)
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(draft.isEmpty ? Color.secondary.opacity(0.5) : Nova.accent)
            }
            .buttonStyle(.plain)
            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || streaming)
        }
        .padding(Nova.Space.l)
        .background(.bar)
    }

    private func loadHistory() {
        messages = (try? model.store.activity.chat(sessionID: sessionID)) ?? []
        if messages.isEmpty {
            messages = [
                ChatMessage(id: -1, sessionID: sessionID, role: "assistant",
                            content: L10n.t("chat.welcome"))
            ]
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        append(role: "user", content: text)

        guard let profile = model.profiles.first(where: \.isDefault), !profile.baseURL.isEmpty else {
            append(role: "assistant", content: L10n.t("chat.noProfile"))
            return
        }

        streaming = true
        let provider = ProviderFactory.make(profile)
        let taskContext = contextSummary()
        let system = """
        你是 ARTEX Nova 的控制台助手。基于下面的任务与双图状态回答，回答要短、具体、可执行。
        没有证据支持的结论必须标注「未验证」。

        \(taskContext)
        """
        Task {
            var reply = ""
            do {
                for try await event in provider.stream(
                    system: system,
                    messages: [LLMMessage(user: text)],
                    tools: [],
                    maxTokens: 1200
                ) {
                    if case .textDelta(let delta) = event {
                        reply += delta
                        if let index = messages.lastIndex(where: { $0.role == "assistant" && $0.id == -2 }) {
                            messages[index].content = reply
                        } else {
                            append(role: "assistant", content: reply, transientID: -2)
                        }
                    }
                }
                if reply.isEmpty { reply = L10n.t("ui.39") }
                try? model.store.activity.appendChat(sessionID: sessionID, role: "assistant", content: reply)
            } catch {
                append(role: "assistant", content: L10n.f("chat.callFailed", error.localizedDescription))
            }
            streaming = false
        }
    }

    private func append(role: String, content: String, transientID: Int64? = nil) {
        let id = transientID ?? Int64(Date().timeIntervalSince1970 * 1000)
        if transientID == nil {
            try? model.store.activity.appendChat(sessionID: sessionID, role: role, content: content)
        }
        messages.append(ChatMessage(id: id, sessionID: sessionID, role: role, content: content))
    }

    private func contextSummary() -> String {
        let task = model.selectedTask
        let findings = model.findings.prefix(5).map { "- [\($0.severity.l10nName)] \($0.name)（\($0.verification.displayName)）" }.joined(separator: "\n")
        return """
        目标：\(task?.goal ?? L10n.t("ui.40"))
        节点：intent \(model.nodes.filter { $0.kind == .intent }.count) / fact \(model.nodes.filter { $0.kind == .fact }.count) / finding \(model.nodes.filter { $0.kind == .finding }.count)
        最近发现：
        \(findings.isEmpty ? "无" : findings)
        """
    }
}
