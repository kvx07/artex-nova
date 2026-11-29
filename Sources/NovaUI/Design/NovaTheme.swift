import SwiftUI
import AppKit
import NovaCore

// MARK: - Theme
//
// Apple HIG, translated: one accent, system semantic colors, a 4pt spacing grid,
// size-specific tracking, and materials that carry hierarchy instead of borders.

public enum Nova {
    // Spacing — 4pt grid
    public enum Space {
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
    }

    public enum Radius {
        public static let chip: CGFloat = 6
        public static let card: CGFloat = 12
        public static let panel: CGFloat = 16
        public static let sheet: CGFloat = 20
    }

    // Semantic palette (adapts to light/dark automatically)
    public static let accent = Color(red: 0.0, green: 0.48, blue: 1.0)
    public static let accentSoft = Color(red: 0.35, green: 0.62, blue: 1.0)
    public static let brandGradient = LinearGradient(
        colors: [Color(red: 0.28, green: 0.34, blue: 0.96), Color(red: 0.16, green: 0.66, blue: 0.94)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    public static let hairline = Color.primary.opacity(0.08)
    public static let hairlineStrong = Color.primary.opacity(0.14)

    public static func severityColor(_ severity: Severity) -> Color {
        switch severity {
        case .critical: return Color(red: 0.92, green: 0.26, blue: 0.28)
        case .high: return Color(red: 0.96, green: 0.51, blue: 0.13)
        case .medium: return Color(red: 0.95, green: 0.73, blue: 0.16)
        case .low: return Color(red: 0.20, green: 0.55, blue: 0.96)
        case .info: return Color.secondary
        }
    }

    public static func kindColor(_ kind: NodeKind) -> Color {
        switch kind {
        case .begin: return .secondary
        case .goal: return Color(red: 0.55, green: 0.42, blue: 0.95)
        case .intent: return accent
        case .fact: return Color(red: 0.15, green: 0.68, blue: 0.55)
        case .finding: return Color(red: 0.92, green: 0.26, blue: 0.28)
        case .hint: return Color(red: 0.95, green: 0.66, blue: 0.15)
        case .digest: return Color.secondary
        }
    }

    public static func statusColor(_ status: TaskStatus) -> Color {
        switch status {
        case .created: return .secondary
        case .running: return Color(red: 0.15, green: 0.68, blue: 0.55)
        case .paused: return Color(red: 0.95, green: 0.66, blue: 0.15)
        case .done: return accent
        case .failed: return Color(red: 0.92, green: 0.26, blue: 0.28)
        case .timeout: return Color(red: 0.6, green: 0.45, blue: 0.9)
        }
    }
}

// MARK: - Typography (size-specific tracking + leading, per Apple's UI typography guidance)

public extension Font {
    static let novaDisplay = Font.system(size: 28, weight: .bold)
    static let novaTitle = Font.system(size: 20, weight: .semibold)
    static let novaSection = Font.system(size: 15, weight: .semibold)
    static let novaHeadline = Font.system(size: 13, weight: .semibold)
    static let novaBody = Font.system(size: 13, weight: .regular)
    static let novaCallout = Font.system(size: 12, weight: .regular)
    static let novaCaption = Font.system(size: 11, weight: .medium)
    static let novaMicro = Font.system(size: 10, weight: .semibold)
    static let novaMono = Font.system(size: 11.5, weight: .regular, design: .monospaced)
    static let novaMonoSmall = Font.system(size: 10.5, weight: .regular, design: .monospaced)
    static let novaNumber = Font.system(size: 26, weight: .semibold, design: .rounded)
}

public struct DisplayText: ViewModifier {
    public func body(content: Content) -> some View {
        content
            .font(.novaDisplay)
            .tracking(-0.6)      // large text wants negative tracking
            .lineSpacing(1)
    }
}

public struct SectionLabel: ViewModifier {
    public func body(content: Content) -> some View {
        content
            .font(.novaMicro)
            .tracking(0.9)       // small caps want positive tracking
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }
}

public extension View {
    func displayText() -> some View { modifier(DisplayText()) }
    func sectionLabel() -> some View { modifier(SectionLabel()) }
}

// MARK: - Motion (springs, never fixed-duration CSS-style transitions for gesture UI)

/// Respects the system Reduce Motion setting: springs collapse to a short cross-fade
/// and offsets are dropped, so feedback remains without vestibular motion.
public enum Motion {
    public static var reduce: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public static var spring: Animation {
        reduce ? .easeOut(duration: 0.18) : .novaSpring
    }

    public static var snap: Animation {
        reduce ? .easeOut(duration: 0.14) : .novaSnap
    }

    /// Distance to travel on entrance; zero when motion is reduced.
    public static var entranceOffset: CGFloat { reduce ? 0 : 10 }
}

/// Live Reduce Motion state: republishes when the system setting changes.
public final class MotionObserver: ObservableObject {
    public static let shared = MotionObserver()
    @Published public private(set) var reduce: Bool

    private init() {
        reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NotificationCenter.default.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }
}

private struct ReduceMotionKey: EnvironmentKey {
    static let defaultValue = Motion.reduce
}

public extension EnvironmentValues {
    var reduceMotion: Bool {
        get { self[ReduceMotionKey.self] }
        set { self[ReduceMotionKey.self] = newValue }
    }
}

public extension Animation {
    /// Default UI spring: critically damped, no overshoot.
    static let novaSpring = Animation.spring(response: 0.34, dampingFraction: 0.88)
    /// Snappy, used for selection and hover.
    static let novaSnap = Animation.spring(response: 0.22, dampingFraction: 0.92)
    /// Momentum-ish, used only after a user-driven action (sheet, palette).
    static let novaMomentum = Animation.spring(response: 0.42, dampingFraction: 0.78)
    static let novaFade = Animation.easeOut(duration: 0.16)
}

// MARK: - Materials

/// Native vibrancy sidebar background (real NSVisualEffectView, not a fake blur).
public struct VibrancyBackground: NSViewRepresentable {
    public var material: NSVisualEffectView.Material = .sidebar
    public var blending: NSVisualEffectView.BlendingMode = .behindWindow
    public var emphasized: Bool = false

    public init(material: NSVisualEffectView.Material = .sidebar, blending: NSVisualEffectView.BlendingMode = .behindWindow, emphasized: Bool = false) {
        self.material = material; self.blending = blending; self.emphasized = emphasized
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = .active
        view.isEmphasized = emphasized
        return view
    }

    public func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
        view.isEmphasized = emphasized
    }
}

public struct MaterialPanel: ViewModifier {
    var corner: CGFloat = Nova.Radius.card
    var material: Material = .thinMaterial

