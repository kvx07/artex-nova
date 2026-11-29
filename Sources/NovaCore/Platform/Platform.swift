import Foundation

// MARK: - Platform contract
//
// NovaCore must stay buildable on Windows/Linux: no AppKit, no NSSavePanel, no
// hardcoded /bin/bash. Everything the engine touches that differs per OS goes
// through these two seams. The macOS implementations live in NovaUI/Platform.

public protocol PlatformServices: Sendable {
    func copyToClipboard(_ text: String)
    /// Returns the written path, or nil when the user cancels.
    func exportText(_ text: String, suggestedName: String, fileExtension: String) -> String?
    func revealInFileManager(_ path: String)
    func appSupportDirectory() -> URL
    /// Pick an existing file (HAR import). Returns nil in headless mode.
    func pickFile(extensions: [String]) -> String?
}

/// The default is intentionally inert: headless runs (CLI, tests) never prompt.
public struct HeadlessPlatform: PlatformServices {
    public init() {}
    public func copyToClipboard(_ text: String) {}
    public func exportText(_ text: String, suggestedName: String, fileExtension: String) -> String? {
        do {
            let url = try ReportGenerator.write(text, name: suggestedName)
            return url.path
        } catch {
            return nil
        }
    }
    public func revealInFileManager(_ path: String) {}
    public func appSupportDirectory() -> URL {
        Paths.appSupport()
    }
    public func pickFile(extensions: [String]) -> String? { nil }
}

public final class PlatformRegistry: @unchecked Sendable {
    public static let shared = PlatformRegistry()
    private let lock = NSLock()
    private var stored: PlatformServices = HeadlessPlatform()

    public var services: PlatformServices {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }

    private init() {}
}

// MARK: - Shell

/// `bash -lc` on Unix, PowerShell on Windows. The engine never spells out a shell.
public struct ShellService: Sendable {
    public var executable: String
    public var prefixArguments: [String]
    public var displayName: String

    public init(executable: String, prefixArguments: [String], displayName: String) {
        self.executable = executable
        self.prefixArguments = prefixArguments
        self.displayName = displayName
    }

    public func arguments(for command: String) -> [String] {
        prefixArguments + [command]
    }

    public static var current: ShellService {
        #if os(Windows)
        // Prefer PowerShell 7 when present, fall back to Windows PowerShell.
        let pwsh = "C:\\Program Files\\PowerShell\\7\\pwsh.exe"
        let executable = FileManager.default.fileExists(atPath: pwsh) ? pwsh : "powershell.exe"
        return ShellService(
            executable: executable,
            prefixArguments: ["-NoProfile", "-NonInteractive", "-Command"],
            displayName: "PowerShell"
        )
        #elseif os(Linux)
        return ShellService(executable: "/bin/bash", prefixArguments: ["-lc"], displayName: "bash")
        #else
        return ShellService(executable: "/bin/bash", prefixArguments: ["-lc"], displayName: "bash")
        #endif
    }

    /// Command prefixes that are meaningful for this shell (used by the argv rule UI).
    public var sampleCommands: [String] {
        #if os(Windows)
        return ["curl.exe", "nmap", "nslookup", "Test-NetConnection"]
        #else
        return ["curl", "nmap", "dig", "httpx"]
        #endif
    }
}

// MARK: - Paths

public enum Paths {
    public static func appSupport() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let dir = base.appendingPathComponent("ARTEXNova", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func database() -> String {
        appSupport().appendingPathComponent("nova.sqlite").path
    }

    public static func workspaces() -> URL {
        let dir = appSupport().appendingPathComponent("workspaces", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func reports() -> URL {
        let dir = appSupport().appendingPathComponent("reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
