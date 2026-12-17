import AppKit
import SwiftUI

/// Primary scorecard popover toggled by clicking the menu bar status item.
struct PopoverContentView: View {
    static let popoverWidth: CGFloat = 372

    let store: CricketScoreStore
    var onHeightChange: ((CGFloat) -> Void)? = nil

    @State private var showingPreferences = false
    @State private var searchQuery = ""
    @State private var showLiveOnly = false
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showingPreferences {
                PreferencesView(store: store) {
                    withAnimation(.snappy(duration: 0.2)) {
                        showingPreferences = false
                    }
                }
            } else {
                if !store.matches.isEmpty || (store.dataMode == .live && !searchQuery.isEmpty) {
                    activeMatchesSection
                }

                if let match = store.pinnedMatch {
                    scorecardHeader(for: match)
                    Divider()

                    let snapshot = match.snapshot
                    if !snapshot.batters.isEmpty {
                        battingTable(batters: snapshot.batters)
                    }
                    if !snapshot.bowlers.isEmpty {
                        bowlingTable(bowlers: snapshot.bowlers)
                    }
                    if !snapshot.recentBalls.isEmpty {
                        recentBallsStrip(balls: snapshot.recentBalls)
                    }
                    if snapshot.batters.isEmpty && snapshot.bowlers.isEmpty && (store.isRefreshing || match.matchState == .upcoming) {
                        emptyScorecardState(for: match)
                    }
                } else {
                    emptyFeedState
                }

                if store.dataMode == .mock {
                    SimulatorControlView(store: store)
                }

                footerBar
            }
        }
        .padding(14)
        .frame(width: Self.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: store.dataMode) { _, _ in
            searchQuery = ""
            isSearchFocused = false
        }
        .onChange(of: showingPreferences) { _, isShowing in
            if isShowing {
                searchQuery = ""
                isSearchFocused = false
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            onHeightChange?(newHeight)
        }
    }

    // MARK: - Active Matches Switcher

    private var activeMatchesSection: some View {
        let displayedMatches = store.dataMode == .live
            ? store.liveMatches(matching: searchQuery, liveOnly: showLiveOnly)
            : store.matches
        let isSearching = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if store.dataMode == .live {
                    Text("MATCHES")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.5)
                        .lineLimit(1)

                    liveOnlyTogglePill

                    Spacer(minLength: 4)

                    liveSearchBar
                } else {
                    Text("MOCK TEST MATCHES")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.5)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text("Click to pin")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }

            if displayedMatches.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: isSearching ? "magnifyingglass" : "dot.radiowaves.left.and.right")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Text(emptyFilterMessage(isSearching: isSearching))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button(isSearching ? "Clear" : "Show All") {
                        withAnimation(.snappy(duration: 0.2)) {
                            if isSearching {
                                searchQuery = ""
                                isSearchFocused = false
                            } else {
                                showLiveOnly = false
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 10)
                .frame(height: 54)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(displayedMatches) { match in
                            let isPinned = match.id == store.pinnedMatchID
                            Button {
                                withAnimation(.snappy(duration: 0.25)) {
                                    store.pinMatch(id: match.id)
                                    if !searchQuery.isEmpty {
                                        searchQuery = ""
                                        isSearchFocused = false
                                    }
                                }
                            } label: {
                                MatchTabPill(match: match, isPinned: isPinned)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func emptyFilterMessage(isSearching: Bool) -> String {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if isSearching && showLiveOnly {
            return "No live matches for \"\(trimmed)\""
        } else if isSearching {
            return "No matches for \"\(trimmed)\""
        } else {
            return "No live matches right now"
        }
    }

    private var liveOnlyTogglePill: some View {
        let liveCount = store.liveMatchCount
        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                showLiveOnly.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(showLiveOnly ? Color.green : (liveCount > 0 ? Color.green.opacity(0.75) : Color.secondary.opacity(0.45)))
                    .frame(width: 5, height: 5)

                Text(liveCount > 0 ? "Live \(liveCount)" : "Live")
                    .font(.system(size: 9.5, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(showLiveOnly ? Color.green : .secondary)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(
                showLiveOnly ? Color.green.opacity(0.16) : Color.primary.opacity(0.05),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        showLiveOnly ? Color.green.opacity(0.45) : Color.primary.opacity(0.08),
                        lineWidth: 0.8
                    )
            )
        }
        .buttonStyle(.plain)
        .help(showLiveOnly ? "Showing live matches only (click to show all)" : "Filter to live matches only")
    }

    private var liveSearchBar: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(isSearchFocused ? .secondary : .tertiary)

            TextField("Search…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 10.5))
                .focused($isSearchFocused)
                .focusEffectDisabled()
                .onExitCommand {
                    searchQuery = ""
                    isSearchFocused = false
                }

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 7)
        .frame(width: 152, height: 20)
        .background(
            Color.primary.opacity(isSearchFocused ? 0.10 : 0.06),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    isSearchFocused ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                    lineWidth: 0.8
                )
        )
    }

    // MARK: - Scorecard Header

    private func scorecardHeader(for match: CricketMatch) -> some View {
        let snapshot = match.snapshot
        let isScheduledEmpty: Bool = {
            if case .scheduled = snapshot.sessionStatus, snapshot.totalBalls == 0, snapshot.runs == 0 {
                return true
            }
            return false
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                Text(match.formatBadge)
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.quaternary.opacity(0.75), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(match.seriesSubtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                SessionStatusPill(status: snapshot.sessionStatus)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if isScheduledEmpty {
                    Text(match.title)
                        .font(.system(size: 20, weight: .bold))
                } else {
                    Text(snapshot.battingTeamCode)
                        .font(.system(size: 22, weight: .bold))

                    HStack(spacing: 0) {
                        Text("\(snapshot.runs)")
                            .contentTransition(.numericText(countsDown: false))
                        if snapshot.wickets < 10 {
                            Text("/")
                            Text("\(snapshot.wickets)")
                                .contentTransition(.numericText(countsDown: false))
                        }
                    }
                    .font(.system(size: 22, weight: .bold))
                    .monospacedDigit()

                    HStack(spacing: 0) {
                        Text("(")
                        Text("\(snapshot.completedOvers)")
                            .contentTransition(.numericText(countsDown: false))
                        Text(".")
                        Text("\(snapshot.ballsInOver)")
                            .contentTransition(.numericText(countsDown: false))
                        Text(" ov)")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }

                Spacer()

                if !isScheduledEmpty && snapshot.totalBalls > 0 {
                    Text(String(format: "CRR %.2f", snapshot.currentRunRate))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .animation(.snappy(duration: 0.3), value: snapshot.runs)
            .animation(.snappy(duration: 0.3), value: snapshot.wickets)
            .animation(.snappy(duration: 0.3), value: snapshot.totalBalls)

            if snapshot.isReviewInProgress {
                HStack(spacing: 5) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 10, weight: .bold))
                    Text("DRS Review in Progress")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    LinearGradient(
                        colors: [
                            Color(red: 0.04, green: 0.60, blue: 0.94),
                            Color(red: 0.25, green: 0.22, blue: 0.86)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: Capsule()
                )
            }

            HStack(spacing: 6) {
                Text(snapshot.situationText)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(2)

                Spacer(minLength: 4)

                if let url = match.cricinfoURL {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 2) {
                            Text("Cricinfo")
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Open full scorecard on ESPNcricinfo")
                }
            }

            if !snapshot.previousInnings.isEmpty {
                HStack(spacing: 6) {
                    ForEach(snapshot.previousInnings) { inning in
                        Text("\(inning.teamCode) \(inning.scoreText)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary.opacity(0.6), in: Capsule())
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - Batting Table

    private func battingTable(batters: [BatterStat]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("BATTING")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("R").frame(width: 30, alignment: .trailing)
                Text("B").frame(width: 30, alignment: .trailing)
                Text("4s").frame(width: 24, alignment: .trailing)
                Text("6s").frame(width: 24, alignment: .trailing)
                Text("SR").frame(width: 44, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)

            ForEach(batters) { batter in
                HStack {
                    HStack(spacing: 4) {
                        Text(batter.name)
                            .font(.system(size: 12, weight: batter.isOnStrike ? .semibold : .regular))
                            .lineLimit(1)
                        if batter.isOnStrike {
                            Text("*")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.green)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text("\(batter.runs)")
                        .font(.system(size: 12, weight: .semibold))
                        .contentTransition(.numericText(countsDown: false))
                        .frame(width: 30, alignment: .trailing)
                    Text("\(batter.balls)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                    Text("\(batter.fours)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, alignment: .trailing)
                    Text("\(batter.sixes)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, alignment: .trailing)
                    Text(String(format: "%.1f", batter.strikeRate))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                .monospacedDigit()
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Bowling Table

    private func bowlingTable(bowlers: [BowlerStat]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("BOWLING")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("O").frame(width: 34, alignment: .trailing)
                Text("M").frame(width: 24, alignment: .trailing)
                Text("R").frame(width: 28, alignment: .trailing)
                Text("W").frame(width: 24, alignment: .trailing)
                Text("ECON").frame(width: 42, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)

            ForEach(bowlers) { bowler in
                HStack {
                    HStack(spacing: 4) {
                        Text(bowler.name)
                            .font(.system(size: 12, weight: bowler.isBowling ? .semibold : .regular))
                            .lineLimit(1)
                        if bowler.isBowling {
                            Circle()
                                .fill(Color.red.opacity(0.85))
                                .frame(width: 5, height: 5)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(bowler.oversDisplay)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                    Text("\(bowler.maidens)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, alignment: .trailing)
                    Text("\(bowler.runsConceded)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, alignment: .trailing)
                    Text("\(bowler.wickets)")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, alignment: .trailing)
                    Text(String(format: "%.2f", bowler.economy))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
                .monospacedDigit()
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Recent Balls

    private func recentBallsStrip(balls: [RecentBall]) -> some View {
        HStack(spacing: 6) {
            Text("RECENT")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 4) {
                ForEach(balls) { ball in
                    RecentBallChip(ball: ball)
                }
            }

            Spacer()
        }
        .padding(.top, 2)
    }

    // MARK: - Empty States

    private func emptyScorecardState(for match: CricketMatch) -> some View {
        HStack(spacing: 8) {
            if store.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                Text("Loading scorecard…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: match.matchState == .upcoming ? "calendar.badge.clock" : "sportscourt")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text(match.matchState == .upcoming ? "Match hasn't started yet." : "Detailed batting & bowling stats unavailable.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var emptyFeedState: some View {
        VStack(spacing: 10) {
            if store.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                Text("Fetching live cricket scores…")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            } else if store.dataMode == .live && store.hasHiddenAllLiveMatches {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                Text("All current matches are hidden by your category filters.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Open Preferences") {
                    withAnimation(.snappy(duration: 0.2)) {
                        showingPreferences = true
                    }
                }
                .controlSize(.small)
            } else if store.dataMode == .live && store.isPollingPausedByUser {
                Image(systemName: "pause.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                Text("Live polling is paused.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Button("Resume Polling") {
                        store.setPollingPausedByUser(false)
                    }
                    .controlSize(.small)
                    Button("Check Once") {
                        store.refreshNow()
                    }
                    .controlSize(.small)
                }
            } else {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                Text(store.lastErrorMessage ?? "No live matches available right now.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Button("Retry") {
                        store.refreshNow()
                    }
                    .controlSize(.small)
                    Button("Try Mock Mode") {
                        store.setDataMode(.mock)
                    }
                    .controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            modeTogglePill

            HStack(spacing: 4) {
                Circle()
                    .fill(statusIndicatorColor)
                    .frame(width: 6, height: 6)
                Text(statusSummaryText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .help(statusTooltipText)

            Spacer()

            if store.dataMode == .live {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        store.togglePollingPaused()
                    }
                } label: {
                    Image(systemName: store.isPollingPausedByUser ? "play.fill" : "pause.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(store.isPollingPausedByUser ? Color.green : .secondary)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .help(store.isPollingPausedByUser ? "Resume automatic score updates" : "Pause automatic score updates")

                Button {
                    store.refreshNow()
                } label: {
                    ZStack {
                        if store.isRefreshing {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .disabled(store.isRefreshing)
                .help(store.isPollingPausedByUser ? "Check scores once" : "Refresh scores now")
            }

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    showingPreferences = true
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .help("Sort & Filter Preferences")

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
        }
    }

    private var modeTogglePill: some View {
        HStack(spacing: 2) {
            ForEach(CricketScoreStore.DataMode.allCases, id: \.self) { mode in
                let isSelected = store.dataMode == mode
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        store.setDataMode(mode)
                    }
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            isSelected ? Color.primary.opacity(0.12) : Color.clear,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    private var statusIndicatorColor: Color {
        if store.dataMode == .mock {
            return .purple
        }
        if store.isPollingPausedByUser || store.isPausedForSleep {
            return .secondary
        }
        if store.lastErrorMessage != nil {
            return .red
        }
        return store.currentPollingIntervalSeconds <= 15 ? .green : .orange
    }

    private var statusSummaryText: String {
        if store.dataMode == .mock {
            return "Simulator"
        }
        if store.isRefreshing {
            return "Syncing…"
        }
        if store.isPollingPausedByUser || store.isPausedForSleep {
            return "Paused"
        }
        if store.lastErrorMessage != nil {
            return "Offline"
        }
        return store.currentPollingIntervalSeconds <= 15
            ? "Live • \(store.currentPollingIntervalSeconds)s"
            : "Idle • \(store.currentPollingIntervalSeconds)s"
    }

    private var statusTooltipText: String {
        if store.dataMode == .mock {
            return "Simulated cricket data for testing menu bar events."
        }
        if store.isPollingPausedByUser {
            return "Automatic score checks are paused (zero network activity). Click Play to resume or Refresh to check once."
        }
        return store.lastErrorMessage ?? "Adaptive polling: 15s during live play, 60s during breaks, paused while asleep."
    }
}

// MARK: - Supporting Subviews

private struct MatchTabPill: View {
    let match: CricketMatch
    let isPinned: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if match.matchState == .live && match.snapshot.sessionStatus.isLive {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5, height: 5)
                }

                Text(match.formatBadge)
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .tracking(0.3)

                Spacer(minLength: 2)

                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
            }

            Text(match.title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)

            Text(secondaryLine)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(width: 112, alignment: .leading)
        .background(
            isPinned ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isPinned ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
    }

    private var secondaryLine: String {
        if match.matchState == .upcoming {
            return match.snapshot.sessionStatus.displayText
        }
        return "\(match.snapshot.battingTeamCode) \(match.snapshot.wicketsScoreText)"
    }
}

private struct SessionStatusPill: View {
    let status: SessionStatus

    private var pillLabel: String {
        if case .matchEnded = status {
            return "Final"
        }
        return status.displayText
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(pillColor)
                .frame(width: 5.5, height: 5.5)

            Text(pillLabel)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .foregroundStyle(pillColor)
        .background(pillColor.opacity(0.14), in: Capsule())
    }

    private var pillColor: Color {
        switch status {
        case .live, .liveLimitedOvers:
            return .green
        case .rainDelay, .badLight, .scheduled:
            return .blue
        case .stumps, .tea, .lunch, .drinks, .inningsBreak:
            return .orange
        case .matchEnded:
            return .secondary
        }
    }
}

private struct RecentBallChip: View {
    let ball: RecentBall

    var body: some View {
        Text(ball.label)
            .font(.system(size: ball.label.count > 1 ? 8 : 10, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(foregroundColor)
            .frame(width: 21, height: 21)
            .background(backgroundColor, in: Circle())
    }

    private var backgroundColor: Color {
        switch ball.kind {
        case .dot:
            return Color.primary.opacity(0.08)
        case .runs, .extra:
            return Color.primary.opacity(0.14)
        case .four:
            return Color(red: 0.10, green: 0.68, blue: 0.36)
        case .six:
            return Color(red: 0.56, green: 0.28, blue: 0.88)
        case .wicket:
            return Color(red: 0.88, green: 0.18, blue: 0.22)
        case .wide:
            return Color(red: 0.86, green: 0.64, blue: 0.08)
        case .noBall:
            return Color(red: 0.88, green: 0.42, blue: 0.10)
        }
    }

    private var foregroundColor: Color {
        switch ball.kind {
        case .four, .six, .wicket, .wide, .noBall:
            return .white
        case .dot, .runs, .extra:
            return .primary
        }
    }
}

#Preview {
    PopoverContentView(store: CricketScoreStore(dataMode: .mock))
}
