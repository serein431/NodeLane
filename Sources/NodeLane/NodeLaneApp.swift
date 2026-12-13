import SwiftUI
import LaneCore

@main
struct NodeLaneApp: App {
    @NSApplicationDelegateAdaptor(LaneDelegate.self) private var delegate
    @StateObject private var dashboard = Dashboard.shared
    @AppStorage("accent") private var accent = LaneAccent.teal
    @AppStorage("theme") private var theme = LaneTheme.auto

    var body: some Scene {
        Window("NodeLane", id: "dashboard") {
            Workspace(model: dashboard)
                .frame(minWidth: 750, minHeight: 500)
                .tint(accent.color).preferredColorScheme(theme.scheme)
                .onAppear { dashboard.observe() }
        }
        .defaultSize(width: 930, height: 640)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            SupportCommands()
            CommandGroup(replacing: .newItem) {
                Button("添加应用…") { dashboard.addApps() }
                    .keyboardShortcut("n").disabled(dashboard.locked)
                Button("添加节点…") { dashboard.addNode() }
                    .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(dashboard.locked)
            }
        }
        Settings { PreferencesView() }
        MenuBarExtra("NodeLane", systemImage: dashboard.needsAttention ? "exclamationmark.triangle" : dashboard.connected ? "arrow.triangle.branch" : "power.circle") {
            QuickMenu(model: dashboard)
        }
    }
}

@MainActor
final class LaneDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let dashboard = Dashboard.shared
        guard dashboard.needsShutdown else { return .terminateNow }
        Task {
            let stopped = await dashboard.shutdown()
            sender.reply(toApplicationShouldTerminate: stopped)
        }
        return .terminateLater
    }
}

struct QuickMenu: View {
    @Environment(\.openWindow) private var openWindow
    @AppStorage("menuProfiles") private var menuProfiles = true
    @ObservedObject var model: Dashboard

    var body: some View {
        Text("NodeLane · \(model.statusTitle)")
        if model.needsApproval {
            Button("打开系统设置…") { model.openApproval() }
        } else {
            Button(model.connected ? "停止分流" : "开启分流") { model.toggle() }.disabled(!model.canToggle)
        }
        if model.hasChanges && !model.plan.activeRules.isEmpty {
            Button("应用更改") { model.apply() }.disabled(model.locked)
        }
        if menuProfiles && model.library.profiles.count > 1 {
            Divider()
            ForEach(model.library.profiles) { profile in
                Button { model.selectProfile(profile.id) } label: {
                    if profile.id == model.library.selected { Label(profile.name, systemImage: "checkmark") }
                    else { Text(profile.name) }
                }.disabled(model.locked || model.edit != nil || model.profileEdit != nil)
            }
        }
        Divider()
        Button("打开 NodeLane") {
            openWindow(id: "dashboard")
            NSApp.activate(ignoringOtherApps: true)
        }
        SettingsLink { Text("设置…") }
        Button("退出 NodeLane") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

extension Color {
    static let lane = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.19, green: 0.79, blue: 0.75, alpha: 1)
            : NSColor(srgbRed: 0.015, green: 0.46, blue: 0.48, alpha: 1)
    })
}