    public func body(content: Content) -> some View {
        content
            .background(material, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
            )
    }
}

public extension View {
    func materialPanel(_ material: Material = .thinMaterial, corner: CGFloat = Nova.Radius.card) -> some View {
        modifier(MaterialPanel(corner: corner, material: material))
    }
}

// MARK: - Card

public struct NovaCard<Content: View>: View {
    var padding: CGFloat
    var content: Content

    public init(padding: CGFloat = Nova.Space.l, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: Nova.Radius.card, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Nova.Radius.card, style: .continuous)
                    .strokeBorder(Nova.hairline, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
    }
}

// MARK: - Press / hover feedback (respond on pointer-down, not on release)

public struct NovaPressStyle: ButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.novaSnap, value: configuration.isPressed)
    }
}

public extension ButtonStyle where Self == NovaPressStyle {
    static var novaPress: NovaPressStyle { NovaPressStyle() }
}

/// Staggered entrance: rises and fades in, spring-based so it can be interrupted.
public struct Entrance: ViewModifier {
    var visible: Bool
    var delay: Double
    @Environment(\.reduceMotion) private var reduceMotion

    public func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible || reduceMotion ? 0 : 10)
            .animation(reduceMotion ? .easeOut(duration: 0.18) : .novaSpring.delay(delay), value: visible)
    }
}

public extension View {
    func entrance(_ visible: Bool, delay: Double = 0) -> some View {
        modifier(Entrance(visible: visible, delay: delay))
    }
}

public struct HoverLift: ViewModifier {
    @StateObject private var box = UIBox(false)
    private var hovering: Bool { box.value }
    var lift: CGFloat = 1.0

    public func body(content: Content) -> some View {
        content
            .scaleEffect(hovering ? lift : 1)
            .shadow(color: .black.opacity(hovering ? 0.10 : 0.04), radius: hovering ? 12 : 6, y: hovering ? 4 : 2)
            .animation(.novaSnap, value: hovering)
            .onHover { box.value = $0 }
    }
}

public extension View {
    func hoverLift(_ lift: CGFloat = 1.0) -> some View { modifier(HoverLift(lift: lift)) }
}

// MARK: - Root background

public struct AppBackground: View {
    public init() {}
    public var body: some View {
        ZStack {
            VibrancyBackground(material: .windowBackground, blending: .behindWindow)
            LinearGradient(
                colors: [Nova.accent.opacity(0.05), Color.clear, Color.clear],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
        .ignoresSafeArea()
    }
}


// MARK: - Appearance

public enum Appearance {
    public static func apply(_ mode: String) {
        switch mode {
        case "light":
            NSApp.appearance = NSAppearance(named: .aqua)
        case "dark":
            NSApp.appearance = NSAppearance(named: .darkAqua)
        default:
            NSApp.appearance = nil
        }
    }
}
