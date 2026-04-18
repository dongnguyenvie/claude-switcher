import SwiftUI
import AppKit

@main
struct ClaudeSwitcherApp: App {
    @StateObject private var manager = AccountManager()
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        WindowGroup("Claude Switcher") {
            MainWindowView()
                .environmentObject(manager)
                .frame(minWidth: 640, minHeight: 420)
        }
        .windowResizability(.contentMinSize)

        MenuBarExtra("Claude Switcher", systemImage: "person.crop.circle.badge.checkmark") {
            MenuBarContent()
                .environmentObject(manager)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }
}
