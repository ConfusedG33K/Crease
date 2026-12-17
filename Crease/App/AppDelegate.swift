import AppKit

/// Application delegate responsible for configuring menu-bar-only execution,
/// owning the status bar controller, and starting live score polling + sleep/wake management.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let scoreStore = CricketScoreStore()
    private var statusBarController: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure the app behaves strictly as a menu bar agent with no Dock icon.
        NSApplication.shared.setActivationPolicy(.accessory)
        statusBarController = StatusBarController(store: scoreStore)
        scoreStore.startLiveServices()
    }

    func applicationWillTerminate(_ notification: Notification) {
        scoreStore.stopLiveServices()
        statusBarController?.teardown()
        statusBarController = nil
    }
}
