import SwiftUI
import NovaCore

// MARK: - Findings list

public struct FindingsView: View {
    @EnvironmentObject private var model: AppModel

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.findings"), subtitle: L10n.f("findings.subtitle", model.findings.count, model.counts.confirmedFindings)) {
                HStack(spacing: Nova.Space.s) {
                    if model.counts.findings > 0 {
                        ActionChip(L10n.t("action.verifyAll"), symbol: "checkmark.seal") {
                            for finding in model.findings where finding.poeLevel == 0 {
                                model.verifyFinding(finding.id)
                            }
                        }
                    }
                }
            }

            HStack(spacing: Nova.Space.s) {
                SearchField(text: Binding(get: { model.searchText }, set: { model.searchText = $0 }), placeholder: L10n.t("findings.search"), focusToken: model.searchFocusToken)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chip(L10n.t("action.all"), active: model.severityFilter == nil) { model.severityFilter = nil }
                        ForEach(Severity.allCases, id: \.self) { severity in
                            chip(severity.l10nName, active: model.severityFilter == severity,
                                 tint: Nova.severityColor(severity)) { model.severityFilter = severity }
                        }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, Nova.Space.xl)
            .padding(.bottom, Nova.Space.m)

            if model.filteredFindings.isEmpty {
                EmptyState(symbol: "checkmark.shield", title: L10n.t("findings.empty.title"),
                           message: L10n.t("findings.empty.message"))
            } else {
                ScrollView {
                    LazyVStack(spacing: Nova.Space.s) {
                        ForEach(model.filteredFindings) { finding in
                            FindingRow(finding: finding)
                                .contentShape(Rectangle())
                                .onTapGesture { model.openFinding(finding.id) }
                                .hoverLift(1.002)
                        }
                    }
                    .padding(.horizontal, Nova.Space.xl)
                    .padding(.bottom, Nova.Space.xl)
                }
            }
        }
    }

    private func chip(_ title: String, active: Bool, tint: Color = Nova.accent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.novaCaption)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(active ? tint.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
                .foregroundStyle(active ? tint : .secondary)
        }
        .buttonStyle(.plain)
        .animation(.novaSnap, value: active)
    }
}

// MARK: - Finding detail

public struct FindingDetailView: View {
    var findingID: Int64
    @EnvironmentObject private var model: AppModel

    public init(findingID: Int64) { self.findingID = findingID }

    private var finding: Finding? { model.findings.first(where: { $0.id == findingID }) }
    private var bindings: [Exchange] {
        guard let links = try? model.store.findings.bindings(findingID: findingID) else { return [] }
        var result: [Exchange] = []
        for link in links {
            if let exchange = try? model.store.traffic.get(link.exchangeID) { result.append(exchange) }
        }
        return result
    }

