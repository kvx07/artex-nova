import SwiftUI
import AppKit
import NovaCore

// MARK: - Stat tile

public struct StatTile: View {
    var title: String
    var value: String
    var caption: String
    var symbol: String
    var tint: Color
    var trend: [Double]

    public init(title: String, value: String, caption: String = "", symbol: String, tint: Color = Nova.accent, trend: [Double] = []) {
        self.title = title; self.value = value; self.caption = caption
        self.symbol = symbol; self.tint = tint; self.trend = trend
    }

    public var body: some View {
        NovaCard(padding: Nova.Space.m) {
            VStack(alignment: .leading, spacing: Nova.Space.s) {
                HStack(spacing: Nova.Space.xs) {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(title)
                        .font(.novaCaption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                HStack(alignment: .firstTextBaseline, spacing: Nova.Space.xs) {
                    Text(value)
                        .font(.novaNumber)
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Spacer(minLength: 0)
                }
                if !trend.isEmpty {
                    Sparkline(values: trend, tint: tint)
                        .frame(height: 22)
                } else if !caption.isEmpty {
                    Text(caption)
                        .font(.novaCaption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                } else {
                    // Same font and line height as a real caption, so every tile matches.
                    Text(" ").font(.novaCaption).lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Sparkline (Canvas: draws 60fps without view churn)

public struct Sparkline: View {
    var values: [Double]
    var tint: Color

    public init(values: [Double], tint: Color = Nova.accent) {
        self.values = values; self.tint = tint
    }

    public var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let minValue = values.min() ?? 0
            let maxValue = values.max() ?? 1
            let span = max(maxValue - minValue, 0.0001)
            var path = Path()
            for (index, value) in values.enumerated() {
                let x = size.width * CGFloat(index) / CGFloat(values.count - 1)
                let y = size.height - (CGFloat((value - minValue) / span) * (size.height - 3)) - 1.5
                if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(path, with: .color(tint.opacity(0.85)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))

            var fill = path
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .linearGradient(
                Gradient(colors: [tint.opacity(0.22), tint.opacity(0.0)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
            ))
        }
    }
}

// MARK: - Pills and chips

public struct SeverityPill: View {
    var severity: Severity
    public init(_ severity: Severity) { self.severity = severity }

    public var body: some View {
        HStack(spacing: 4) {
            Circle().fill(Nova.severityColor(severity)).frame(width: 6, height: 6)
            Text(severity.l10nName)
                .font(.novaMicro)
                .tracking(0.3)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Nova.severityColor(severity).opacity(0.14), in: Capsule())
        .foregroundStyle(Nova.severityColor(severity))
    }
}

public struct StatusChip: View {
    var text: String
    var tint: Color
    public init(_ text: String, tint: Color = .secondary) {
        self.text = text; self.tint = tint
    }

    public var body: some View {
        Text(text)
            .font(.novaMicro)
            .tracking(0.3)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
    }
}

public struct Dot: View {
    var color: Color
    var pulsing: Bool = false
    @StateObject private var box = UIBox(false)
    private var animate: Bool { box.value }

    public init(color: Color, pulsing: Bool = false) {
        self.color = color; self.pulsing = pulsing
    }

    public var body: some View {
        ZStack {
            if pulsing {
                Circle().fill(color.opacity(0.35))
                    .frame(width: 14, height: 14)
                    .scaleEffect(animate ? 1.25 : 0.6)
                    .opacity(animate ? 0 : 1)
                    .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: animate)
            }
            Circle().fill(color).frame(width: 7, height: 7)
        }
        .frame(width: 14, height: 14)
        .onAppear { if pulsing { box.value = true } }
    }
}

// MARK: - Section header

public struct SectionHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    public init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.subtitle = subtitle; self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.novaSection)
                    .tracking(-0.1)
                if let subtitle {
                    Text(subtitle)
                        .font(.novaCaption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            trailing
        }
    }
}

public extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

// MARK: - Empty state

public struct EmptyState: View {
    var symbol: String
    var title: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?

    public init(symbol: String, title: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.symbol = symbol; self.title = title; self.message = message
        self.actionTitle = actionTitle; self.action = action
    }

    public var body: some View {
        VStack(spacing: Nova.Space.m) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Nova.accent.opacity(0.55))
                .frame(width: 64, height: 64)
                .background(Nova.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Text(title).font(.novaTitle).tracking(-0.3)
            Text(message)
                .font(.novaBody)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Nova.Space.xxl)
    }
}

// MARK: - Search field

public struct SearchField: View {
    @Binding var text: String
    var placeholder: String
    /// Increment to focus the field from a menu shortcut.
    var focusToken: Int
    @FocusState private var focused: Bool

    public init(text: Binding<String>, placeholder: String = L10n.t("ui.11"), focusToken: Int = 0) {
        self._text = text; self.placeholder = placeholder; self.focusToken = focusToken
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.novaBody)
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(focused ? Nova.accent.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .animation(.novaFade, value: focused)
        .onChange(of: focusToken) { _, _ in focused = true }
        .frame(maxWidth: 260)
    }
}

// MARK: - Toolbar icon button

public struct ToolbarIconButton: View {
    var symbol: String
    var help: String
    var tint: Color
    var action: () -> Void
    @StateObject private var box = UIBox(false)
    private var hovering: Bool { box.value }

    public init(_ symbol: String, help: String, tint: Color = .primary, action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.tint = tint; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 24)
                .background(hovering ? Color.primary.opacity(0.07) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { box.value = $0 }
        .animation(.novaFade, value: hovering)
    }
}

// MARK: - Key/value row

public struct KVRow: View {
    var key: String
    var value: String
    var mono: Bool

    public init(_ key: String, _ value: String, mono: Bool = false) {
        self.key = key; self.value = value; self.mono = mono
    }

    public var body: some View {
        HStack(alignment: .top, spacing: Nova.Space.m) {
            Text(key)
                .font(.novaCaption)
                .foregroundStyle(.secondary)
                .frame(width: 86, alignment: .leading)
            Text(value)
                .font(mono ? .novaMono : .novaBody)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Code block

public struct CodeBlock: View {
    var text: String
    var maxHeight: CGFloat
    @StateObject private var box = UIBox(false)
    private var copied: Bool { box.value }

    public init(_ text: String, maxHeight: CGFloat = 260) {
        self.text = text; self.maxHeight = maxHeight
    }

    public var body: some View {
        ScrollView {
            Text(text.isEmpty ? L10n.t("ui.12") : text)
                .font(.novaMonoSmall)
                .foregroundStyle(text.isEmpty ? .tertiary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Nova.Space.s)
        }
        .frame(maxHeight: maxHeight)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Nova.hairline, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            Button {
                PlatformRegistry.shared.services.copyToClipboard(text)
                box.value = true
                Task { try? await Task.sleep(nanoseconds: 1_200_000_000); box.value = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(5)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(L10n.t("ui.13"))
            .padding(6)
            .opacity(copied ? 1 : 0.6)
        }
    }
}

// MARK: - Coverage bar

public struct CoverageBar: View {
    var value: Double
    var tint: Color

    public init(value: Double, tint: Color = Nova.accent) {
        self.value = value; self.tint = tint
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(tint.gradient)
                    .frame(width: max(3, geo.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 5)
    }
}

// MARK: - Toast

public struct ToastView: View {
    var text: String
    var symbol: String

    public init(_ text: String, symbol: String = "checkmark.circle.fill") {
        self.text = text; self.symbol = symbol
    }

    public var body: some View {
        HStack(spacing: Nova.Space.s) {
            Image(systemName: symbol)
                .foregroundStyle(Nova.accent)
            Text(text).font(.novaBody)
        }
        .padding(.horizontal, Nova.Space.l)
        .padding(.vertical, Nova.Space.m)
        .materialPanel(.regularMaterial, corner: 12)
        .shadow(color: .black.opacity(0.18), radius: 20, y: 8)
    }
}

// MARK: - Toolbar action button with label

public struct ActionChip: View {
    var title: String
    var symbol: String
    var tint: Color
    var action: () -> Void

    public init(_ title: String, symbol: String, tint: Color = Nova.accent, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.tint = tint; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
                Text(title).font(.novaCaption)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
            .overlay(Capsule().strokeBorder(tint.opacity(0.18), lineWidth: 0.8))
        }
        .buttonStyle(.novaPress)
    }
}
