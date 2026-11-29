import SwiftUI
import AppKit
import NovaCore
import NovaUI

@main
struct ARTEXNovaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("ARTEX Nova") {
            AppShell()
                .environmentObject(model)
                .frame(minWidth: 1080, minHeight: 700)
                .tint(Nova.accent)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1320, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建任务") { model.showNewTask = true }
                    .keyboardShortcut("n", modifiers: [.command])
            }
            CommandGroup(after: .toolbar) {
                Button("全局搜索") { model.showCommandPalette = true }
                    .keyboardShortcut("k", modifiers: [.command])
                Button("聚焦搜索框") { model.focusSearch() }
                    .keyboardShortcut("f", modifiers: [.command])
                Button("刷新") { model.refresh(force: true) }
                    .keyboardShortcut("r", modifiers: [.command])
                Divider()
                Button("总览") { model.route = .dashboard }.keyboardShortcut("1", modifiers: [.command])
                Button("任务") { model.route = .tasks }.keyboardShortcut("2", modifiers: [.command])
                Button("发现") { model.route = .findings }.keyboardShortcut("3", modifiers: [.command])
                Button("资产") { model.route = .assets }.keyboardShortcut("4", modifiers: [.command])
                Button("图谱") { model.route = .graph }.keyboardShortcut("5", modifiers: [.command])
                Button("流量") { model.route = .traffic }.keyboardShortcut("6", modifiers: [.command])
                Divider()
                Button("工具") { model.route = .tools }.keyboardShortcut("7", modifiers: [.command])
                Button("日志") { model.route = .logs }.keyboardShortcut("8", modifiers: [.command])
                Button("设置") { model.route = .settings }.keyboardShortcut("9", modifiers: [.command])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        installMacPlatform()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if ProcessInfo.processInfo.arguments.contains("--screenshot") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let window = NSApp.windows.first {
                    window.setContentSize(NSSize(width: 1320, height: 860))
                    window.center()
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
