import SwiftUI
import AppKit
import NovaCore

public struct ReportSheet: View {
    var preview: ReportPreview
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var copied = UIBox(false)

    public init(preview: ReportPreview) {
        self.preview = preview
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview.title).font(.novaTitle).tracking(-0.3)
                    Text(L10n.f("report.meta", preview.markdown.count))
                        .font(.novaCaption).foregroundStyle(.secondary)
                }
                Spacer()
                ActionChip(L10n.t("action.exportPDF"), symbol: "doc.richtext", tint: .secondary) {
                    model.exportPDF(markdown: preview.markdown, title: preview.title)
                }
                Button {
                    PlatformRegistry.shared.services.copyToClipboard(preview.markdown)
                    copied.value = true
                    Task { try? await Task.sleep(nanoseconds: 1_200_000_000); copied.value = false }
                } label: {
                    Label(copied.value ? L10n.t("ui.41") : L10n.t("ui.13"), systemImage: copied.value ? "checkmark" : "doc.on.doc")
                        .font(.novaCaption)
                }
                .buttonStyle(.bordered)

                Button {
                    model.saveReport()
                    dismiss()
                } label: {
                    Label(L10n.t("ui.42"), systemImage: "square.and.arrow.down").font(.novaCaption)
                }
                .buttonStyle(.borderedProminent)

                Button(L10n.t("action.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(Nova.Space.l)

            Divider().opacity(0.5)

            ScrollView {
                MarkdownWebView(markdown: preview.markdown, isEmpty: preview.markdown.isEmpty)
                    .frame(maxWidth: .infinity, minHeight: 460)
                    .font(.novaMonoSmall)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Nova.Space.l)
            }
        }
        .frame(width: 780, height: 640)
        .background(AppBackground())
    }
}
