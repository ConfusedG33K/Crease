import AppKit
import Foundation
import Observation
import ServiceManagement
import os

@Observable
final class CricketScoreStore {
    enum DataMode: String, CaseIterable, Sendable {
        case live = "Live"
        case mock = "Mock"
    }

    var dataMode: DataMode
    var matches: [CricketMatch]
    var pinnedMatchID: String
    var activeAlert: MatchEvent?

    var isRefreshing: Bool = false
    var isPausedForSleep: Bool = false
    var isPollingPausedByUser: Bool = UserDefaults.standard.bool(forKey: "crease.isPollingPausedByUser")
    var lastSyncDate: Date?
    var lastErrorMessage: String?
    var currentPollingIntervalSeconds: Int = 15
    var isLaunchAtLoginEnabled: Bool = SMAppService.mainApp.status == .enabled
    var sortPreferences: MatchSortPreferences = MatchSortPreferences.load()

    /// Duration each event alert badge stays visible in the menu bar before returning to the score.
    let alertDisplayDuration: Duration = .seconds(4)

    private let apiService = CricketAPIService()
    private let logger = Logger(subsystem: "com.crease.menubar", category: "ScoreStore")
    private static let pinnedMatchDefaultsKey = "crease.livePinnedMatchID"
    private static let pollingPausedDefaultsKey = "crease.isPollingPausedByUser"

    private var allLiveMatches: [CricketMatch] = []
    private var liveMatches: [CricketMatch] = []
    private var livePinnedMatchID: String = UserDefaults.standard.string(forKey: "crease.livePinnedMatchID") ?? ""
    private var explicitlySearchedPinID: String?
    private var mockMatches: [CricketMatch]
    private var mockPinnedMatchID: String

    private var lastSnapshots: [String: MatchSnapshot] = [:]
    private var seededDetailMatchIDs: Set<String> = []
    private var benchIndexByMatch: [String: Int] = [:]
    private var lastScorepanelFetch: Date = .distantPast

    private var alertDismissTask: Task<Void, Never>?
    private var drsResetTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?
    private var detailRefreshTask: Task<Void, Never>?
    private var livePollingActivity: NSObjectProtocol?
    private var lifecycleTasks: [Task<Void, Never>] = []
    private var servicesStarted = false

    private static let livePollingIntervalSeconds = 15
    private static let idlePollingIntervalSeconds = 60
    private static let scorepanelRefreshInterval: TimeInterval = 60

    init(
        dataMode: DataMode = .live,
        mockMatches: [CricketMatch] = MockCricketData.initialMatches()
    ) {
        let initialMockPinnedID = mockMatches.first(where: { $0.id == MockCricketData.defaultPinnedMatchID })?.id
            ?? mockMatches.first?.id
            ?? ""

        self.dataMode = dataMode
        self.mockMatches = mockMatches
        self.mockPinnedMatchID = initialMockPinnedID

        if dataMode == .mock {
            self.matches = mockMatches
            self.pinnedMatchID = initialMockPinnedID
            for match in mockMatches {
                self.lastSnapshots[match.id] = match.snapshot
            }
        } else {
            self.matches = []
            self.pinnedMatchID = ""
        }
    }

    var pinnedMatch: CricketMatch? {
        matches.first(where: { $0.id == pinnedMatchID }) ?? matches.first
    }

    var pinnedSnapshot: MatchSnapshot? {
        pinnedMatch?.snapshot
    }

    // MARK: - Lifecycle & Sleep/Wake Management

    func startLiveServices() {
        guard !servicesStarted else { return }
        servicesStarted = true

        observeWorkspacePowerEvents()

        if dataMode == .live && !isPausedForSleep && !isPollingPausedByUser {
            restartPollingLoop(immediateRefresh: true)
        }
        syncLivePollingActivity()
    }

    func stopLiveServices() {
        servicesStarted = false
        endLivePollingActivity()
        pollingTask?.cancel()
        pollingTask = nil
        detailRefreshTask?.cancel()
        detailRefreshTask = nil
        alertDismissTask?.cancel()
        alertDismissTask = nil
        drsResetTask?.cancel()
        drsResetTask = nil
        for task in lifecycleTasks {
            task.cancel()
        }
        lifecycleTasks.removeAll()
    }

