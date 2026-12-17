import Foundation

enum MatchState: Equatable, Sendable {
    case live
    case upcoming
    case completed
}

/// Represents the current session or play state of a cricket match.
enum SessionStatus: Equatable, Sendable {
    case live(day: Int, session: Int)
    case liveLimitedOvers
    case drinks(day: Int)
    case lunch(day: Int)
    case tea(day: Int)
    case stumps(day: Int)
    case rainDelay(day: Int)
    case badLight(day: Int)
    case inningsBreak(day: Int)
    case scheduled(startText: String)
    case matchEnded(result: String)

    var dayNumber: Int {
        switch self {
        case .live(let day, _),
             .drinks(let day),
             .lunch(let day),
             .tea(let day),
             .stumps(let day),
             .rainDelay(let day),
             .badLight(let day),
             .inningsBreak(let day):
            return day
        case .liveLimitedOvers, .scheduled:
            return 1
        case .matchEnded:
            return 5
        }
    }

    var displayText: String {
        switch self {
        case .live(let day, let session):
            return "Day \(day) • Session \(session)"
        case .liveLimitedOvers:
            return "Live"
        case .drinks(let day):
            return day > 0 ? "Day \(day) • Drinks" : "Drinks"
        case .lunch(let day):
            return day > 0 ? "Day \(day) • Lunch" : "Lunch"
        case .tea(let day):
            return day > 0 ? "Day \(day) • Tea" : "Tea"
        case .stumps(let day):
            return day > 0 ? "Day \(day) • Stumps" : "Stumps"
        case .rainDelay(let day):
            return day > 0 ? "Day \(day) • Rain Delay" : "Rain Delay"
        case .badLight(let day):
            return day > 0 ? "Day \(day) • Bad Light" : "Bad Light"
        case .inningsBreak(let day):
            return day > 0 ? "Day \(day) • Innings Break" : "Innings Break"
        case .scheduled(let startText):
            return startText.isEmpty ? "Scheduled" : startText
        case .matchEnded(let result):
            return result.isEmpty ? "Final" : result
        }
    }

    var shortBadge: String {
        switch self {
        case .live, .liveLimitedOvers:
            return "LIVE"
        case .drinks:
            return "DRINKS"
        case .lunch:
            return "LUNCH"
        case .tea:
            return "TEA"
        case .stumps:
            return "STUMPS"
        case .rainDelay:
            return "RAIN"
        case .badLight:
            return "LIGHT"
        case .inningsBreak:
            return "BREAK"
        case .scheduled:
            return "SOON"
        case .matchEnded:
            return "FINAL"
        }
    }

    var isLive: Bool {
        switch self {
        case .live, .liveLimitedOvers:
            return true
        default:
            return false
        }
    }

    var isStumps: Bool {
        if case .stumps = self {
            return true
        }
        return false
    }
}

struct BatterStat: Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var shortName: String
    var runs: Int
    var balls: Int
    var fours: Int
    var sixes: Int
    var isOnStrike: Bool

    var strikeRate: Double {
        guard balls > 0 else { return 0 }
        return (Double(runs) / Double(balls)) * 100.0
    }
}

struct BowlerStat: Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var overs: Int
    var ballsInCurrentOver: Int
    var maidens: Int
    var runsConceded: Int
    var wickets: Int
    var isBowling: Bool

    var oversDisplay: String {
        "\(overs).\(ballsInCurrentOver)"
    }

    var totalBalls: Int {
        overs * 6 + ballsInCurrentOver
    }

    var economy: Double {
        guard totalBalls > 0 else { return 0 }
        return Double(runsConceded) / (Double(totalBalls) / 6.0)
    }

    mutating func recordBall(runs: Int, isWicket: Bool = false) {
        runsConceded += runs
        if isWicket {
            wickets += 1
        }
        ballsInCurrentOver += 1
        if ballsInCurrentOver >= 6 {
            overs += 1
            ballsInCurrentOver = 0
        }
    }

    mutating func recordIllegalDelivery(runs: Int) {
        runsConceded += runs
    }
}

