import SwiftUI
import NovaCore

// MARK: - Graph
//
// Ported from the original ARTEX web explorer (web/src/components/exploration-graph.tsx):
// Dify-style node cards, a longest-path layered DAG (cycle-safe DFS break + barycenter
// ordering), per-relation edge colours, a dot-grid canvas and a fitted viewport.

public struct GraphView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.reduceMotion) private var reduceMotion
    @StateObject private var selectedBox = UIBox<Int64?>(nil)
    @StateObject private var hoveredBox = UIBox<Int64?>(nil)
    /// nil means "fitted": the canvas derives zoom/pan from the layout, which is what the
    /// original does with `fitView`. Any gesture or control pins explicit values.
    @StateObject private var zoomBox = UIBox<CGFloat?>(nil)
    @StateObject private var panBox = UIBox<CGSize?>(nil)
    @StateObject private var magnifyBaseBox = UIBox<CGFloat?>(nil)
    @StateObject private var panBaseBox = UIBox<CGSize?>(nil)

    public init() {}

    private var selected: Int64? { selectedBox.value }
    private var hovered: Int64? { hoveredBox.value }
    private var nodes: [GraphNode] { model.nodes }
    private var edges: [GraphEdge] { model.edges }

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: L10n.t("ui.43"),
                subtitle: model.selectedTask.map {
                    "\($0.displayTitle) · " + L10n.f("graph.counts", nodes.count, edges.count)
                } ?? L10n.f("graph.counts", nodes.count, edges.count)
            ) {
                HStack(spacing: Nova.Space.s) {
                    if !model.tasks.isEmpty {
                        Menu {
                            ForEach(model.tasks) { task in
                                Button {
                                    model.switchSelectedTask(task.id)
                                } label: {
                                    if task.id == model.selectedTaskID {
                                        Label(task.displayTitle, systemImage: "checkmark")
                                    } else {
                                        Text(task.displayTitle)
                                    }
                                }
                            }
                        } label: {
                            Label(L10n.t("graph.taskPicker"), systemImage: "chevron.up.chevron.down")
                                .font(.novaCaption)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        Divider().frame(height: 12)
                    }
                    legend
                    Divider().frame(height: 12)
                    resetButton
                }
            }

            if nodes.isEmpty {
                EmptyState(symbol: "point.3.connected.trianglepath.dotted", title: L10n.t("ui.14"),
                           message: L10n.t("ui.15"))
            } else {
                GeometryReader { geo in
                    let layout = GraphLayout(nodes: nodes, edges: edges)
                    canvas(layout: layout, viewport: geo.size)
                }
                .padding(.horizontal, Nova.Space.l)
                .padding(.bottom, Nova.Space.m)
                .background(
                    RoundedRectangle(cornerRadius: Nova.Radius.panel, style: .continuous)
                        .fill(Color.primary.opacity(0.02))
                        .padding(.horizontal, Nova.Space.m)
                )
            }

            if let selected, let node = nodes.first(where: { $0.id == selected }) {
                nodeInspector(node)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.novaSpring, value: selected)
    }

    // MARK: Header

    private var legend: some View {
        HStack(spacing: Nova.Space.m) {
            ForEach([NodeKind.goal, .intent, .fact, .finding], id: \.self) { kind in
                HStack(spacing: 4) {
                    Image(systemName: Self.icon(kind))
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 11, height: 11)
                        .background(Nova.kindColor(kind), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    Text(kind.l10nName).font(.novaMicro).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 5) {
                legendLine(Self.relationColor(.spawns))
                Text(L10n.t("graph.rel.spawns")).font(.novaMicro).foregroundStyle(.secondary)
                legendLine(Self.relationColor(.derivedFrom))
                Text(L10n.t("graph.rel.derived")).font(.novaMicro).foregroundStyle(.secondary)
            }
        }
    }

    private func legendLine(_ color: Color) -> some View {
        Capsule().fill(color).frame(width: 12, height: 2)
    }

    private var resetButton: some View {
        Button { resetView() } label: {
            Label(L10n.t("graph.resetView"), systemImage: "arrow.counterclockwise")
                .font(.novaMicro)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: Capsule())
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(L10n.t("graph.resetView"))
    }

    // MARK: Canvas

    private func canvas(layout: GraphLayout, viewport: CGSize) -> some View {
        let view = resolved(layout: layout, viewport: viewport)
        return ZStack(alignment: .topLeading) {
            grid(viewport: viewport)
                .onTapGesture { location in
                    selectedBox.value = layout.node(at: graphPoint(location, view: view))
                }
            content(layout: layout, view: view)
            zoomCluster(layout: layout, viewport: viewport, view: view)
        }
        .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
        .clipped()
        .simultaneousGesture(magnifyGesture(layout: layout, viewport: viewport))
        .simultaneousGesture(panGesture(layout: layout, viewport: viewport))
    }

    /// Dot grid, matching the original `<Background variant={Dots} gap={16} size={1}>`.
    /// The explicit frame matters: without it the Canvas has no dependable `size`, which is
    /// what collapsed the grid down to a single origin dot.
    private func grid(viewport: CGSize) -> some View {
        let dotOpacity = colorScheme == .dark ? 0.10 : 0.16
        return Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let step: CGFloat = 16
            let radius: CGFloat = 0.6
            var dots = Path()
            var x = step / 2
            while x < size.width {
                var y = step / 2
                while y < size.height {
                    dots.addEllipse(in: CGRect(x: x - radius, y: y - radius,
                                               width: radius * 2, height: radius * 2))
                    y += step
                }
                x += step
            }
            context.fill(dots, with: .color(Color.primary.opacity(dotOpacity)))
        }
        .frame(width: viewport.width, height: viewport.height)
        .contentShape(Rectangle())
    }

    private func content(layout: GraphLayout, view: FitView) -> some View {
        ZStack(alignment: .topLeading) {
            edgeCanvas(layout: layout, view: view)
            ForEach(layout.placed, id: \.node.id) { item in
                nodeCard(item)
            }
        }
        .scaleEffect(view.zoom, anchor: .topLeading)
        .offset(view.pan)
    }

    /// Edges sit in a TimelineView so the flow dashes keep travelling from source to
    /// target. The timeline pauses for Reduce Motion and for graphs big enough that a
    /// per-frame redraw would cost more than it communicates.
    private func edgeCanvas(layout: GraphLayout, view: FitView) -> some View {
        let animated = !reduceMotion && layout.edges.count <= 200
        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animated)) { timeline in
            let phase = Self.dashPhase(at: timeline.date)
            Canvas { context, _ in
                draw(edges: layout.edges, layout: layout, context: &context, phase: phase)
            }
        }
        .frame(width: max(layout.bounds.width, 1), height: max(layout.bounds.height, 1))
        .allowsHitTesting(false)
    }

    private static func dashPhase(at date: Date) -> CGFloat {
        let seconds = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000)
        return CGFloat(-seconds * 26)
    }

    // MARK: Viewport maths

    private struct FitView {
        var zoom: CGFloat
        var pan: CGSize
    }

    private func resolved(layout: GraphLayout, viewport: CGSize) -> FitView {
        let fit = fitView(layout: layout, viewport: viewport)
        return FitView(zoom: zoomBox.value ?? fit.zoom, pan: panBox.value ?? fit.pan)
    }

    /// Mirrors ReactFlow `fitView` with `padding: 0.2`, clamped to the zoom range.
    private func fitView(layout: GraphLayout, viewport: CGSize) -> FitView {
        let margin: CGFloat = 22
        let box = layout.bounds
        let availW = max(40, viewport.width - margin * 2)
        let availH = max(40, viewport.height - margin * 2)
        let fitZoom = min(availW / max(box.width, 1), availH / max(box.height, 1))
        let zoom = min(max(fitZoom, 0.45), 1)
        return FitView(
            zoom: zoom,
            pan: CGSize(width: margin + (availW - box.width * zoom) / 2,
                        height: margin + (availH - box.height * zoom) / 2)
        )
    }

    /// Screen point → graph point. The content layer applies
    /// `.scaleEffect(zoom, anchor: .topLeading)` then `.offset(pan)`, so the inverse is
    /// `(p - pan) / zoom`.
    private func graphPoint(_ point: CGPoint, view: FitView) -> CGPoint {
        let z = max(view.zoom, 0.0001)
        return CGPoint(x: (point.x - view.pan.width) / z, y: (point.y - view.pan.height) / z)
    }

    private func setZoom(_ target: CGFloat, layout: GraphLayout, viewport: CGSize) {
        let current = resolved(layout: layout, viewport: viewport)
        let clamped = min(max(target, 0.45), 2.5)
        guard abs(clamped - current.zoom) > 0.0005 else { return }
        // Keep the viewport centre pinned while zooming.
        let ratio = clamped / current.zoom
        let cx = viewport.width / 2
        let cy = viewport.height / 2
        panBox.value = CGSize(width: cx - (cx - current.pan.width) * ratio,
                              height: cy - (cy - current.pan.height) * ratio)
        zoomBox.value = clamped
    }

    private func resetView() {
        zoomBox.value = nil
        panBox.value = nil
    }

    private func magnifyGesture(layout: GraphLayout, viewport: CGSize) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if magnifyBaseBox.value == nil {
                    magnifyBaseBox.value = resolved(layout: layout, viewport: viewport).zoom
                }
                guard let base = magnifyBaseBox.value else { return }
                setZoom(base * value, layout: layout, viewport: viewport)
            }
            .onEnded { _ in magnifyBaseBox.value = nil }
    }

    private func panGesture(layout: GraphLayout, viewport: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if panBaseBox.value == nil {
                    panBaseBox.value = resolved(layout: layout, viewport: viewport).pan
                }
                guard let base = panBaseBox.value else { return }
                if zoomBox.value == nil {
                    zoomBox.value = resolved(layout: layout, viewport: viewport).zoom
                }
                panBox.value = CGSize(width: base.width + value.translation.width,
                                      height: base.height + value.translation.height)
            }
            .onEnded { _ in panBaseBox.value = nil }
    }

    /// ReactFlow-style controls cluster in the canvas corner.
    private func zoomCluster(layout: GraphLayout, viewport: CGSize, view: FitView) -> some View {
        HStack(spacing: 2) {
            zoomButton("minus", help: L10n.t("graph.zoomOut")) {
                setZoom(view.zoom / 1.25, layout: layout, viewport: viewport)
            }
            Text("\(Int((view.zoom * 100).rounded()))%")
                .font(.novaMonoSmall)
                .foregroundStyle(.secondary)
                .frame(width: 38)
            zoomButton("plus", help: L10n.t("graph.zoomIn")) {
                setZoom(view.zoom * 1.25, layout: layout, viewport: viewport)
            }
        }
        .padding(3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Nova.hairline, lineWidth: 1)
        )
        .padding(10)
        .frame(width: viewport.width, height: viewport.height, alignment: .bottomTrailing)
    }

    private func zoomButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 20, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }

    // MARK: Cards

    static func icon(_ kind: NodeKind) -> String {
        switch kind {
        case .begin, .goal: return "flag.fill"
        case .intent: return "location.north.fill"
        case .fact: return "flask.fill"
        case .finding: return "ladybug.fill"
        case .hint: return "lightbulb.fill"
        case .digest: return "square.stack.3d.up.fill"
        }
    }

    private func nodeCard(_ item: PlacedNode) -> some View {
        let node = item.node
        let isSelected = selected == node.id
        let isHovered = hovered == node.id
        let tint = Nova.kindColor(node.kind)
        return VStack(alignment: .leading, spacing: 3) {
            cardHeader(node, tint: tint)
            Text(summary(node))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            cardFooter(node, tint: tint)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(width: GraphLayout.cardWidth, height: GraphLayout.cardHeight, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.92 : 0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? tint : Nova.hairline, lineWidth: isSelected ? 2 : 1)
        )
        .shadow(color: .black.opacity(isSelected ? 0.22 : 0.10),
                radius: isSelected ? 10 : isHovered ? 7 : 2, y: isHovered || isSelected ? 3 : 1)
        .scaleEffect(isHovered && !isSelected ? 1.03 : 1)
        .opacity(selected == nil || isSelected ? 1 : 0.45)
        // Gestures stay on the card itself: applied after `.position` they would be
        // hosted by a canvas-sized layer and the card would never see the click.
        .onHover { hovering in
            hoveredBox.value = hovering ? node.id : nil
        }
        .onTapGesture { selectedBox.value = node.id }
        .animation(.novaSnap, value: isHovered)
        .help(node.title.isEmpty ? node.kind.l10nName : node.title)
        .position(x: item.origin.x + GraphLayout.cardWidth / 2,
                  y: item.origin.y + GraphLayout.cardHeight / 2)
    }

    private func cardHeader(_ node: GraphNode, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: Self.icon(node.kind))
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(node.kind.l10nName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 2)
            if node.priority > 0 {
                Text("P\(node.priority)")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(Self.priorityColor(node.priority))
            }
            Text("#\(node.id)")
                .font(.system(size: 9, weight: .regular, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
    }

    private func cardFooter(_ node: GraphNode, tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(node.state.isTerminal ? Color.secondary : tint).frame(width: 4, height: 4)
            Text(node.state.l10nName)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
            Spacer(minLength: 2)
            if !node.assetIDs.isEmpty {
                Image(systemName: "cube").font(.system(size: 7, weight: .semibold)).foregroundStyle(.tertiary)
                Text("\(node.assetIDs.count)")
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    static func priorityColor(_ priority: Int) -> Color {
        if priority >= 8 { return Color(red: 0.92, green: 0.26, blue: 0.28) }
        if priority >= 5 { return Color(red: 0.96, green: 0.51, blue: 0.13) }
        return .secondary
    }

    private func summary(_ node: GraphNode) -> String {
        let raw = node.body.isEmpty ? node.title : node.body
        let collapsed = raw.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? node.kind.l10nName : collapsed
    }

    // MARK: Edges

    /// Relation colours from the original `relColor` map.
    static func relationColor(_ rel: EdgeRel) -> Color {
        switch rel {
        case .spawns: return Color(red: 0.06, green: 0.73, blue: 0.51)
        case .derivedFrom: return Color(red: 0.39, green: 0.40, blue: 0.95)
        case .yields: return Color(red: 0.96, green: 0.62, blue: 0.04)
        case .proves: return Color(red: 0.94, green: 0.27, blue: 0.27)
        case .covers: return Color(red: 0.55, green: 0.42, blue: 0.95)
        }
    }

    private func draw(edges: [GraphEdge], layout: GraphLayout, context: inout GraphicsContext, phase: CGFloat) {
        for edge in edges {
            guard let from = layout.byID[edge.src], let to = layout.byID[edge.dst] else { continue }
            let highlight = selected == edge.src || selected == edge.dst
            let dimmed = selected != nil && !highlight
            let color = Self.relationColor(edge.rel)

            // Anchors sit on the card borders with a gap for the head, so nothing is
            // painted underneath a card and the head never collides with its border.
            let start = CGPoint(x: from.origin.x + GraphLayout.cardWidth + 1, y: from.center.y)
            let end = CGPoint(x: to.origin.x - 6, y: to.center.y)
            let backward = end.x < start.x
            // Back edges bow outwards instead of cutting through the column between them.
            let lead: CGFloat = backward ? 54 : 0
            let control1 = CGPoint(x: start.x + lead + (end.x - start.x) * 0.5 * (backward ? 0 : 1), y: start.y)
            let control2 = CGPoint(x: end.x - lead - (end.x - start.x) * 0.5 * (backward ? 0 : 1), y: end.y)

            var path = Path()
            path.move(to: start)
            path.addCurve(to: end, control1: control1, control2: control2)

            let width: CGFloat = highlight ? 2.0 : 1.4
            let baseOpacity: Double = dimmed ? 0.10 : highlight ? 0.85 : 0.50
            context.stroke(path, with: .color(color.opacity(baseOpacity)),
                           style: StrokeStyle(lineWidth: width, lineCap: .round))

            // Flow: a dashed overlay whose phase advances along src → dst.
            let flowOpacity: Double = dimmed ? 0.0 : highlight ? 0.95 : 0.55
            if flowOpacity > 0 {
                let style = StrokeStyle(lineWidth: width + 0.6, lineCap: .round,
                                        dash: [3, 10], dashPhase: phase)
                context.stroke(path, with: .color(color.opacity(flowOpacity)), style: style)
            }

            // Arrow head oriented by the curve's own tangent at t = 1 (P3 − P2), not by
            // the straight chord — that mismatch is what made heads point the wrong way.
            let tangent = CGPoint(x: end.x - control2.x, y: end.y - control2.y)
            let angle = atan2(tangent.y, tangent.x)
            let head: CGFloat = highlight ? 8.5 : 7
            let tip = CGPoint(x: end.x + cos(angle) * 4.5, y: end.y + sin(angle) * 4.5)
            var arrow = Path()
            arrow.move(to: tip)
            arrow.addLine(to: CGPoint(x: tip.x - cos(angle - 0.40) * head, y: tip.y - sin(angle - 0.40) * head))
            arrow.addLine(to: CGPoint(x: tip.x - cos(angle + 0.40) * head, y: tip.y - sin(angle + 0.40) * head))
            arrow.closeSubpath()
            context.fill(arrow, with: .color(color.opacity(dimmed ? 0.12 : 0.95)))
        }
    }

    // MARK: Inspector

    private func nodeInspector(_ node: GraphNode) -> some View {
        HStack(alignment: .top, spacing: Nova.Space.l) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Nova.Space.s) {
                    Text(node.kind.l10nName).font(.novaMicro).foregroundStyle(Nova.kindColor(node.kind))
                    Text("#\(node.id)").font(.novaMonoSmall).foregroundStyle(.tertiary)
                    StatusChip(node.state.l10nName, tint: .secondary)
                }
                Text(node.title).font(.novaBody.weight(.medium))
                if !node.body.isEmpty {
                    Text(node.body).font(.novaCaption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            Button {
                selectedBox.value = nil
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
        }
        .padding(Nova.Space.m)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, Nova.Space.l)
        .padding(.bottom, Nova.Space.s)
    }
}

// MARK: - Layout
//
// Direct port of `computeLayout` from the original explorer: break back edges with an
// iterative DFS, assign longest-path layers, then run barycenter sweeps so children sit
// near their parents. Positions are normalised to a (0,0)-origin graph space; the view
// fits that box into the viewport.

struct PlacedNode {
    var node: GraphNode
    var origin: CGPoint

    var bounds: CGRect {
        CGRect(origin: origin, size: CGSize(width: GraphLayout.cardWidth, height: GraphLayout.cardHeight))
    }

    var center: CGPoint {
        CGPoint(x: origin.x + GraphLayout.cardWidth / 2, y: origin.y + GraphLayout.cardHeight / 2)
    }
}

struct GraphLayout {
    static let cardWidth: CGFloat = 232
    static let cardHeight: CGFloat = 78
    static let colGap: CGFloat = 76
    static let rowGap: CGFloat = 28

    /// Edges after rewiring (inverse back-edges dropped).
    var edges: [GraphEdge] = []
    var placed: [PlacedNode] = []
    var byID: [Int64: PlacedNode] = [:]
    var bounds: CGRect = .zero

    init(nodes: [GraphNode], edges: [GraphEdge]) {
        let ids = nodes.map(\.id)
        let idSet = Set(ids)
        let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        let valid = edges.filter { idSet.contains($0.src) && idSet.contains($0.dst) && $0.src != $0.dst }

        // yields(A→B) and derived_from(B→A) are inverse relations; drawing both makes the
        // layered layout produce an overlapping back-edge. Keep the production direction.
        let produced = Set(valid.filter { $0.rel == .yields }.map { "\($0.src)->\($0.dst)" })
        let kept = valid.filter { !($0.rel == .derivedFrom && produced.contains("\($0.dst)->\($0.src)")) }
        self.edges = kept

        // The Go original roots the graph on one origin fact; NovaCore seeds a `begin`
        // anchor plus a `goal` node and records no edge between them, so both land in
        // layer 0 and the DAG stops reading left-to-right. Link them here for LAYOUT ONLY:
        // `layoutEdges` is a local used by the ranking below — it never enters `self.edges`,
        // is never drawn, and is never persisted. Edge counts and the legend stay real.
        let hasIncoming = Set(kept.map(\.dst))
        var layoutEdges = kept
        if let begin = nodes.first(where: { $0.kind == .begin }) {
            for goal in nodes where goal.kind == .goal && !hasIncoming.contains(goal.id) {
                layoutEdges.append(GraphEdge(explorationID: goal.explorationID,
                                             src: begin.id, dst: goal.id, rel: .spawns))
            }
        }

        var out: [Int64: [Int64]] = [:]
        for edge in layoutEdges { out[edge.src, default: []].append(edge.dst) }

        // Iterative DFS marking back edges (0 = unvisited, 1 = on stack, 2 = done).
        var state: [Int64: Int] = [:]
        var back = Set<String>()
        for root in ids where state[root, default: 0] == 0 {
            var stack: [(id: Int64, next: Int)] = [(root, 0)]
            state[root] = 1
            while let top = stack.last {
                let neighbours = out[top.id] ?? []
                if top.next >= neighbours.count {
                    state[top.id] = 2
                    stack.removeLast()
                    continue
                }
                let next = neighbours[top.next]
                stack[stack.count - 1].next += 1
                let mark = state[next, default: 0]
                if mark == 1 {
                    back.insert("\(top.id)->\(next)")
                } else if mark == 0 {
                    state[next] = 1
                    stack.append((next, 0))
                }
            }
        }

        var successors: [Int64: [Int64]] = [:]
        var indegree: [Int64: Int] = Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) })
        for edge in layoutEdges where !back.contains("\(edge.src)->\(edge.dst)") {
            successors[edge.src, default: []].append(edge.dst)
            indegree[edge.dst, default: 0] += 1
        }

        var layer: [Int64: Int] = Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) })
        var queue = ids.filter { (indegree[$0] ?? 0) == 0 }
        var cursor = 0
        while cursor < queue.count {
            let current = queue[cursor]
            cursor += 1
            for next in successors[current] ?? [] {
                layer[next] = max(layer[next] ?? 0, (layer[current] ?? 0) + 1)
                indegree[next, default: 0] -= 1
                if indegree[next] == 0 { queue.append(next) }
            }
        }

        let maxLayer = layer.values.max() ?? 0
        var columns = [[Int64]](repeating: [], count: maxLayer + 1)
        for id in ids { columns[layer[id] ?? 0].append(id) }

        // Barycenter ordering against adjacent columns, four forward/backward sweeps.
        var columnOf: [Int64: Int] = [:]
        for (index, column) in columns.enumerated() {
            for id in column { columnOf[id] = index }
        }
        var neighbours: [Int64: [Int64]] = [:]
        for edge in layoutEdges {
            guard let cs = columnOf[edge.src], let cd = columnOf[edge.dst], abs(cs - cd) == 1 else { continue }
            neighbours[edge.src, default: []].append(edge.dst)
            neighbours[edge.dst, default: []].append(edge.src)
        }
        func sweep(_ direction: Int) {
            var index = direction == 1 ? 1 : columns.count - 2
            while index >= 0 && index < columns.count {
                let ref = index - direction
                var refIndex: [Int64: Int] = [:]
                for (position, id) in columns[ref].enumerated() { refIndex[id] = position }
                let scored = columns[index].enumerated().map { position, id -> (id: Int64, key: Double, position: Int) in
                    let anchors = (neighbours[id] ?? []).compactMap { refIndex[$0] }.map(Double.init)
                    let key = anchors.isEmpty ? Double(position) : anchors.reduce(0, +) / Double(anchors.count)
                    return (id, key, position)
                }
                columns[index] = scored
                    .sorted { $0.key == $1.key ? $0.position < $1.position : $0.key < $1.key }
                    .map(\.id)
                index += direction
            }
        }
        for _ in 0 ..< 4 {
            sweep(1)
            sweep(-1)
        }

        let colPitch = Self.cardWidth + Self.colGap
        let rowPitch = Self.cardHeight + Self.rowGap
        var raw: [(node: GraphNode, origin: CGPoint)] = []
        for (columnIndex, column) in columns.enumerated() {
            for (rowIndex, id) in column.enumerated() {
                guard let node = nodesByID[id] else { continue }
                let offset = (Double(rowIndex) - Double(column.count - 1) / 2) * Double(rowPitch)
                raw.append((node, CGPoint(x: Double(columnIndex) * Double(colPitch), y: offset)))
            }
        }

        // Normalise so the graph box starts at (0,0) — the edge canvas and the hit test
        // then work in plain positive coordinates.
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for item in raw {
            minX = min(minX, item.origin.x)
            minY = min(minY, item.origin.y)
            maxX = max(maxX, item.origin.x + Self.cardWidth)
            maxY = max(maxY, item.origin.y + Self.cardHeight)
        }
        guard minX <= maxX else { return }
        var placed: [PlacedNode] = []
        var byID: [Int64: PlacedNode] = [:]
        for item in raw {
            let shifted = PlacedNode(node: item.node,
                                     origin: CGPoint(x: item.origin.x - minX, y: item.origin.y - minY))
            placed.append(shifted)
            byID[item.node.id] = shifted
        }
        self.placed = placed
        self.byID = byID
        self.bounds = CGRect(x: 0, y: 0, width: maxX - minX, height: maxY - minY)
    }

    /// Card hit test in graph space; a 4pt halo keeps thin cards clickable.
    func node(at point: CGPoint) -> Int64? {
        for item in placed where item.bounds.insetBy(dx: -4, dy: -4).contains(point) {
            return item.node.id
        }
        return nil
    }
}
