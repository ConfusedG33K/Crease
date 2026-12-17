import AppKit
import Observation
import SwiftUI

/// Manages the macOS menu bar `NSStatusItem` and its attached `NSPopover` scorecard.
/// Renders `MenuBarScoreView` into `statusItem.button.image` at Retina resolution so macOS
/// mirrors it across every display simultaneously, handles clicks natively, and animates smoothly.
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let store: CricketScoreStore
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var popoverHostingController: NSHostingController<PopoverContentView>?
    private struct MenuBarRenderKey: Equatable {
        let matchID: String
        let battingTeamCode: String
        let wicketsScoreText: String
        let completedOvers: Int
        let ballsInOver: Int
        let currentOverBallSignatures: [String]
        let totalDots: Int
        let sessionStatus: SessionStatus
        let isDark: Bool

        init(snapshot: MatchSnapshot, isDark: Bool) {
            self.matchID = snapshot.matchID
            self.battingTeamCode = snapshot.battingTeamCode
            self.wicketsScoreText = snapshot.wicketsScoreText
            self.completedOvers = snapshot.completedOvers
            self.ballsInOver = snapshot.ballsInOver
            self.currentOverBallSignatures = snapshot.currentOverBalls.map { "\($0.label)|\($0.kind)" }
            self.totalDots = snapshot.totalDotsInCurrentOver
            self.sessionStatus = snapshot.sessionStatus
            self.isDark = isDark
        }
    }

    private var globalClickMonitor: Any?
    private var appearanceObservation: NSKeyValueObservation?
    private var appearanceDebounceTask: Task<Void, Never>?
    private var alertAnimationTask: Task<Void, Never>?
    private var activeAlertStartDate: Date?
    private var activeAlertID: UUID?
    private var lastRenderedIsDark: Bool?
    private var lastRenderedKey: MenuBarRenderKey?
    private var lastRenderedHadAlert: Bool = false

    private static let defaultPopoverHeight: CGFloat = 486
    private static let alertDurationSeconds: Double = 4.0

    init(store: CricketScoreStore) {
        self.store = store
        self.statusItem = NSStatusBar.system.statusItem(withLength: MenuBarScoreView.fixedWidth)
        self.statusItem.autosaveName = "CreaseStatusItem"
        self.popover = NSPopover()

        super.init()

        configurePopover()
        configureStatusItem()
        observeStoreChanges()
    }

    func teardown() {
        alertAnimationTask?.cancel()
        alertAnimationTask = nil
        appearanceDebounceTask?.cancel()
        appearanceDebounceTask = nil
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        removeGlobalClickMonitor()
        popover.performClose(nil)
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    // MARK: - Configuration

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }

        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.toolTip = "Crease — Live Cricket"

        appearanceObservation = button.observe(
            \.effectiveAppearance,
            options: [.new]
        ) { [weak self] button, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let isDark = self.isDarkMenuBar(for: button)
                // Break KVO re-entrancy: AppKit re-notifies `effectiveAppearance` whenever
                // `button.image` changes even if light/dark mode did not actually flip.
                guard isDark != self.lastRenderedIsDark else { return }
                self.appearanceDebounceTask?.cancel()
                self.appearanceDebounceTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled, let self, let currentButton = self.statusItem.button else { return }
                    let currentIsDark = self.isDarkMenuBar(for: currentButton)
                    guard currentIsDark != self.lastRenderedIsDark else { return }
                    self.renderStatusItemImage(force: true)
                }
            }
        }

        renderStatusItemImage(force: true)
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let contentController = NSHostingController(
            rootView: PopoverContentView(store: store) { [weak self] measuredHeight in
                DispatchQueue.main.async {
                    self?.updatePopoverHeight(measuredHeight)
                }
            }
        )
        contentController.sizingOptions = []
        let initialSize = NSSize(
            width: PopoverContentView.popoverWidth,
            height: Self.defaultPopoverHeight
        )
        contentController.preferredContentSize = initialSize
        popover.contentViewController = contentController
        popover.contentSize = initialSize
        self.popoverHostingController = contentController
    }

    private func updatePopoverHeight(_ height: CGFloat) {
        let clampedHeight = max(ceil(height), 340)
        if abs(popover.contentSize.height - clampedHeight) > 1 {
            let newSize = NSSize(width: PopoverContentView.popoverWidth, height: clampedHeight)
            popoverHostingController?.preferredContentSize = newSize
            popover.contentSize = newSize
        }
    }

    // MARK: - Observation & Multi-Display Retina Rendering

    private func observeStoreChanges() {
        withObservationTracking {
            _ = store.pinnedSnapshot
            _ = store.activeAlert
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handleStoreChange()
                self.observeStoreChanges()
            }
        }
    }

    private func handleStoreChange() {
        if let alert = store.activeAlert {
            if activeAlertID != alert.id {
                activeAlertID = alert.id
                activeAlertStartDate = Date()
                startAlertAnimationLoop(for: alert.id)
            }
        } else {
            activeAlertID = nil
            activeAlertStartDate = nil
            alertAnimationTask?.cancel()
            alertAnimationTask = nil
            renderStatusItemImage()
        }
    }

    private func startAlertAnimationLoop(for alertID: UUID) {
        alertAnimationTask?.cancel()
        renderStatusItemImage(force: true)

        alertAnimationTask = Task { [weak self] in
            // 30fps animation loop active only during the 4-second event alert; 0% CPU when idle.
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(33))
                } catch {
                    return
                }
                guard let self, self.activeAlertID == alertID else { return }
                self.renderStatusItemImage(force: true)
            }
        }
    }

    private func renderStatusItemImage(force: Bool = false) {
        guard let button = statusItem.button else { return }

        let isDark = isDarkMenuBar(for: button)
        let snapshot = store.pinnedSnapshot
        let alert = store.activeAlert
        let renderKey = snapshot.map { MenuBarRenderKey(snapshot: $0, isDark: isDark) }

        // Skip redundant GPU/ImageRenderer work when nothing visible in the menu bar changed.
        if !force, alert == nil, !lastRenderedHadAlert,
           renderKey == lastRenderedKey,
           isDark == lastRenderedIsDark {
            return
        }

        lastRenderedIsDark = isDark
        lastRenderedKey = renderKey
        lastRenderedHadAlert = (alert != nil)

        let elapsed: Double = {
            guard let start = activeAlertStartDate, alert != nil else { return 0 }
            return max(0, Date().timeIntervalSince(start))
        }()

        let view = MenuBarScoreView(
            snapshot: snapshot,
            activeAlert: alert,
            alertElapsed: elapsed,
            alertDuration: Self.alertDurationSeconds,
            isDarkAppearance: isDark
        )

        let renderer = ImageRenderer(content: view)
        renderer.scale = max(button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0, 2.0)

        guard let cgImage = renderer.cgImage else { return }
        let image = NSImage(
            cgImage: cgImage,
            size: NSSize(width: MenuBarScoreView.fixedWidth, height: MenuBarScoreView.fixedHeight)
        )
        image.isTemplate = false
        button.image = image

        if let snapshot {
            button.toolTip = "\(snapshot.battingTeamCode) \(snapshot.wicketsScoreText) (\(snapshot.oversDisplay)) • \(snapshot.sessionStatus.displayText)"
        }
    }

    private func isDarkMenuBar(for button: NSStatusBarButton) -> Bool {
        let match = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        return match != .aqua
    }

    // MARK: - Popover Presentation

    @objc
    private func togglePopover(_ sender: AnyObject?) {
        if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        store.refreshIfStale()
        NSApplication.shared.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if let window = popover.contentViewController?.view.window {
            window.makeKey()
            window.makeFirstResponder(nil)
        }
        installGlobalClickMonitor()
    }

    private func closePopover() {
        popover.performClose(nil)
        removeGlobalClickMonitor()
    }

    func popoverDidClose(_ notification: Notification) {
        removeGlobalClickMonitor()
    }

    private func installGlobalClickMonitor() {
        removeGlobalClickMonitor()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                self?.closePopover()
            }
        }
    }

    private func removeGlobalClickMonitor() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }
}