struct RecentBall: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case dot
        case runs
        case four
        case six
        case wicket
        case wide
        case noBall
        case extra
    }

    let id: UUID
    let label: String
    let kind: Kind
    let countsAsLegalDelivery: Bool

    init(
        id: UUID = UUID(),
        label: String,
        kind: Kind,
        countsAsLegalDelivery: Bool? = nil
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        if let countsAsLegalDelivery {
            self.countsAsLegalDelivery = countsAsLegalDelivery
        } else {
            switch kind {
            case .wide, .noBall:
                self.countsAsLegalDelivery = false
            case .dot, .runs, .four, .six, .wicket, .extra:
                self.countsAsLegalDelivery = true
            }
        }
    }
}

struct InningsSummary: Identifiable, Equatable, Sendable {
    let id: String
    let teamCode: String
    let inningLabel: String
    let scoreText: String
}

/// Immutable point-in-time snapshot of a match used for rendering and diffing events between updates.
struct MatchSnapshot: Equatable, Sendable {
    let matchID: String
    var battingTeamCode: String
    var bowlingTeamCode: String
    var runs: Int
    var wickets: Int
    var completedOvers: Int
    var ballsInOver: Int
    var sessionStatus: SessionStatus
    var batters: [BatterStat]
    var bowlers: [BowlerStat]
    var recentBalls: [RecentBall]
    /// Deliveries bowled in the current in-progress over (including wides/no-balls), powering the over ring.
    var currentOverBalls: [RecentBall]
    var situationText: String
    var previousInnings: [InningsSummary]
    var isReviewInProgress: Bool = false
    var lastUpdated: Date

    var oversDisplay: String {
        "\(completedOvers).\(ballsInOver)"
    }

    var wicketsScoreText: String {
        if case .scheduled = sessionStatus, runs == 0, wickets == 0, totalBalls == 0 {
            return "vs \(bowlingTeamCode)"
        }
        return wickets >= 10 ? "\(runs)" : "\(runs)/\(wickets)"
    }

    var compactMenuBarScore: String {
        "\(battingTeamCode) \(wicketsScoreText)"
    }

    var totalBalls: Int {
        completedOvers * 6 + ballsInOver
    }

    var legalBallsInCurrentOver: Int {
        currentOverBalls.filter(\.countsAsLegalDelivery).count
    }

    /// Total dots to display around the over number: 6 legal balls plus any wides/no-balls in this over.
    var totalDotsInCurrentOver: Int {
        let remainingLegal = max(0, 6 - legalBallsInCurrentOver)
        return max(6, currentOverBalls.count + remainingLegal)
    }

    var currentRunRate: Double {
        guard totalBalls > 0 else { return 0 }
        return Double(runs) / (Double(totalBalls) / 6.0)
    }

    mutating func advanceBall() {
        ballsInOver += 1
        if ballsInOver >= 6 {
            completedOvers += 1
            ballsInOver = 0
        }
    }

    /// Compares this newer snapshot against a previous snapshot of the same match/innings
    /// and returns the highest-priority highlight event, if any.
    func detectEvent(from previous: MatchSnapshot) -> MatchEvent? {
        guard previous.matchID == matchID,
              previous.battingTeamCode == battingTeamCode else {
            return nil
        }

        // 1. Active DRS / Third Umpire review.
        if isReviewInProgress && !previous.isReviewInProgress {
            return MatchEvent(kind: .drs(detail: nil))
        }

        // 2. Wicket takes top scoring priority.
        if wickets > previous.wickets {
            let currentIDs = Set(batters.map(\.id))
            let dismissed = previous.batters.first { !currentIDs.contains($0.id) }
            return MatchEvent(kind: .wicket(batterName: dismissed?.shortName))
        }

        // 3. Batting milestones (200, 150, 100, 50) take precedence over boundaries.
        let milestones = [200, 150, 100, 50]
        for batter in batters {
            let previousRuns = previous.batters.first(where: { $0.id == batter.id })?.runs ?? 0
            for milestone in milestones {
                if previousRuns < milestone && batter.runs >= milestone {
                    return MatchEvent(
                        kind: .milestone(
                            batterShortName: batter.shortName,
                            milestone: milestone,
                            currentRuns: batter.runs
                        )
                    )
                }
            }
        }

        let runDelta = runs - previous.runs

        // 4. Six runs.
        let sixAdded = batters.contains { batter in
            let prevSixes = previous.batters.first(where: { $0.id == batter.id })?.sixes ?? 0
            return batter.sixes > prevSixes
        }
        if sixAdded || runDelta == 6 {
            return MatchEvent(kind: .six)
        }

        // 5. Four runs.
        let fourAdded = batters.contains { batter in
            let prevFours = previous.batters.first(where: { $0.id == batter.id })?.fours ?? 0
            return batter.fours > prevFours
        }
        if fourAdded || runDelta == 4 {
            return MatchEvent(kind: .four)
        }

        return nil
    }
}

