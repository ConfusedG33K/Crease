import AppKit

/// Pure AppKit entry point for a menu-bar-only utility, avoiding unused SwiftUI Scene / AppIntents bootstrap.
@main
enum CricketMenuBarApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