    private func observeWorkspacePowerEvents() {
        let center = NSWorkspace.shared.notificationCenter
        let sleepNames: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification
        ]
        let wakeNames: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification
        ]

        for name in sleepNames {
            let task = Task { [weak self] in
                for await _ in center.notifications(named: name) {
                    guard !Task.isCancelled else { break }
                    self?.handleSystemSleep()
                }
            }
            lifecycleTasks.append(task)
        }

        for name in wakeNames {
            let task = Task { [weak self] in
                for await _ in center.notifications(named: name) {
                    guard !Task.isCancelled else { break }
                    self?.handleSystemWake()
                }
            }
            lifecycleTasks.append(task)
        }
    }

    private func handleSystemSleep() {
        guard !isPausedForSleep else { return }
        isPausedForSleep = true
        endLivePollingActivity()
        pollingTask?.cancel()
        pollingTask = nil
        detailRefreshTask?.cancel()
        detailRefreshTask = nil
        logger.debug("Paused live polling for system/display sleep.")
    }

    private func handleSystemWake() {
        guard isPausedForSleep else { return }
        isPausedForSleep = false
        logger.debug("Resuming live polling after system/display wake.")
        if dataMode == .live && !isPollingPausedByUser {
            restartPollingLoop(immediateRefresh: true)
        }
        syncLivePollingActivity()
    }

    /// Keeps macOS App Nap from throttling our 15s polling loop into multi-minute stalls
    /// ONLY while a live match is actively in play. Released immediately on sleep, user pause,
    /// Mock mode, breaks/stumps, or when no live match is pinned — and explicitly allows idle system sleep.
    private func syncLivePollingActivity() {
        let shouldHoldActivity = servicesStarted
            && dataMode == .live
            && !isPausedForSleep
            && !isPollingPausedByUser
            && pinnedMatch?.matchState == .live
            && pinnedMatch?.snapshot.sessionStatus.isLive == true

        if shouldHoldActivity {
            if livePollingActivity == nil {
                livePollingActivity = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiatedAllowingIdleSystemSleep,
                    reason: "Polling live cricket match updates"
                )
            }
        } else {
            endLivePollingActivity()
        }
    }

    private func endLivePollingActivity() {
        if let token = livePollingActivity {
            ProcessInfo.processInfo.endActivity(token)
            livePollingActivity = nil
        }
    }

    // MARK: - Mode Switching & Match Selection

    func setDataMode(_ newMode: DataMode) {
        guard newMode != dataMode else { return }

        // Save outgoing mode state.
        if dataMode == .live {
            liveMatches = matches
            livePinnedMatchID = pinnedMatchID
        } else {
            mockMatches = matches
            mockPinnedMatchID = pinnedMatchID
        }

        clearAlert()
        dataMode = newMode
        lastErrorMessage = nil

        if newMode == .live {
            matches = liveMatches
            pinnedMatchID = livePinnedMatchID
            reseedSnapshots(from: matches)
            if servicesStarted && !isPausedForSleep && !isPollingPausedByUser {
                restartPollingLoop(immediateRefresh: true)
            }
            syncLivePollingActivity()
        } else {
            endLivePollingActivity()
            pollingTask?.cancel()
            pollingTask = nil
            detailRefreshTask?.cancel()
            detailRefreshTask = nil
            isRefreshing = false
            matches = mockMatches
            pinnedMatchID = mockPinnedMatchID
            reseedSnapshots(from: matches)
        }
    }

    /// Number of currently live matches in the user's enabled categories (respecting Associate filter).
    var liveMatchCount: Int {
        guard dataMode == .live else { return 0 }
        let liveSubset = allLiveMatches.filter { $0.matchState == .live }
        return sortPreferences.apply(to: liveSubset, maxCount: liveSubset.count).count
    }

    /// Returns live matches matching an optional search query and live-only filter.
    /// When searching, queries across ALL fetched scorepanel matches (including hidden categories & Associates).
    func liveMatches(matching query: String, liveOnly: Bool = false) -> [CricketMatch] {
        guard dataMode == .live else { return matches }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            guard liveOnly else { return matches }
            let liveSubset = allLiveMatches.filter { $0.matchState == .live }
            return sortPreferences.apply(to: liveSubset, maxCount: 25)
        }

        let tokens = trimmed
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !tokens.isEmpty else {
            return liveOnly ? liveMatches(matching: "", liveOnly: true) : matches
        }

        let basePool = liveOnly
            ? allLiveMatches.filter { $0.matchState == .live }
            : allLiveMatches

        let searchPool = MatchSortPreferences(
            categoryOrder: sortPreferences.categoryOrder,
            hiddenCategories: [],
            sortMode: sortPreferences.sortMode,
            includeAssociates: true
        ).apply(to: basePool, maxCount: basePool.count)

        return searchPool.filter { match in
            let haystack = [
                match.title,
                match.seriesSubtitle,
                match.formatBadge,
                match.category.displayName,
                match.snapshot.battingTeamCode,
                match.snapshot.bowlingTeamCode,
                match.searchKeywords
            ]
            .joined(separator: " ")
            .lowercased()

            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    func pinMatch(id: String) {
        let targetMatch: CricketMatch?
        if let existing = matches.first(where: { $0.id == id }) {
            targetMatch = existing
        } else if dataMode == .live, let fromAll = allLiveMatches.first(where: { $0.id == id }) {
            matches.insert(fromAll, at: 0)
            liveMatches = matches
            explicitlySearchedPinID = id
            targetMatch = fromAll
        } else {
            targetMatch = nil
        }

        guard let targetMatch, pinnedMatchID != id else {
            return
        }

        pinnedMatchID = id
        clearAlert()
        lastSnapshots[id] = targetMatch.snapshot

        if dataMode == .live {
            livePinnedMatchID = id
            UserDefaults.standard.set(id, forKey: Self.pinnedMatchDefaultsKey)
            updatePollingInterval()
            scheduleDetailRefresh()
        } else {
            mockPinnedMatchID = id
        }
    }

    var hasHiddenAllLiveMatches: Bool {
        dataMode == .live && !allLiveMatches.isEmpty && matches.isEmpty
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            logger.error("Launch at Login update failed: \(error.localizedDescription, privacy: .public)")
        }
        isLaunchAtLoginEnabled = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Sort & Filter Preferences

    func moveCategory(at index: Int, offset: Int) {
        let target = index + offset
        guard sortPreferences.categoryOrder.indices.contains(index),
              sortPreferences.categoryOrder.indices.contains(target) else {
            return
        }
        let item = sortPreferences.categoryOrder.remove(at: index)
        sortPreferences.categoryOrder.insert(item, at: target)
        sortPreferences.save()
        reapplySortPreferences()
    }

    func toggleCategoryVisibility(_ category: MatchCategory) {
        if sortPreferences.hiddenCategories.contains(category) {
            sortPreferences.hiddenCategories.remove(category)
        } else {
            sortPreferences.hiddenCategories.insert(category)
        }
        sortPreferences.save()
        reapplySortPreferences()
    }

    func setSortMode(_ mode: MatchSortMode) {
        guard sortPreferences.sortMode != mode else { return }
        sortPreferences.sortMode = mode
        sortPreferences.save()
        reapplySortPreferences()
    }

    func setIncludeAssociates(_ include: Bool) {
        guard sortPreferences.includeAssociates != include else { return }
        sortPreferences.includeAssociates = include
        sortPreferences.save()
        reapplySortPreferences()
    }

    func resetSortPreferences() {
        sortPreferences = .default
        sortPreferences.save()
        reapplySortPreferences()
    }

    private func reapplySortPreferences() {
        explicitlySearchedPinID = nil
        guard dataMode == .live, !allLiveMatches.isEmpty else { return }
        let sorted = sortPreferences.apply(to: allLiveMatches)
        matches = sorted
        liveMatches = sorted

        if pinnedMatchID.isEmpty || !sorted.contains(where: { $0.id == pinnedMatchID }) {
            let previousID = pinnedMatchID
            if !livePinnedMatchID.isEmpty, sorted.contains(where: { $0.id == livePinnedMatchID }) {
                pinnedMatchID = livePinnedMatchID
            } else {
                pinnedMatchID = sorted.first?.id ?? ""
                livePinnedMatchID = pinnedMatchID
            }
            if let active = sorted.first(where: { $0.id == pinnedMatchID }) {
                lastSnapshots[active.id] = active.snapshot
            }
            if pinnedMatchID != previousID, !pinnedMatchID.isEmpty {
                updatePollingInterval()
                scheduleDetailRefresh()
            }
        }
    }

    func togglePollingPaused() {
        setPollingPausedByUser(!isPollingPausedByUser)
    }

    func setPollingPausedByUser(_ paused: Bool) {
        guard isPollingPausedByUser != paused else { return }
        isPollingPausedByUser = paused
        UserDefaults.standard.set(paused, forKey: Self.pollingPausedDefaultsKey)

        if paused {
            endLivePollingActivity()
            pollingTask?.cancel()
            pollingTask = nil
            detailRefreshTask?.cancel()
            detailRefreshTask = nil
            isRefreshing = false
            lastErrorMessage = nil
            logger.info("Live polling paused by user.")
        } else {
            logger.info("Live polling resumed by user.")
            if servicesStarted && dataMode == .live && !isPausedForSleep {
                lastScorepanelFetch = .distantPast
                restartPollingLoop(immediateRefresh: true)
            }
            syncLivePollingActivity()
        }
    }

    func refreshNow() {
        guard dataMode == .live else { return }
        lastScorepanelFetch = .distantPast
        if isPollingPausedByUser {
            // One-shot manual check without restarting background auto-polling.
            detailRefreshTask?.cancel()
            detailRefreshTask = Task { [weak self] in
                await self?.performPollCycle(forceScorepanel: true)
            }
            return
        }
        restartPollingLoop(immediateRefresh: true)
    }

    /// Triggers a lightweight detail refresh when opening the popover if the last sync is stale.
    func refreshIfStale() {
        guard dataMode == .live, !isPausedForSleep, !isPollingPausedByUser, !isRefreshing else { return }
        guard pinnedMatch != nil else { return }
        if let lastSyncDate, Date().timeIntervalSince(lastSyncDate) < 12 {
            return
        }
        scheduleDetailRefresh()
    }

    private func scheduleDetailRefresh() {
        detailRefreshTask?.cancel()
        detailRefreshTask = Task { [weak self] in
            await self?.refreshPinnedMatchDetail()
        }
    }

    // MARK: - Live Adaptive Polling

    private func restartPollingLoop(immediateRefresh: Bool) {
        pollingTask?.cancel()
        detailRefreshTask?.cancel()
        detailRefreshTask = nil
        guard !isPollingPausedByUser else {
            endLivePollingActivity()
            return
        }
        pollingTask = Task { [weak self] in
            guard let self else { return }
            if immediateRefresh {
                await self.performPollCycle(forceScorepanel: true)
            }
            while !Task.isCancelled {
                let interval = self.computePollingInterval()
                self.currentPollingIntervalSeconds = interval
                self.syncLivePollingActivity()
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    return
                }
                guard !Task.isCancelled,
                      self.dataMode == .live,
                      !self.isPausedForSleep,
                      !self.isPollingPausedByUser else {
                    return
                }
                await self.performPollCycle(forceScorepanel: false)
            }
        }
    }

    private func computePollingInterval() -> Int {
        guard let match = pinnedMatch else {
            return Self.idlePollingIntervalSeconds
        }
        if match.matchState == .live && match.snapshot.sessionStatus.isLive {
            return Self.livePollingIntervalSeconds
        }
        return Self.idlePollingIntervalSeconds
    }

    private func updatePollingInterval() {
        currentPollingIntervalSeconds = computePollingInterval()
        syncLivePollingActivity()
    }

    private func performPollCycle(forceScorepanel: Bool) async {
        guard dataMode == .live, !isPausedForSleep else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let now = Date()
        let shouldFetchScorepanel = forceScorepanel
            || matches.isEmpty
            || now.timeIntervalSince(lastScorepanelFetch) >= Self.scorepanelRefreshInterval

        var scorepanelError: Error?

        if shouldFetchScorepanel {
            do {
                let fetched = try await apiService.fetchScorepanelMatches()
                guard dataMode == .live else { return }
                mergeScorepanelMatches(fetched)
                lastScorepanelFetch = Date()
            } catch is CancellationError {
                return
            } catch {
                scorepanelError = error
                logger.error("Scorepanel fetch error: \(String(describing: error), privacy: .public)")
            }
        }

        // Always fetch the pinned match's live summary even if the periodic scorepanel call failed.
        if let currentPinned = pinnedMatch {
            do {
                let detailed = try await apiService.fetchMatchDetail(for: currentPinned)
                guard dataMode == .live else { return }
                applyLiveMatchDetail(detailed)
                lastSyncDate = Date()
                lastErrorMessage = nil
                updatePollingInterval()
                if let pinned = pinnedMatch {
                    logger.info("Live sync OK: \(self.matches.count) matches • pinned \(pinned.title, privacy: .public) (\(pinned.snapshot.compactMenuBarScore, privacy: .public)) • next poll \(self.currentPollingIntervalSeconds)s")
                }
            } catch is CancellationError {
                return
            } catch {
                guard dataMode == .live else { return }
                lastErrorMessage = error.localizedDescription
                logger.error("Live poll error: \(String(describing: error), privacy: .public)")
            }
        } else if let scorepanelError {
            guard dataMode == .live else { return }
            lastErrorMessage = scorepanelError.localizedDescription
        } else {
            lastSyncDate = Date()
            lastErrorMessage = nil
            updatePollingInterval()
        }
    }

    private func refreshPinnedMatchDetail() async {
        guard dataMode == .live, let currentPinned = pinnedMatch else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let detailed = try await apiService.fetchMatchDetail(for: currentPinned)
            guard dataMode == .live else { return }
            applyLiveMatchDetail(detailed)
            lastSyncDate = Date()
            lastErrorMessage = nil
            updatePollingInterval()
        } catch is CancellationError {
            return
        } catch {
            guard dataMode == .live else { return }
            lastErrorMessage = error.localizedDescription
            logger.error("Pinned detail refresh error: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func mergeScorepanelMatches(_ fetched: [CricketMatch]) {
        let existingByID = Dictionary(uniqueKeysWithValues: allLiveMatches.map { ($0.id, $0) })
        var mergedAll: [CricketMatch] = []

        for var incoming in fetched {
            if let existing = existingByID[incoming.id] {
                // Preserve enriched detail fields until the summary fetch updates them.
                incoming.snapshot.batters = existing.snapshot.batters
                incoming.snapshot.bowlers = existing.snapshot.bowlers
                incoming.snapshot.recentBalls = existing.snapshot.recentBalls
                incoming.snapshot.currentOverBalls = existing.snapshot.currentOverBalls
                incoming.snapshot.isReviewInProgress = existing.snapshot.isReviewInProgress
            } else {
                lastSnapshots[incoming.id] = incoming.snapshot
            }
            mergedAll.append(incoming)
        }

        allLiveMatches = mergedAll
        var sorted = sortPreferences.apply(to: mergedAll)
        if let searchedID = explicitlySearchedPinID,
           searchedID == livePinnedMatchID,
           !sorted.contains(where: { $0.id == searchedID }),
           let matched = mergedAll.first(where: { $0.id == searchedID }) {
            sorted.insert(matched, at: 0)
        }
        matches = sorted
        liveMatches = sorted

        if pinnedMatchID.isEmpty || !sorted.contains(where: { $0.id == pinnedMatchID }) {
            if !livePinnedMatchID.isEmpty, sorted.contains(where: { $0.id == livePinnedMatchID }) {
                pinnedMatchID = livePinnedMatchID
            } else {
                pinnedMatchID = sorted.first?.id ?? ""
                livePinnedMatchID = pinnedMatchID
            }
            if let active = sorted.first(where: { $0.id == pinnedMatchID }) {
                lastSnapshots[active.id] = active.snapshot
            }
        }
    }

    private func applyLiveMatchDetail(_ detailed: CricketMatch) {
        if let allIndex = allLiveMatches.firstIndex(where: { $0.id == detailed.id }) {
            allLiveMatches[allIndex].matchState = detailed.matchState
            allLiveMatches[allIndex].snapshot = detailed.snapshot
        }

        guard let index = matches.firstIndex(where: { $0.id == detailed.id }) else {
            return
        }

        matches[index].matchState = detailed.matchState
        liveMatches = matches

        if !seededDetailMatchIDs.contains(detailed.id) {
            // Seed baseline on first detailed fetch so initial hydration doesn't fire phantom alerts.
            seededDetailMatchIDs.insert(detailed.id)
            matches[index].snapshot = detailed.snapshot
            lastSnapshots[detailed.id] = detailed.snapshot
            liveMatches = matches
            return
        }

        applySnapshot(detailed.snapshot)
        liveMatches = matches
    }

    private func reseedSnapshots(from list: [CricketMatch]) {
        lastSnapshots.removeAll()
        for match in list {
            lastSnapshots[match.id] = match.snapshot
        }
    }

    // MARK: - Canonical Snapshot Diffing & Alerts

    /// Applies an updated match snapshot through the canonical state-diff pipeline.
    /// Both the Mock Event Simulator and live API polling funnel through this method.
    func applySnapshot(_ newSnapshot: MatchSnapshot) {
        guard let index = matches.firstIndex(where: { $0.id == newSnapshot.matchID }) else {
            return
        }

        let previous = lastSnapshots[newSnapshot.matchID] ?? matches[index].snapshot
        matches[index].snapshot = newSnapshot
        lastSnapshots[newSnapshot.matchID] = newSnapshot

        if newSnapshot.matchID == pinnedMatchID,
           let event = newSnapshot.detectEvent(from: previous) {
            triggerAlert(event)
        }
    }

    func triggerAlert(_ event: MatchEvent) {
        alertDismissTask?.cancel()
        activeAlert = event

        let eventID = event.id
        let duration = alertDisplayDuration
        alertDismissTask = Task { [weak self] in
            do {
                try await Task.sleep(for: duration)
            } catch {
                return
            }
            guard let self, self.activeAlert?.id == eventID else { return }
            self.activeAlert = nil
        }
    }

    func clearAlert() {
        alertDismissTask?.cancel()
        alertDismissTask = nil
        activeAlert = nil
    }

    // MARK: - Mock Event Simulator

    func simulateSingleRun() {
        guard var snapshot = pinnedSnapshot, snapshot.wickets < 10 else { return }
        ensureLivePlay(&snapshot)
        snapshot.isReviewInProgress = false

        snapshot.runs += 1
        snapshot.advanceBall()

        if let strikerIndex = activeStrikerIndex(in: snapshot) {
            snapshot.batters[strikerIndex].runs += 1
            snapshot.batters[strikerIndex].balls += 1
            rotateStrike(in: &snapshot, overCompleted: snapshot.ballsInOver == 0, oddRuns: true)
        }

        recordBowlerBall(in: &snapshot, runs: 1)
        appendRecentBall(in: &snapshot, ball: RecentBall(label: "1", kind: .runs))
        updateLeadOrTrailText(in: &snapshot)
        snapshot.lastUpdated = Date()

        applySnapshot(snapshot)
    }

    func simulateFour() {
        guard var snapshot = pinnedSnapshot, snapshot.wickets < 10 else { return }
        ensureLivePlay(&snapshot)
        snapshot.isReviewInProgress = false

        snapshot.runs += 4
        snapshot.advanceBall()

        if let strikerIndex = activeStrikerIndex(in: snapshot) {
            snapshot.batters[strikerIndex].runs += 4
            snapshot.batters[strikerIndex].balls += 1
            snapshot.batters[strikerIndex].fours += 1
            rotateStrike(in: &snapshot, overCompleted: snapshot.ballsInOver == 0, oddRuns: false)
        }

        recordBowlerBall(in: &snapshot, runs: 4)
        appendRecentBall(in: &snapshot, ball: RecentBall(label: "4", kind: .four))
        updateLeadOrTrailText(in: &snapshot)
        snapshot.lastUpdated = Date()

        applySnapshot(snapshot)
    }

    func simulateSix() {
        guard var snapshot = pinnedSnapshot, snapshot.wickets < 10 else { return }
        ensureLivePlay(&snapshot)
        snapshot.isReviewInProgress = false

        snapshot.runs += 6
        snapshot.advanceBall()

        if let strikerIndex = activeStrikerIndex(in: snapshot) {
            snapshot.batters[strikerIndex].runs += 6
            snapshot.batters[strikerIndex].balls += 1
            snapshot.batters[strikerIndex].sixes += 1
            rotateStrike(in: &snapshot, overCompleted: snapshot.ballsInOver == 0, oddRuns: false)
        }

        recordBowlerBall(in: &snapshot, runs: 6)
        appendRecentBall(in: &snapshot, ball: RecentBall(label: "6", kind: .six))
        updateLeadOrTrailText(in: &snapshot)
        snapshot.lastUpdated = Date()

        applySnapshot(snapshot)
    }

    func simulateWicket() {
        guard var snapshot = pinnedSnapshot, snapshot.wickets < 10 else { return }
        ensureLivePlay(&snapshot)
        snapshot.isReviewInProgress = false

        snapshot.wickets += 1
        snapshot.advanceBall()

        if let strikerIndex = activeStrikerIndex(in: snapshot) {
            if snapshot.wickets < 10 {
                let nextBatter = nextBenchBatter(for: snapshot)
                snapshot.batters[strikerIndex] = nextBatter
            } else {
                snapshot.batters.remove(at: strikerIndex)
                snapshot.sessionStatus = .inningsBreak(day: snapshot.sessionStatus.dayNumber)
            }
        }

        recordBowlerBall(in: &snapshot, runs: 0, isWicket: true)
        appendRecentBall(in: &snapshot, ball: RecentBall(label: "W", kind: .wicket))
        updateLeadOrTrailText(in: &snapshot)
        snapshot.lastUpdated = Date()

        applySnapshot(snapshot)
    }

    /// Advances the current striker cleanly to their next major century milestone (100*, 150*, or 200*)
    /// so the real `MatchSnapshot.detectEvent(from:)` diff triggers the milestone badge.
    func simulateCentury() {
        guard var snapshot = pinnedSnapshot, snapshot.wickets < 10 else { return }
        ensureLivePlay(&snapshot)
        snapshot.isReviewInProgress = false

        guard let strikerIndex = activeStrikerIndex(in: snapshot) else { return }
        let currentRuns = snapshot.batters[strikerIndex].runs
        let targetMilestone: Int
        if currentRuns < 100 {
            targetMilestone = 100
        } else if currentRuns < 150 {
            targetMilestone = 150
        } else {
            targetMilestone = 200
        }

        let delta = max(targetMilestone - currentRuns, 1)
        snapshot.runs += delta
        snapshot.advanceBall()

        snapshot.batters[strikerIndex].runs += delta
        snapshot.batters[strikerIndex].balls += max(1, delta / 2)
        if delta >= 4 {
            snapshot.batters[strikerIndex].fours += 1
        }

        recordBowlerBall(in: &snapshot, runs: delta)
        let ballLabel = delta >= 4 ? "4" : "\(delta)"
        let ballKind: RecentBall.Kind = delta >= 4 ? .four : .runs
        appendRecentBall(in: &snapshot, ball: RecentBall(label: ballLabel, kind: ballKind))
        updateLeadOrTrailText(in: &snapshot)
        snapshot.lastUpdated = Date()

        applySnapshot(snapshot)
    }

    func simulateDRS() {
        guard var snapshot = pinnedSnapshot, snapshot.wickets < 10 else { return }
        ensureLivePlay(&snapshot)

        // Ensure previous baseline has `isReviewInProgress = false` so repeated DRS tests trigger cleanly.
        if var prev = lastSnapshots[snapshot.matchID], prev.isReviewInProgress {
            prev.isReviewInProgress = false
            lastSnapshots[snapshot.matchID] = prev
        }

        snapshot.isReviewInProgress = true
        snapshot.lastUpdated = Date()
        applySnapshot(snapshot)

        let matchID = snapshot.matchID
        drsResetTask?.cancel()
        drsResetTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(4.2))
            } catch {
                return
            }
            guard let self,
                  self.dataMode == .mock,
                  let idx = self.matches.firstIndex(where: { $0.id == matchID }) else {
                return
            }
            self.matches[idx].snapshot.isReviewInProgress = false
            self.lastSnapshots[matchID]?.isReviewInProgress = false
        }
    }

    func simulateWide() {
        guard var snapshot = pinnedSnapshot, snapshot.wickets < 10 else { return }
        ensureLivePlay(&snapshot)
        snapshot.isReviewInProgress = false

        snapshot.runs += 1
        recordBowlerIllegalDelivery(in: &snapshot, runs: 1)
        appendRecentBall(in: &snapshot, ball: RecentBall(label: "Wd", kind: .wide))
        updateLeadOrTrailText(in: &snapshot)
        snapshot.lastUpdated = Date()

        applySnapshot(snapshot)
    }

    func simulateNoBall() {
        guard var snapshot = pinnedSnapshot, snapshot.wickets < 10 else { return }
        ensureLivePlay(&snapshot)
        snapshot.isReviewInProgress = false

        snapshot.runs += 1
        if let strikerIndex = activeStrikerIndex(in: snapshot) {
            snapshot.batters[strikerIndex].balls += 1
        }
        recordBowlerIllegalDelivery(in: &snapshot, runs: 1)
        appendRecentBall(in: &snapshot, ball: RecentBall(label: "Nb", kind: .noBall))
        updateLeadOrTrailText(in: &snapshot)
        snapshot.lastUpdated = Date()

        applySnapshot(snapshot)
    }

    func simulateStumps() {
        guard var snapshot = pinnedSnapshot else { return }
        snapshot.isReviewInProgress = false
        let day = snapshot.sessionStatus.dayNumber

        if snapshot.sessionStatus.isStumps {
            snapshot.sessionStatus = .live(day: day, session: 2)
            updateLeadOrTrailText(in: &snapshot)
        } else {
            snapshot.sessionStatus = .stumps(day: day)
            snapshot.situationText = "Stumps on Day \(day) • \(snapshot.battingTeamCode) \(snapshot.wicketsScoreText)"
        }

        snapshot.lastUpdated = Date()
        applySnapshot(snapshot)
    }

    func resetMockData() {
        clearAlert()
        drsResetTask?.cancel()
        let fresh = MockCricketData.initialMatches()
        mockMatches = fresh
        if dataMode == .mock {
            matches = fresh
            benchIndexByMatch.removeAll()
            reseedSnapshots(from: fresh)
            if !matches.contains(where: { $0.id == pinnedMatchID }) {
                pinnedMatchID = fresh.first?.id ?? ""
                mockPinnedMatchID = pinnedMatchID
            }
        }
    }

    // MARK: - Private Helpers

    private func ensureLivePlay(_ snapshot: inout MatchSnapshot) {
        if !snapshot.sessionStatus.isLive {
            snapshot.sessionStatus = .live(day: snapshot.sessionStatus.dayNumber, session: 2)
        }
    }

    private func activeStrikerIndex(in snapshot: MatchSnapshot) -> Int? {
        snapshot.batters.firstIndex(where: \.isOnStrike) ?? (snapshot.batters.isEmpty ? nil : 0)
    }

    private func rotateStrike(in snapshot: inout MatchSnapshot, overCompleted: Bool, oddRuns: Bool) {
        guard snapshot.batters.count == 2 else { return }
        let shouldSwap = oddRuns != overCompleted
        guard shouldSwap else { return }
        snapshot.batters[0].isOnStrike.toggle()
        snapshot.batters[1].isOnStrike.toggle()
    }

    private func recordBowlerBall(in snapshot: inout MatchSnapshot, runs: Int, isWicket: Bool = false) {
        guard !snapshot.bowlers.isEmpty else { return }
        let index = snapshot.bowlers.firstIndex(where: \.isBowling) ?? 0
        snapshot.bowlers[index].recordBall(runs: runs, isWicket: isWicket)

        // Swap active bowler at the end of an over.
        if snapshot.ballsInOver == 0 && snapshot.bowlers.count >= 2 {
            snapshot.bowlers[index].isBowling = false
            let nextIndex = (index + 1) % snapshot.bowlers.count
            snapshot.bowlers[nextIndex].isBowling = true
        }
    }

    private func recordBowlerIllegalDelivery(in snapshot: inout MatchSnapshot, runs: Int) {
        guard !snapshot.bowlers.isEmpty else { return }
        let index = snapshot.bowlers.firstIndex(where: \.isBowling) ?? 0
        snapshot.bowlers[index].recordIllegalDelivery(runs: runs)
    }

    private func appendRecentBall(in snapshot: inout MatchSnapshot, ball: RecentBall) {
        snapshot.recentBalls.append(ball)
        if snapshot.recentBalls.count > 8 {
            snapshot.recentBalls.removeFirst(snapshot.recentBalls.count - 8)
        }

        if ball.countsAsLegalDelivery && snapshot.ballsInOver == 0 {
            snapshot.currentOverBalls = []
        } else {
            snapshot.currentOverBalls.append(ball)
        }
    }

    private func nextBenchBatter(for snapshot: MatchSnapshot) -> BatterStat {
        let pool = MockCricketData.benchBattersByTeam[snapshot.battingTeamCode] ?? []
        let nextIdx = benchIndexByMatch[snapshot.matchID, default: 0]
        benchIndexByMatch[snapshot.matchID] = nextIdx + 1

        if nextIdx < pool.count {
            let entry = pool[nextIdx]
            return BatterStat(
                id: entry.id,
                name: entry.name,
                shortName: entry.shortName,
                runs: 0,
                balls: 0,
                fours: 0,
                sixes: 0,
                isOnStrike: true
            )
        }

        let number = snapshot.wickets + 2
        return BatterStat(
            id: "\(snapshot.matchID)-batter-\(number)",
            name: "Batter #\(number)",
            shortName: "No.\(number)",
            runs: 0,
            balls: 0,
            fours: 0,
            sixes: 0,
            isOnStrike: true
        )
    }

    private func updateLeadOrTrailText(in snapshot: inout MatchSnapshot) {
        guard snapshot.matchID == "ind-aus-3rd-test" else { return }
        let target = 312
        let diff = snapshot.runs - target
        if diff < 0 {
            snapshot.situationText = "IND trail by \(-diff) runs"
        } else if diff == 0 {
            snapshot.situationText = "Scores level"
        } else {
            snapshot.situationText = "IND lead by \(diff) runs"
        }
    }
}