/// High-impact match event displayed temporarily as an animated pill in the menu bar.
struct MatchEvent: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case four
        case six
        case wicket(batterName: String?)
        case milestone(batterShortName: String, milestone: Int, currentRuns: Int)
        case drs(detail: String?)
    }

    let id: UUID
    let kind: Kind

    init(id: UUID = UUID(), kind: Kind) {
        self.id = id
        self.kind = kind
    }

    var badgeText: String {
        switch kind {
        case .four:
            return "4!"
        case .six:
            return "6!"
        case .wicket:
            return "WICKET!"
        case .milestone(let batterShortName, let milestone, let currentRuns):
            let prefix = milestone >= 100 ? "💯" : "★"
            return "\(prefix) \(batterShortName) \(currentRuns)*"
        case .drs:
            return "DRS"
        }
    }
}

struct CricketMatch: Identifiable, Equatable, Sendable {
    let id: String
    let leagueID: String
    let title: String
    let seriesSubtitle: String
    let formatBadge: String
    let isInternational: Bool
    var matchState: MatchState
    let cricinfoURL: URL?
    var startDate: Date? = nil
    var searchKeywords: String = ""
    var snapshot: MatchSnapshot

    private static let bigFiveCodes: Set<String> = [
        "IND", "AUS", "ENG", "NZ", "SA",
        "IND-W", "AUS-W", "ENG-W", "NZ-W", "SA-W"
    ]

    private static let fullMemberCodes: Set<String> = [
        "IND", "AUS", "ENG", "NZ", "SA", "PAK", "SL", "WI", "BAN", "AFG", "IRE", "ZIM",
        "IND-W", "AUS-W", "ENG-W", "NZ-W", "SA-W", "PAK-W", "SL-W", "WI-W", "BAN-W", "AFG-W", "IRE-W", "ZIM-W"
    ]

    private static let majorLeagueTokens: [String] = [
        "indian premier league", "ipl",
        "big bash", "bbl",
        "sa20",
        "pakistan super league", "psl",
        "caribbean premier league", "cpl",
        "the hundred",
        "ilt20", "international league t20",
        "women's premier league", "wpl",
        "major league cricket", "mlc",
        "vitality blast", "t20 blast",
        "super smash",
        "bangladesh premier league", "bpl",
        "lanka premier league", "lpl",
        "syed mushtaq ali", "smat"
    ]

    private static let marqueeCountyTokens: [String] = [
        "surrey", "yorkshire", "lancashire", "essex", "hampshire",
        "somerset", "warwickshire", "nottinghamshire", "notts",
        "middlesex", "kent", "sussex", "durham"
    ]

