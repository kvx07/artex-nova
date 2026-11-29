import SwiftUI
import WebKit
import NovaCore

/// Renders Markdown through the existing HTML converter inside a WKWebView,
/// so reports and long replies get real headings, tables and code blocks.
struct MarkdownWebView: NSViewRepresentable {
    let markdown: String?          // nil = empty state
    let isEmpty: Bool

    @Environment(\.colorScheme) private var scheme

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.setValue(false, forKey: "drawsBackground")
        view.isInspectable = false
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard let markdown, !isEmpty else {
            view.loadHTMLString("<html><body></body></html>", baseURL: nil)
            return
        }
        let html = HTMLReport.embed(markdown: markdown, dark: scheme == .dark)
        view.loadHTMLString(html, baseURL: nil)
    }
}

/// Lightweight inline Markdown for chat bubbles: bold/italic/code/links plus
/// preserved line breaks. Block syntax stays as text, which reads fine in a bubble.
struct ChatText: View {
    let content: String

    private var attributed: AttributedString? {
        try? AttributedString(
            markdown: content,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )
    }

    var body: some View {
        if let attributed {
            Text(attributed)
        } else {
            Text(content)
        }
    }
}
