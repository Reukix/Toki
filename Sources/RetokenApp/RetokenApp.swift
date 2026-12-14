import AppKit
import RetokenCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onReopenMainWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppState.migrateLegacyStorageAndDefaultsIfNeeded()
        let dockMode = DockVisibilityMode.loadFromDefaults()
        NSApp.setActivationPolicy(dockMode == .never ? .accessory : .regular)

        let rawAppearance = UserDefaults.standard.string(forKey: "toki.appearance.v1")
        let pref = rawAppearance.flatMap(AppearancePreference.init(rawValue:)) ?? .system
        let isDark: Bool
        switch pref {
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
            isDark = true
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
            isDark = false
        case .system:
            NSApp.appearance = nil
            isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        if let dockIcon = AgentIconCache.dockIconImage(isDark: isDark) {
            NSApp.applicationIconImage = dockIcon
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            onReopenMainWindow?()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

private struct MainWindowSceneRoot: View {
    let appState: AppState
    let appDelegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MainWindowView()
            .environment(appState)
            .frame(minWidth: 960, minHeight: 620)
            .onAppear {
                let state = appState
                state.registerMainWindowOpener { [openWindow] in
                    openWindow(id: "main")
                }
                appDelegate.onReopenMainWindow = { [weak state] in
                    state?.reopenMainWindow()
                }
                state.applyAppAppearance()
                state.applyDockVisibility(keepCurrentWindowVisible: false, assumeMainWindowOpen: true)
            }
    }
}

@main
struct RetokenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState = AppState()

    var body: some Scene {
        Window("Toki", id: "main") {
            MainWindowSceneRoot(appState: appState, appDelegate: appDelegate)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1340, height: 836)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("视图") {
                Button("全局命令面板 / 全文搜索") {
                    appState.isCommandPalettePresented.toggle()
                }
                .keyboardShortcut("k", modifiers: .command)
                Button(appState.isSidebarVisible ? "隐藏侧边栏" : "显示侧边栏") {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        appState.isSidebarVisible.toggle()
                    }
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
                Divider()
                Button("用量统计") { appState.selectedTab = .usage }
                    .keyboardShortcut("1", modifiers: .command)
                Button("请求记录") { appState.selectedTab = .requests }
                    .keyboardShortcut("2", modifiers: .command)
                Button("会话记录") { appState.selectedTab = .sessions }
                    .keyboardShortcut("3", modifiers: .command)
                Button("GitHub") { appState.selectedTab = .github }
                    .keyboardShortcut("4", modifiers: .command)
                Button("模型与费用") { appState.selectedTab = .models }
                    .keyboardShortcut("5", modifiers: .command)
                Button("工具（Skills / 插件 / MCP）") { appState.selectedTab = .skills }
                    .keyboardShortcut("6", modifiers: .command)
                Button("设置") { appState.selectedTab = .settings }
                    .keyboardShortcut(",", modifiers: .command)
                Divider()
                Button("刷新本地日志与 GitHub") {
                    Task { await appState.refreshActiveContext() }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarPopoverView()
                .environment(appState)
                .onAppear {
                    let state = appState
                    if appDelegate.onReopenMainWindow == nil {
                        appDelegate.onReopenMainWindow = { [weak state] in
                            state?.reopenMainWindow()
                        }
                    }
                    state.applyAppAppearance()
                }
        } label: {
            Image(nsImage: appState.menuBarImage)
        }
        .menuBarExtraStyle(.window)
    }
}