    /// Classifies this match into a user-sortable category based on format, teams, and league.
    var category: MatchCategory {
        let badge = formatBadge.uppercased()
        let seriesLower = seriesSubtitle.lowercased()
        let teams = [snapshot.battingTeamCode.uppercased(), snapshot.bowlingTeamCode.uppercased()]

        if badge == "TEST" || badge == "W-TEST" {
            let involvesBigFive = teams.contains(where: { Self.bigFiveCodes.contains($0) })
            return involvesBigFive ? .bigFiveTests : .otherTests
        }

        if badge == "ODI" || badge == "W-ODI" {
            return .odis
        }

        if seriesLower.contains("county championship") || seriesLower.contains("vitality county") {
            return .countyChampionship
        }

        if badge == "T20I" || badge == "W-T20I" {
            return .t20is
        }

        if badge == "T20" && Self.majorLeagueTokens.contains(where: { seriesLower.contains($0) }) {
            return .t20Leagues
        }

        return .otherDomestic
    }

    /// True if at least one competing side is an ICC Full Member nation (men's or women's).
    var isFullMemberMatch: Bool {
        let teams = [snapshot.battingTeamCode.uppercased(), snapshot.bowlingTeamCode.uppercased()]
        return teams.contains(where: { Self.fullMemberCodes.contains($0) })
    }

    /// True for international matches played exclusively between ICC Associate nations.
    var isAssociateInternational: Bool {
        isInternational && !isFullMemberMatch
    }

    /// Higher values indicate marquee matchups within the same category (e.g., Featured nations or Div-1 County).
    var prestigeScore: Int {
        let teams = [snapshot.battingTeamCode.uppercased(), snapshot.bowlingTeamCode.uppercased()]
        if category == .countyChampionship {
            let text = "\(title) \(seriesSubtitle)".lowercased()
            return Self.marqueeCountyTokens.filter { text.contains($0) }.count
        }
        let bigFiveCount = teams.filter { Self.bigFiveCodes.contains($0) }.count
        let fullMemberCount = teams.filter { Self.fullMemberCodes.contains($0) }.count
        return bigFiveCount * 2 + fullMemberCount
    }
}

/// User-configurable cricket match categories for sorting and filtering the match switcher.
enum MatchCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case bigFiveTests
    case otherTests
    case odis
    case countyChampionship
    case t20is
    case t20Leagues
    case otherDomestic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bigFiveTests: return "Featured Tests"
        case .otherTests: return "International Tests"
        case .odis: return "ODIs"
        case .countyChampionship: return "County Championship"
        case .t20is: return "T20Is"
        case .t20Leagues: return "T20 Leagues"
        case .otherDomestic: return "Other Domestic"
        }
    }

    var subtitle: String {
        switch self {
        case .bigFiveTests: return "IND, AUS, ENG, NZ, SA"
        case .otherTests: return "PAK, SL, WI, BAN, AFG, IRE, ZIM"
        case .odis: return "One-Day Internationals"
        case .countyChampionship: return "English First-Class"
        case .t20is: return "T20 Internationals"
        case .t20Leagues: return "IPL, BBL, SA20, Hundred, SMAT…"
        case .otherDomestic: return "Plunket, Ranji, Shield, List A"
        }
    }

    var systemImage: String {
        switch self {
        case .bigFiveTests: return "crown.fill"
        case .otherTests: return "shield.fill"
        case .odis: return "circle.grid.2x2.fill"
        case .countyChampionship: return "building.columns.fill"
        case .t20is: return "bolt.fill"
        case .t20Leagues: return "sparkles"
        case .otherDomestic: return "sportscourt"
        }
    }
}

enum MatchSortMode: String, CaseIterable, Codable, Sendable {
    case categoryPriority = "By Priority"
    case liveFirst = "Live First"
}

/// Persisted sort order, category visibility, Associate nation filtering, and live-priority behavior.
struct MatchSortPreferences: Codable, Equatable, Sendable {
    var categoryOrder: [MatchCategory]
    var hiddenCategories: Set<MatchCategory>
    var sortMode: MatchSortMode
    /// When `false`, Associate-only international matches are hidden whenever any other visible match is available.
    var includeAssociates: Bool

    static let defaultsKey = "crease.matchSortPreferences.v1"

    static let `default` = MatchSortPreferences(
        categoryOrder: [
            .bigFiveTests,
            .otherTests,
            .odis,
            .countyChampionship,
            .t20is,
            .t20Leagues,
            .otherDomestic
        ],
        hiddenCategories: [],
        sortMode: .categoryPriority,
        includeAssociates: false
    )