    public var body: some View {
        if let finding {
            ScrollView {
                VStack(alignment: .leading, spacing: Nova.Space.l) {
                    header(finding)
                    HStack(alignment: .top, spacing: Nova.Space.l) {
                        VStack(spacing: Nova.Space.l) {
                            summaryCard(finding)
                            evidenceCard(finding)
                            if !bindings.isEmpty { trafficCard }
                        }
                        VStack(spacing: Nova.Space.l) {
                            verificationCard(finding)
                            retestCard(finding)
                            metaCard(finding)
                        }
                        .frame(width: 280)
                    }
                }
                .padding(Nova.Space.xl)
                .frame(maxWidth: 1100, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        } else {
            EmptyState(symbol: "exclamationmark.triangle", title: L10n.t("findings.notFound"), message: L10n.t("ui2.1"))
        }
    }

    private func header(_ finding: Finding) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                Button {
                    model.route = .findings
                } label: {
                    Label(L10n.t("findings.back"), systemImage: "chevron.left")
                        .font(.novaCaption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                HStack(spacing: Nova.Space.s) {
                    SeverityPill(finding.severity)
                    Text(finding.name).font(.novaTitle).tracking(-0.3)
                }
                Text(finding.summary).font(.novaBody).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: Nova.Space.s) {
                Menu {
                    ForEach(FindingStatus.allCases, id: \.self) { status in
                        Button(status.l10nName) { model.saveFindingStatus(finding.id, status: status) }
                    }
                } label: {
                    Label(finding.status.l10nName, systemImage: "flag")
                        .font(.novaCaption)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 110)

                ActionChip(L10n.t("findings.verify"), symbol: "checkmark.seal") { model.verifyFinding(finding.id) }
                if model.retesting.contains(finding.id) {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.small)
                        Text(L10n.t("findings.retesting")).font(.novaCaption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                } else {
                    ActionChip(L10n.t("findings.reverify"), symbol: "arrow.triangle.2.circlepath") { model.retest(finding.id) }
                }
                ActionChip(L10n.t("action.report"), symbol: "doc.text", tint: .secondary) { model.makeFindingReport(finding) }
            }
        }
    }

    private func summaryCard(_ finding: Finding) -> some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                SectionHeader(L10n.t("card.summary"))
                Text(finding.summary.isEmpty ? L10n.t("label.notFilled") : finding.summary)
                    .font(.novaBody)
                    .textSelection(.enabled)
                if !finding.report.isEmpty {
                    Divider().opacity(0.5)
                    Text(finding.report).font(.novaCallout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
    }

    private func evidenceCard(_ finding: Finding) -> some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                SectionHeader(L10n.t("card.evidence")) {
                    if finding.poeLevel > 0 {
                        StatusChip("POE \(finding.poeLevel)", tint: Nova.accent)
                    }
                }
                CodeBlock(finding.evidence.isEmpty ? L10n.t("label.noEvidence") : finding.evidence, maxHeight: 220)
            }
        }
    }

    private var trafficCard: some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                SectionHeader(L10n.t("card.bindings"), subtitle: L10n.f("findings.bindings", bindings.count))
                ForEach(bindings) { exchange in
                    VStack(alignment: .leading, spacing: 4) {
                        ExchangeRow(exchange: exchange)
                        if !exchange.responsePreview.isEmpty {
                            CodeBlock(exchange.responsePreview, maxHeight: 120)
                        }
                    }
                    Divider().opacity(0.4)
                }
            }
        }
    }

    private func verificationCard(_ finding: Finding) -> some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                SectionHeader(L10n.t("findings.evidenceStrength"))
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { level in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(level < finding.poeLevel ? Nova.accent : Color.primary.opacity(0.08))
                            .frame(height: 5)
                    }
                }
                Text(finding.verification.l10nName)
                    .font(.novaBody.weight(.medium))
                    .foregroundStyle(finding.verification == .verified ? Color(red: 0.15, green: 0.68, blue: 0.55) : .secondary)
                Text(finding.verificationNote.isEmpty ? L10n.t("findings.noVerification") : finding.verificationNote)
                    .font(.novaCaption)
                    .foregroundStyle(.secondary)

            }
        }
    }

    private func retestCard(_ finding: Finding) -> some View {
        let history = (try? model.store.findings.retests(findingID: finding.id)) ?? []
        let latest = model.latestRetests[finding.id] ?? history.first
        return NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                SectionHeader(L10n.t("card.retest"))
                if let latest {
                    HStack(spacing: 5) {
                        Image(systemName: latest.verdict?.symbol ?? "clock")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tint(latest.verdict))
                        Text(latest.verdict?.l10nName ?? latest.status.l10nName)
                            .font(.novaBody.weight(.medium))
                            .foregroundStyle(tint(latest.verdict))
                        Spacer()
                        Text(latest.createdAt.relativeLabel).font(.novaMicro).foregroundStyle(.tertiary)
                    }
                    Text(latest.summary.isEmpty ? latest.notes : latest.summary)
                        .font(.novaCaption)
                        .foregroundStyle(.secondary)
                    if !latest.exchangeIDs.isEmpty {
                        Button(L10n.f("findings.newEvidence", String(latest.exchangeIDs[0]))) {
                            model.selectedExchangeID = latest.exchangeIDs[0]
                            model.route = .traffic
                        }
                        .buttonStyle(.plain)
                        .font(.novaCaption)
                        .foregroundStyle(Nova.accent)
                    }
                } else {
                    Text(L10n.t("findings.noRetest")).font(.novaCaption).foregroundStyle(.tertiary)
                }
                if history.count > 1 {
                    Divider().opacity(0.4)
                    ForEach(history.prefix(3)) { item in
                        HStack(spacing: 5) {
                            Text(item.verdict?.l10nName ?? item.status.l10nName)
                                .font(.novaMicro).foregroundStyle(tint(item.verdict))
                            Spacer()
                            Text(item.createdAt.shortTime).font(.novaMicro).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }

    private func tint(_ verdict: RetestVerdict?) -> Color {
        switch verdict {
        case .reproduced: return Color(red: 0.92, green: 0.26, blue: 0.28)
        case .fixed: return Color(red: 0.15, green: 0.68, blue: 0.55)
        case .inconclusive, .none: return .secondary
        }
    }

    private func metaCard(_ finding: Finding) -> some View {
        NovaCard {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                SectionHeader(L10n.t("card.metadata"))
                KVRow(L10n.t("label.category"), finding.vulnClass.isEmpty ? "—" : finding.vulnClass, mono: true)
                KVRow("Worker", finding.worker.isEmpty ? "—" : finding.worker)
                KVRow(L10n.t("settings.tasks"), finding.taskID.map { "#\($0)" } ?? "—", mono: true)
                KVRow(L10n.t("label.created"), finding.createdAt.shortTime)
                KVRow(L10n.t("card.assets"), finding.assetIDs.isEmpty ? "—" : finding.assetIDs.map { "#\($0)" }.joined(separator: ", "), mono: true)
            }
        }
    }
}

