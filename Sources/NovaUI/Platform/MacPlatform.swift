import SwiftUI
import AppKit
import UniformTypeIdentifiers
import NovaCore

/// macOS implementation of the platform seam. The Windows port replaces this file
/// with WinUI equivalents (clipboard API, `IFileSaveDialog`, `SHOpenFolderAndSelectItems`).
public struct MacPlatform: PlatformServices {
    public init() {}

    public func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    public func exportText(_ text: String, suggestedName: String, fileExtension: String) -> String? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(suggestedName).\(fileExtension)"
        if let type = UTType(filenameExtension: fileExtension) {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url.path
        } catch {
            return nil
        }
    }

    public func revealInFileManager(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    public func appSupportDirectory() -> URL {
        Paths.appSupport()
    }

    public func pickFile(extensions: [String]) -> String? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return nil }
        return panel.url?.path
    }
}

public func installMacPlatform() {
    PlatformRegistry.shared.services = MacPlatform()
}