    init(
        categoryOrder: [MatchCategory],
        hiddenCategories: Set<MatchCategory>,
        sortMode: MatchSortMode,
        includeAssociates: Bool = false
    ) {
        self.categoryOrder = categoryOrder
        self.hiddenCategories = hiddenCategories
        self.sortMode = sortMode
        self.includeAssociates = includeAssociates
    }

    enum CodingKeys: String, CodingKey {
        case categoryOrder, hiddenCategories, sortMode, includeAssociates
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.categoryOrder = try container.decodeIfPresent([MatchCategory].self, forKey: .categoryOrder) ?? Self.default.categoryOrder
        self.hiddenCategories = try container.decodeIfPresent(Set<MatchCategory>.self, forKey: .hiddenCategories) ?? []
        self.sortMode = try container.decodeIfPresent(MatchSortMode.self, forKey: .sortMode) ?? .categoryPriority
        self.includeAssociates = try container.decodeIfPresent(Bool.self, forKey: .includeAssociates) ?? false
    }

    func isVisible(_ category: MatchCategory) -> Bool {
        !hiddenCategories.contains(category)
    }

    func rank(of category: MatchCategory) -> Int {
        categoryOrder.firstIndex(of: category) ?? MatchCategory.allCases.count
    }

    static func load() -> MatchSortPreferences {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              var decoded = try? JSONDecoder().decode(MatchSortPreferences.self, from: data) else {
            return .default
        }
        for category in MatchCategory.allCases where !decoded.categoryOrder.contains(category) {
            decoded.categoryOrder.append(category)
        }
        return decoded
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    /// Filters and sorts a raw match list according to user preferences.
    func apply(to matches: [CricketMatch], maxCount: Int = 15) -> [CricketMatch] {
        let categoryVisible = matches.filter { isVisible($0.category) }
        let visible: [CricketMatch]
        if includeAssociates {
            visible = categoryVisible
        } else {
            let nonAssociates = categoryVisible.filter { !$0.isAssociateInternational }
            visible = nonAssociates.isEmpty ? categoryVisible : nonAssociates
        }

        let sorted = visible.sorted { lhs, rhs in
            let lhsRank = rank(of: lhs.category)
            let rhsRank = rank(of: rhs.category)
            let lhsStateRank = stateSortRank(for: lhs)
            let rhsStateRank = stateSortRank(for: rhs)

            switch sortMode {
            case .categoryPriority:
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                if (lhs.category == .odis || lhs.category == .t20is),
                   lhs.isFullMemberMatch != rhs.isFullMemberMatch {
                    return lhs.isFullMemberMatch
                }
                if lhsStateRank != rhsStateRank { return lhsStateRank < rhsStateRank }
            case .liveFirst:
                let lhsIsLive = lhs.matchState == .live
                let rhsIsLive = rhs.matchState == .live
                if lhsIsLive != rhsIsLive { return lhsIsLive }
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                if (lhs.category == .odis || lhs.category == .t20is),
                   lhs.isFullMemberMatch != rhs.isFullMemberMatch {
                    return lhs.isFullMemberMatch
                }
                if lhsStateRank != rhsStateRank { return lhsStateRank < rhsStateRank }
            }

            if lhs.prestigeScore != rhs.prestigeScore {
                return lhs.prestigeScore > rhs.prestigeScore
            }

            let lDate = lhs.startDate ?? .distantPast
            let rDate = rhs.startDate ?? .distantPast
            if lhs.matchState == .upcoming && rhs.matchState == .upcoming {
                return lDate < rDate
            }
            return lDate > rDate
        }

        return Array(sorted.prefix(maxCount))
    }

    private func stateSortRank(for match: CricketMatch) -> Int {
        switch match.matchState {
        case .live:
            return match.snapshot.sessionStatus.isLive ? 0 : 1
        case .upcoming:
            return 2
        case .completed:
            return 3
        }
    }
}