// MARK: - Assets

public struct AssetsView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var selectedBox = UIBox<Asset?>(nil)
    private var selected: Asset? { selectedBox.value }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L10n.t("route.assets"), subtitle: L10n.f("assets.subtitle", model.assets.count, Int(model.coverageRatio * 100))) { EmptyView() }

            HStack(spacing: Nova.Space.s) {
                SearchField(text: Binding(get: { model.searchText }, set: { model.searchText = $0 }), placeholder: L10n.t("assets.search"), focusToken: model.searchFocusToken)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chip(L10n.t("action.all"), active: model.assetTypeFilter == nil) { model.assetTypeFilter = nil }
                        ForEach(AssetType.allCases, id: \.self) { type in
                            chip(type.l10nName, active: model.assetTypeFilter == type) { model.assetTypeFilter = type }
                        }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, Nova.Space.xl)
            .padding(.bottom, Nova.Space.m)

            if model.filteredAssets.isEmpty {
                EmptyState(symbol: "cube.transparent", title: L10n.t("assets.empty.title"),
                           message: L10n.t("assets.empty.message"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        header
                        ForEach(model.filteredAssets) { asset in
                            AssetRow(asset: asset, selected: selected?.id == asset.id)
                                .contentShape(Rectangle())
                                .onTapGesture { selectedBox.value = asset }
                            Divider().opacity(0.35)
                        }
                    }
                    .padding(.horizontal, Nova.Space.xl)
                    .padding(.bottom, Nova.Space.xl)
                }
            }
        }
        .inspector(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selectedBox.value = nil } })) {
            if let selected {
                AssetInspector(asset: selected)
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
            }
        }
    }

    private var header: some View {
        HStack(spacing: Nova.Space.m) {
            Text(L10n.t("label.type")).sectionLabel().frame(width: 66, alignment: .leading)
            Text(L10n.t("card.assets")).sectionLabel().frame(maxWidth: .infinity, alignment: .leading)
            Text(L10n.t("label.status")).sectionLabel().frame(width: 44, alignment: .trailing)
            Text(L10n.t("label.tech")).sectionLabel().frame(width: 120, alignment: .leading)
            Text(L10n.t("label.recent")).sectionLabel().frame(width: 80, alignment: .trailing)
        }
        .padding(.vertical, 6)
    }

    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.novaCaption)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(active ? Nova.accent.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
                .foregroundStyle(active ? Nova.accent : .secondary)
        }
        .buttonStyle(.plain)
    }
}

struct AssetRow: View {
    var asset: Asset
    var selected: Bool
    @StateObject private var box = UIBox(false)
    private var hovering: Bool { box.value }

    private var statusColor: Color {
        guard let code = asset.statusCode else { return .secondary }
        switch code {
        case 200..<300: return Color(red: 0.15, green: 0.68, blue: 0.55)
        case 300..<400: return .orange
        default: return Color(red: 0.92, green: 0.36, blue: 0.28)
        }
    }

    var body: some View {
        HStack(spacing: Nova.Space.m) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Nova.accent)
                Text(asset.type.l10nName).font(.novaCaption).foregroundStyle(.secondary)
            }
            .frame(width: 66, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(asset.displayName).font(.novaMonoSmall).lineLimit(1)
                if let title = asset.pageTitle, !title.isEmpty {
                    Text(title).font(.novaCaption).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(asset.statusCode.map { "\($0)" } ?? "—")
                .font(.novaMonoSmall).foregroundStyle(statusColor)
                .frame(width: 44, alignment: .trailing)

            Text(asset.technologies.isEmpty ? "—" : asset.technologies.prefix(3).joined(separator: ", "))
                .font(.novaCaption).foregroundStyle(.secondary).lineLimit(1)
                .frame(width: 120, alignment: .leading)

            Text(asset.lastSeen.relativeLabel)
                .font(.novaCaption).foregroundStyle(.tertiary)
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .background(
            (selected ? Nova.accent.opacity(0.10) : (hovering ? Color.primary.opacity(0.035) : Color.clear)),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .onHover { box.value = $0 }
        .animation(.novaFade, value: hovering)
    }

    private var symbol: String {
        switch asset.type {
        case .rootDomain: return "globe"
        case .subdomain: return "network"
        case .ip: return "number"
        case .service: return "server.rack"
        case .endpoint: return "link"
        case .app: return "app.badge"
        }
    }
}

struct AssetInspector: View {
    var asset: Asset
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Nova.Space.m) {
                HStack(spacing: Nova.Space.s) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Nova.accent)
                    Text(asset.type.l10nName).font(.novaSection)
                }
                Text(asset.displayName).font(.novaMonoSmall).textSelection(.enabled)

                Divider().opacity(0.5)

                KVRow(L10n.t("label.dedupKey"), asset.dedupKey, mono: true)
                if let domain = asset.domain { KVRow(L10n.t("label.domain"), domain, mono: true) }
                if let root = asset.rootDomain, root != asset.domain { KVRow(L10n.t("asset.rootDomain"), root, mono: true) }
                if let ip = asset.ip { KVRow("IP", ip, mono: true) }
                if let port = asset.port { KVRow(L10n.t("label.port"), "\(port)") }
                if let method = asset.method { KVRow(L10n.t("label.method"), method, mono: true) }
                if let code = asset.statusCode { KVRow(L10n.t("label.statusCode"), "\(code)") }
                KVRow(L10n.t("label.firstSeen"), asset.createdAt.shortTime)
                KVRow(L10n.t("label.recent"), asset.lastSeen.shortTime)

                if !asset.technologies.isEmpty {
                    Divider().opacity(0.5)
                    Text(L10n.t("asset.techStack")).sectionLabel()
                    FlowChips(items: asset.technologies)
                }

                Spacer(minLength: 0)
            }
            .padding(Nova.Space.l)
        }
    }
}

struct FlowChips: View {
    var items: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { item in
                Text(item)
                    .font(.novaMonoSmall)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
        }
    }
}
