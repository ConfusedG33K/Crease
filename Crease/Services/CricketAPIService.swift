import Foundation

enum CricketAPIError: LocalizedError, Sendable {
    case invalidURL
    case httpError(statusCode: Int)
    case emptyPayload

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid cricket API URL."
        case .httpError(let statusCode):
            return "Score feed returned HTTP \(statusCode)."
        case .emptyPayload:
            return "Score feed returned no match data."
        }
    }
}

/// Fetches live cricket match lists, scorecards, and ball-by-ball updates directly from
/// ESPN's public Site v2 cricket JSON endpoints (backed by ESPNcricinfo scorers, zero auth).
final class CricketAPIService {
    private let session: URLSession
    private let decoder: JSONDecoder

    private static let scorepanelURL = URL(string: "https://site.api.espn.com/apis/site/v2/sports/cricket/scorepanel")!
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 14
        config.httpAdditionalHeaders = [
            "User-Agent": Self.userAgent,
            "Accept": "application/json",
            "Cache-Control": "no-cache",
            "Pragma": "no-cache"
        ]
        self.session = URLSession(configuration: config)
        self.decoder = JSONDecoder()
    }

    // MARK: - Public API

    /// Fetches the current global cricket scorepanel and returns a prioritized list of matches.
    func fetchScorepanelMatches() async throws -> [CricketMatch] {
        let data = try await fetchData(from: Self.scorepanelURL)
        let response = try decoder.decode(ScorepanelResponse.self, from: data)

        var parsed: [CricketMatch] = []
        var seenIDs = Set<String>()

        for group in response.scores ?? [] {
            let groupLeague = group.leagues?.first
            for event in group.events ?? [] {
                guard let eventID = event.id, !eventID.isEmpty, !seenIDs.contains(eventID) else {
                    continue
                }
                guard let competition = event.competitions?.first else { continue }

                let leagueID = event.leagueId ?? groupLeague?.id ?? ""
                guard !leagueID.isEmpty else { continue }

                let leagueName = groupLeague?.name ?? event.description ?? ""
                let match = Self.buildMatch(
                    eventID: eventID,
                    leagueID: leagueID,
                    leagueName: leagueName,
                    leagueAbbreviation: groupLeague?.abbreviation,
                    event: event,
                    competition: competition
                )
                seenIDs.insert(eventID)
                parsed.append(match)
            }
        }

        guard !parsed.isEmpty else {
            throw CricketAPIError.emptyPayload
        }

        return parsed
    }

    /// Fetches detailed scorecard, active batters/bowlers, and ball-by-ball commentary for a match.
    func fetchMatchDetail(for match: CricketMatch) async throws -> CricketMatch {
        guard let url = URL(
            string: "https://site.api.espn.com/apis/site/v2/sports/cricket/\(match.leagueID)/summary?event=\(match.id)"
        ) else {
            throw CricketAPIError.invalidURL
        }

        let data = try await fetchData(from: url)
        let summary = try decoder.decode(SummaryResponse.self, from: data)

        var updated = match
        let headerComp = summary.header?.competitions?.first
        let currentPeriod = headerComp?.status?.period

        if let headerComp {
            let refreshed = Self.buildMatch(
                eventID: match.id,
                leagueID: match.leagueID,
                leagueName: match.seriesSubtitle,
                event: ScorepanelEvent(
                    id: match.id,
                    leagueId: match.leagueID,
                    date: headerComp.date,
                    name: summary.header?.name ?? match.title,
                    shortName: summary.header?.shortName ?? match.title,
                    description: summary.header?.description ?? match.seriesSubtitle,
                    links: summary.header?.links,
                    competitions: [headerComp]
                ),
                competition: headerComp
            )
            updated.matchState = refreshed.matchState
            updated.snapshot.battingTeamCode = refreshed.snapshot.battingTeamCode
            updated.snapshot.bowlingTeamCode = refreshed.snapshot.bowlingTeamCode
            updated.snapshot.runs = refreshed.snapshot.runs
            updated.snapshot.wickets = refreshed.snapshot.wickets
            updated.snapshot.completedOvers = refreshed.snapshot.completedOvers
            updated.snapshot.ballsInOver = refreshed.snapshot.ballsInOver
            updated.snapshot.sessionStatus = refreshed.snapshot.sessionStatus
            updated.snapshot.situationText = refreshed.snapshot.situationText
            updated.snapshot.previousInnings = refreshed.snapshot.previousInnings
            updated.snapshot.lastUpdated = Date()
        }

        // Parse actual ball-by-ball deliveries (filtering out pre-match/editorial commentary posts).
        let allCommentaries = (headerComp?.commentaries?.items ?? [])
            .filter { Self.isActualDelivery($0) }
            .sorted { lhs, rhs in
                let lKey = lhs.sortOrder ?? Double(lhs.sequence ?? 0)
                let rKey = rhs.sortOrder ?? Double(rhs.sequence ?? 0)
                return lKey < rKey
            }

        let targetPeriod = currentPeriod ?? allCommentaries.last?.period
        let inningsCommentaries: [CommentaryDTO]
        if let targetPeriod {
            let filtered = allCommentaries.filter { $0.period == targetPeriod }
            inningsCommentaries = filtered.isEmpty ? allCommentaries : filtered
        } else {
            inningsCommentaries = allCommentaries
        }

        let latestComm = inningsCommentaries.last
        let strikerID = latestComm?.batsman?.athlete?.id
        let activeBowlerID = latestComm?.bowler?.athlete?.id
        let otherBowlerID = latestComm?.otherBowler?.athlete?.id

        // Reconcile header score/overs if ball-by-ball commentary is 1+ balls fresher than header linescores.
        if let latestComm, updated.matchState == .live {
            let commTotalBalls: Int? = {
                if let balls = latestComm.innings?.balls?.intValue, balls > 0 {
                    return balls
                }
                if let overVal = latestComm.over?.overs {
                    if latestComm.over?.complete == true {
                        return (Int(overVal.rounded(.towardZero)) + 1) * 6
                    }
                    let split = Self.splitOvers(overVal)
                    return split.completed * 6 + split.balls
                }
                return nil
            }()

            if let commTotalBalls, commTotalBalls >= updated.snapshot.totalBalls {
                let commRuns = latestComm.innings?.runs?.intValue
                let commWickets = latestComm.innings?.wickets?.intValue
                let isFresherBall = commTotalBalls > updated.snapshot.totalBalls
                let isFresherScore = (commRuns ?? -1) > updated.snapshot.runs
                    || (commWickets ?? -1) > updated.snapshot.wickets

                if isFresherBall || isFresherScore {
                    updated.snapshot.completedOvers = commTotalBalls / 6
                    updated.snapshot.ballsInOver = commTotalBalls % 6
                    if let commRuns, commRuns >= updated.snapshot.runs {
                        updated.snapshot.runs = commRuns
                    }
                    if let commWickets, commWickets >= updated.snapshot.wickets {
                        updated.snapshot.wickets = commWickets
                    }
                }
            }
        }

        // Convert commentary deliveries to RecentBall chips and current-over ring balls.
        if updated.matchState == .upcoming {
            updated.snapshot.recentBalls = []
            updated.snapshot.currentOverBalls = []
        } else {
            let (recentBalls, currentOverBalls) = Self.extractBalls(
                from: inningsCommentaries,
                fallbackBallsInOver: updated.snapshot.ballsInOver
            )
            updated.snapshot.recentBalls = recentBalls
            updated.snapshot.currentOverBalls = currentOverBalls
        }

        // Detect DRS / Third Umpire review while match is live.
        updated.snapshot.isReviewInProgress = Self.detectReviewInProgress(
            matchState: updated.matchState,
            status: headerComp?.status,
            latestCommentary: latestComm
        )

        // Extract active batters & bowlers primarily from live `rosters` (ESPN updates rosters ball-by-ball,
        // whereas `matchcards` frequently lags by 10+ overs), cross-checked with `latestCommentary`.
        let rosters = summary.rosters ?? []
        let cards = summary.matchcards ?? []
        updated.snapshot.batters = Self.extractBatters(
            fromRosters: rosters,
            fallbackCards: cards,
            currentPeriod: targetPeriod,
            matchState: updated.matchState,
            strikerID: strikerID,
            latestCommentary: latestComm
        )
        updated.snapshot.bowlers = Self.extractBowlers(
            fromRosters: rosters,
            fallbackCards: cards,
            currentPeriod: targetPeriod,
            activeBowlerID: activeBowlerID,
            otherBowlerID: otherBowlerID,
            latestCommentary: latestComm
        )

        return updated
    }

    // MARK: - Networking

    private func fetchData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        let (data, response) = try await session.data(for: request)
        if let httpResponse = response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            throw CricketAPIError.httpError(statusCode: httpResponse.statusCode)
        }
        return data
    }

    // MARK: - Parsing Helpers

    private static func buildMatch(
        eventID: String,
        leagueID: String,
        leagueName: String,
        leagueAbbreviation: String? = nil,
        event: ScorepanelEvent,
        competition: CompetitionDTO
    ) -> CricketMatch {
        let classInfo = competition.classInfo
        let intlID = classInfo?.internationalClassId ?? "0"
        let isInternational = !intlID.isEmpty && intlID != "0"
        let formatBadge = Self.formatBadge(
            intlID: intlID,
            generalCard: classInfo?.generalClassCard,
            eventType: classInfo?.eventType
        )
        let isMultiDay = formatBadge == "TEST"
            || formatBadge == "W-TEST"
            || formatBadge == "FC"
            || (classInfo?.eventType?.lowercased() == "test")

        let stateString = competition.status?.type?.state?.lowercased() ?? "pre"
        let matchState: MatchState
        switch stateString {
        case "in":
            matchState = .live
        case "post":
            matchState = .completed
        default:
            matchState = .upcoming
        }

        let competitors = competition.competitors ?? []
        let home = competitors.first(where: { $0.homeAway == "home" }) ?? competitors.first
        let away = competitors.first(where: { $0.homeAway == "away" }) ?? (competitors.count > 1 ? competitors[1] : nil)

        // Collect all batting innings across competitors.
        struct BattingInnings {
            let teamCode: String
            let opponentCode: String
            let period: Int
            let runs: Int
            let wickets: Int
            let overs: Double
            let isCurrent: Bool
            let description: String
        }

        var battingInningsList: [BattingInnings] = []
        for comp in competitors {
            let code = Self.teamCode(for: comp)
            let opp = competitors.first(where: { $0.id != comp.id }).map { Self.teamCode(for: $0) } ?? "OPP"
            for ls in comp.linescores ?? [] where ls.isBatting == true {
                let runs = ls.runs ?? 0
                let wickets = ls.wickets ?? 0
                let overs = ls.overs ?? 0
                let period = ls.period ?? 1
                let isCurrent = ls.isCurrent?.boolValue ?? false
                battingInningsList.append(
                    BattingInnings(
                        teamCode: code,
                        opponentCode: opp,
                        period: period,
                        runs: runs,
                        wickets: wickets,
                        overs: overs,
                        isCurrent: isCurrent,
                        description: ls.description ?? ""
                    )
                )
            }
        }

        battingInningsList.sort { $0.period < $1.period }

        let activeInnings = battingInningsList.last(where: \.isCurrent) ?? battingInningsList.last

        let battingTeamCode: String
        let bowlingTeamCode: String
        let runs: Int
        let wickets: Int
        let completedOvers: Int
        let ballsInOver: Int

        if let active = activeInnings {
            battingTeamCode = active.teamCode
            bowlingTeamCode = active.opponentCode
            runs = active.runs
            wickets = active.wickets
            let parsedOvers = Self.splitOvers(active.overs)
            completedOvers = parsedOvers.completed
            ballsInOver = parsedOvers.balls
        } else {
            battingTeamCode = home.map { Self.teamCode(for: $0) } ?? "TBD"
            bowlingTeamCode = away.map { Self.teamCode(for: $0) } ?? "TBD"
            runs = 0
            wickets = 0
            completedOvers = 0
            ballsInOver = 0
        }

        // Previous completed innings summaries.
        var previousInnings: [InningsSummary] = []
        if let active = activeInnings {
            let others = battingInningsList.filter { $0.period != active.period }
            for inn in others.suffix(3) {
                let isDeclared = inn.description.lowercased().contains("dec")
                let scoreStr: String
                if inn.wickets >= 10 {
                    scoreStr = "\(inn.runs)"
                } else if isDeclared {
                    scoreStr = "\(inn.runs)/\(inn.wickets)d"
                } else {
                    scoreStr = "\(inn.runs)/\(inn.wickets)"
                }
                previousInnings.append(
                    InningsSummary(
                        id: "\(eventID)-inn-\(inn.period)",
                        teamCode: inn.teamCode,
                        inningLabel: "Inn \(inn.period)",
                        scoreText: scoreStr
                    )
                )
            }
        }

        let sessionStatus = Self.parseSessionStatus(
            matchState: matchState,
            isMultiDay: isMultiDay,
            status: competition.status,
            startDateString: event.date ?? competition.date
        )

        let rawTitle: String
        if let homeCode = home.map({ Self.teamCode(for: $0) }), let awayCode = away.map({ Self.teamCode(for: $0) }) {
            rawTitle = "\(homeCode) vs \(awayCode)"
        } else {
            rawTitle = event.shortName ?? event.name ?? "Cricket Match"
        }

        let seriesSubtitle: String = {
            let desc = competition.description ?? event.description ?? ""
            if !leagueName.isEmpty && !desc.isEmpty && !leagueName.lowercased().contains(desc.lowercased()) {
                return "\(desc) • \(leagueName)"
            }
            if !leagueName.isEmpty { return leagueName }
            if !desc.isEmpty { return desc }
            return competition.venue?.fullName ?? formatBadge
        }()

        let situationText: String = {
            if matchState == .upcoming {
                let venueSummary = competition.status?.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if let date = Self.parseISODate(event.date ?? competition.date) {
                    let formatter = DateFormatter()
                    formatter.dateFormat = "EEE, MMM d 'at' HH:mm"
                    let localStart = "Starts \(formatter.string(from: date))"
                    if let range = venueSummary.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) {
                        return "\(localStart) (\(venueSummary[range]) venue)"
                    }
                    if !venueSummary.isEmpty, !venueSummary.lowercased().hasPrefix("starts") {
                        return "\(venueSummary) • \(localStart)"
                    }
                    return localStart
                }
                if !venueSummary.isEmpty { return venueSummary }
                return sessionStatus.displayText
            }
            if let summary = competition.status?.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
               !summary.isEmpty {
                return summary
            }
            if let detail = competition.status?.type?.detail?.trimmingCharacters(in: .whitespacesAndNewlines),
               !detail.isEmpty,
               detail.lowercased() != "live" {
                return detail
            }
            if let venue = competition.venue?.fullName, !venue.isEmpty {
                return venue
            }
            return sessionStatus.displayText
        }()

        let cricinfoURL = URL(string: "https://www.espncricinfo.com/ci/engine/match/\(eventID).html")
            ?? event.links?.first(where: { $0.href != nil }).flatMap { $0.href.flatMap(URL.init(string:)) }

        let snapshot = MatchSnapshot(
            matchID: eventID,
            battingTeamCode: battingTeamCode,
            bowlingTeamCode: bowlingTeamCode,
            runs: runs,
            wickets: wickets,
            completedOvers: completedOvers,
            ballsInOver: ballsInOver,
            sessionStatus: sessionStatus,
            batters: [],
            bowlers: [],
            recentBalls: [],
            currentOverBalls: [],
            situationText: situationText,
            previousInnings: previousInnings,
            isReviewInProgress: false,
            lastUpdated: Date()
        )

        var keywordParts: [String] = []
        if let leagueAbbreviation, !leagueAbbreviation.isEmpty {
            keywordParts.append(leagueAbbreviation)
        }
        if !leagueName.isEmpty {
            keywordParts.append(leagueName)
        }
        if let eventName = event.name, !eventName.isEmpty {
            keywordParts.append(eventName)
        }
        if let eventDesc = event.description, !eventDesc.isEmpty {
            keywordParts.append(eventDesc)
        }
        if let venue = competition.venue?.fullName, !venue.isEmpty {
            keywordParts.append(venue)
        }
        for comp in competitors {
            if let display = comp.team?.displayName, !display.isEmpty {
                keywordParts.append(display)
            }
            if let short = comp.team?.shortDisplayName, !short.isEmpty {
                keywordParts.append(short)
            }
        }

        return CricketMatch(
            id: eventID,
            leagueID: leagueID,
            title: rawTitle,
            seriesSubtitle: seriesSubtitle,
            formatBadge: formatBadge,
            isInternational: isInternational,
            matchState: matchState,
            cricinfoURL: cricinfoURL,
            startDate: Self.parseISODate(event.date ?? competition.date),
            searchKeywords: keywordParts.joined(separator: " "),
            snapshot: snapshot
        )
    }

    /// Returns `true` only for real bowled deliveries, filtering out ESPN's pre-match/editorial
    /// commentary placeholders (e.g. `id == "999999999999999"`, `over.number == 0`, empty players/shortText).
    private static func isActualDelivery(_ comm: CommentaryDTO) -> Bool {
        if comm.id == "999999999999999" {
            return false
        }
        let hasOverPosition = (comm.over?.number ?? 0) > 0
            || (comm.over?.ball ?? 0) > 0
            || (comm.over?.overs ?? 0) > 0
        guard hasOverPosition else { return false }

        let hasShortText = !(comm.shortText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasPlayers = comm.bowler?.athlete?.id != nil || comm.batsman?.athlete?.id != nil
        let isDismissal = comm.dismissal?.dismissal == true
        return hasShortText || hasPlayers || isDismissal
    }

    private static func extractBalls(
        from commentaries: [CommentaryDTO],
        fallbackBallsInOver: Int
    ) -> (recent: [RecentBall], currentOver: [RecentBall]) {
        guard !commentaries.isEmpty else {
            return ([], [])
        }

        var converted: [(overNumber: Int?, overComplete: Bool, ball: RecentBall)] = []
        var prevOverNumber: Int?
        var prevWides = 0
        var prevNoBalls = 0
        var prevByes = 0
        var prevLegByes = 0

        for comm in commentaries {
            let overNum = comm.over?.number
            if overNum != prevOverNumber {
                prevOverNumber = overNum
                prevWides = 0
                prevNoBalls = 0
                prevByes = 0
                prevLegByes = 0
            }

            let curWides = comm.over?.wide ?? 0
            let curNoBalls = comm.over?.noBall ?? 0
            let curByes = comm.over?.byes ?? 0
            let curLegByes = comm.over?.legByes ?? 0

            let shortLower = (comm.shortText ?? "").lowercased()
            let isWide = (curWides > prevWides) || shortLower.contains("wide")
            let isNoBall = (curNoBalls > prevNoBalls) || shortLower.contains("no ball")
            let isByeOrLegBye = (curByes > prevByes) || (curLegByes > prevLegByes)
                || shortLower.contains("leg bye") || shortLower.contains("bye")

            prevWides = max(prevWides, curWides)
            prevNoBalls = max(prevNoBalls, curNoBalls)
            prevByes = max(prevByes, curByes)
            prevLegByes = max(prevLegByes, curLegByes)

            let runs = comm.scoreValue ?? 0
            let isDismissal = comm.dismissal?.dismissal == true
            let isBoundary = comm.boundary == true

            let ball: RecentBall
            if isWide {
                let label = runs > 1 ? "\(runs)Wd" : "Wd"
                ball = RecentBall(label: label, kind: .wide, countsAsLegalDelivery: false)
            } else if isNoBall {
                let label = runs > 1 ? "\(runs)Nb" : "Nb"
                ball = RecentBall(label: label, kind: .noBall, countsAsLegalDelivery: false)
            } else if isDismissal {
                ball = RecentBall(label: "W", kind: .wicket, countsAsLegalDelivery: true)
            } else if (isBoundary && runs >= 6) || runs == 6 {
                ball = RecentBall(label: "6", kind: .six, countsAsLegalDelivery: true)
            } else if isBoundary && runs == 4 {
                ball = RecentBall(label: "4", kind: .four, countsAsLegalDelivery: true)
            } else if isByeOrLegBye {
                let label = runs > 0 ? "\(runs)b" : "b"
                ball = RecentBall(label: label, kind: .extra, countsAsLegalDelivery: true)
            } else if runs == 0 {
                ball = RecentBall(label: "•", kind: .dot, countsAsLegalDelivery: true)
            } else {
                ball = RecentBall(label: "\(runs)", kind: .runs, countsAsLegalDelivery: true)
            }

            converted.append((overNum, comm.over?.complete ?? false, ball))
        }

        let recent = Array(converted.suffix(8).map(\.ball))

        // Build currentOverBalls from the latest in-progress over.
        if let latest = converted.last {
            if latest.overComplete {
                return (recent, [])
            }
            if let latestOverNum = latest.overNumber {
                let thisOver = converted
                    .filter { $0.overNumber == latestOverNum }
                    .map(\.ball)
                return (recent, thisOver)
            }
        }

        if fallbackBallsInOver > 0 {
            return (recent, Array(recent.suffix(fallbackBallsInOver)))
        }
        return (recent, [])
    }

    private static func detectReviewInProgress(
        matchState: MatchState,
        status: StatusDTO?,
        latestCommentary: CommentaryDTO?
    ) -> Bool {
        guard matchState == .live else { return false }

        let statusBlob = [
            status?.summary,
            status?.type?.detail,
            status?.type?.description
        ]
        .compactMap { $0 }
        .joined(separator: " ")
        .lowercased()

        let drsTokens = ["drs", "third umpire", "tv umpire", "umpire review", "player review", "sent upstairs"]
        if drsTokens.contains(where: { statusBlob.contains($0) }) {
            return true
        }

        let commBlob = [
            latestCommentary?.preText,
            latestCommentary?.postText,
            latestCommentary?.shortText
        ]
        .compactMap { $0 }
        .joined(separator: " ")
        .lowercased()

        let resolvedTokens = ["review lost", "review retained", "stands", "overturned", "not out", "given out"]
        if drsTokens.contains(where: { commBlob.contains($0) }) && !resolvedTokens.contains(where: { commBlob.contains($0) }) {
            return true
        }

        return false
    }

    private static func rosterStats(for entry: RosterEntryDTO, period: Int?) -> [String: String] {
        let linescores = entry.linescores ?? []
        let target: RosterLinescoreDTO?
        if let period {
            target = linescores.first(where: { $0.period?.intValue == period })
        } else {
            target = linescores.max(by: { ($0.period?.intValue ?? 0) < ($1.period?.intValue ?? 0) })
        }
        guard let categories = target?.statistics?.categories else { return [:] }
        var map: [String: String] = [:]
        for category in categories {
            for stat in category.stats ?? [] {
                guard let name = stat.name else { continue }
                if let display = stat.displayValue?.stringValue, !display.isEmpty {
                    map[name] = display
                } else if let value = stat.value?.stringValue, !value.isEmpty {
                    map[name] = value
                }
            }
        }
        return map
    }

    private static func extractBatters(
        fromRosters rosters: [RosterDTO],
        fallbackCards cards: [MatchCardDTO],
        currentPeriod: Int?,
        matchState: MatchState,
        strikerID: String?,
        latestCommentary: CommentaryDTO?
    ) -> [BatterStat] {
        let allEntries = rosters.flatMap { $0.roster ?? [] }
        let commInSamePeriod = (currentPeriod == nil || latestCommentary?.period == currentPeriod)
            ? latestCommentary
            : nil
        let isLatestBallDismissal = commInSamePeriod?.dismissal?.dismissal == true
        let commBatters: [CommentaryBatterDTO] = isLatestBallDismissal
            ? [commInSamePeriod?.otherBatsman].compactMap { $0 }
            : [commInSamePeriod?.batsman, commInSamePeriod?.otherBatsman].compactMap { $0 }

        func makeBatter(from entry: RosterEntryDTO, stats: [String: String], isOnStrike: Bool, fallbackIndex: Int) -> BatterStat {
            let athlete = entry.athlete
            let id = athlete?.id ?? "batter-\(fallbackIndex)"
            let fullName = athlete?.battingName
                ?? athlete?.displayName
                ?? athlete?.name
                ?? athlete?.shortName
                ?? "Batter"
            let shortName = athlete?.shortName
                ?? athlete?.lastName
                ?? Self.shortPlayerName(fullName)

            var runs = Int(stats["runs"] ?? "") ?? 0
            var balls = Int(stats["ballsFaced"] ?? "") ?? 0
            var fours = Int(stats["fours"] ?? "") ?? 0
            var sixes = Int(stats["sixes"] ?? "") ?? 0

            // Prefer ball-by-ball commentary numbers if commentary is strictly ahead of roster stats.
            if let comm = commBatters.first(where: { $0.athlete?.id == id }) {
                let commBalls = comm.faced ?? 0
                let commRuns = comm.totalRuns ?? 0
                if commBalls > balls || (commBalls == balls && commRuns > runs) {
                    runs = commRuns
                    balls = commBalls
                    fours = comm.fours ?? fours
                    sixes = comm.sixes ?? sixes
                }
            }

            return BatterStat(
                id: id,
                name: fullName,
                shortName: shortName,
                runs: runs,
                balls: balls,
                fours: fours,
                sixes: sixes,
                isOnStrike: isOnStrike
            )
        }

        // 1. Primary: real-time active crease batters from `rosters` (`striker` / `non-striker`).
        let activeEntries = allEntries.filter { entry in
            guard entry.active?.boolValue == true, let role = entry.activeName?.lowercased() else { return false }
            return role == "striker" || role == "non-striker"
        }.sorted { lhs, rhs in
            let lStrike = lhs.activeName?.lowercased() == "striker" ? 0 : 1
            let rStrike = rhs.activeName?.lowercased() == "striker" ? 0 : 1
            return lStrike < rStrike
        }

        if !activeEntries.isEmpty {
            return Array(activeEntries.prefix(2)).enumerated().map { idx, entry in
                let stats = Self.rosterStats(for: entry, period: currentPeriod)
                let isStrike = entry.activeName?.lowercased() == "striker"
                return makeBatter(from: entry, stats: stats, isOnStrike: isStrike, fallbackIndex: idx)
            }
        }

        // 2. Roster fallback for innings breaks / all-out / completed matches where `active` is cleared.
        let rosterBatted: [(entry: RosterEntryDTO, stats: [String: String])] = allEntries.compactMap { entry in
            let stats = Self.rosterStats(for: entry, period: currentPeriod)
            guard stats["runs"] != nil || stats["ballsFaced"] != nil else { return nil }
            let didBat = stats["batted"] == "1"
                || (Int(stats["ballsFaced"] ?? "") ?? 0) > 0
                || (Int(stats["runs"] ?? "") ?? 0) > 0
            return didBat ? (entry, stats) : nil
        }

        if !rosterBatted.isEmpty {
            if matchState == .live {
                let notOuts = rosterBatted.filter { _, stats in
                    stats["notouts"] == "1"
                        || stats["dismissalCard"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "not out"
                }
                if !notOuts.isEmpty {
                    return Array(notOuts.prefix(2)).enumerated().map { idx, pair in
                        let id = pair.entry.athlete?.id
                        let isStrike = strikerID != nil ? (id == strikerID) : (idx == 0)
                        return makeBatter(from: pair.entry, stats: pair.stats, isOnStrike: isStrike, fallbackIndex: idx)
                    }
                }
            }

            let topScorers = rosterBatted.sorted { lhs, rhs in
                let lRuns = Int(lhs.stats["runs"] ?? "") ?? 0
                let rRuns = Int(rhs.stats["runs"] ?? "") ?? 0
                if lRuns != rRuns { return lRuns > rRuns }
                let lBalls = Int(lhs.stats["ballsFaced"] ?? "") ?? 0
                let rBalls = Int(rhs.stats["ballsFaced"] ?? "") ?? 0
                return lBalls < rBalls
            }
            return Array(topScorers.prefix(2)).enumerated().map { idx, pair in
                makeBatter(from: pair.entry, stats: pair.stats, isOnStrike: false, fallbackIndex: idx)
            }
        }

        // 3. Fallback to latest commentary batsman / otherBatsman if rosters are unavailable.
        var commFallback: [BatterStat] = []
        if !isLatestBallDismissal,
           let striker = commInSamePeriod?.batsman,
           let name = striker.athlete?.displayName ?? striker.athlete?.name {
            commFallback.append(
                BatterStat(
                    id: striker.athlete?.id ?? "striker",
                    name: name,
                    shortName: striker.athlete?.shortName ?? Self.shortPlayerName(name),
                    runs: striker.totalRuns ?? 0,
                    balls: striker.faced ?? 0,
                    fours: striker.fours ?? 0,
                    sixes: striker.sixes ?? 0,
                    isOnStrike: true
                )
            )
        }
        if let other = commInSamePeriod?.otherBatsman,
           let name = other.athlete?.displayName ?? other.athlete?.name {
            commFallback.append(
                BatterStat(
                    id: other.athlete?.id ?? "non-striker",
                    name: name,
                    shortName: other.athlete?.shortName ?? Self.shortPlayerName(name),
                    runs: other.totalRuns ?? 0,
                    balls: other.faced ?? 0,
                    fours: other.fours ?? 0,
                    sixes: other.sixes ?? 0,
                    isOnStrike: commFallback.isEmpty
                )
            )
        }
        if !commFallback.isEmpty {
            return commFallback
        }

        // 4. Last-resort fallback to matchcards.
        let battingCards = cards.filter { $0.typeID == "11" }
        let selectedCard = battingCards.first(where: { $0.inningsNumber?.intValue == currentPeriod })
            ?? battingCards.max(by: { ($0.inningsNumber?.intValue ?? 0) < ($1.inningsNumber?.intValue ?? 0) })

        if let details = selectedCard?.playerDetails, !details.isEmpty {
            let notOutPlayers = details.filter { player in
                let d = (player.dismissal ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return d == "not out" || (d.isEmpty && (Int(player.ballsFaced ?? "") ?? 0) > 0)
            }

            let chosen: [MatchCardPlayerDTO]
            if !notOutPlayers.isEmpty {
                chosen = Array(notOutPlayers.prefix(2))
            } else {
                let batted = details.filter { (Int($0.ballsFaced ?? "") ?? 0) > 0 || (Int($0.runs ?? "") ?? 0) > 0 }
                chosen = Array(batted.sorted { (Int($0.runs ?? "") ?? 0) > (Int($1.runs ?? "") ?? 0) }.prefix(2))
            }

            return chosen.enumerated().map { idx, player in
                let id = player.playerID ?? "batter-\(idx)"
                let fullName = player.playerName ?? "Batter"
                let isStriker: Bool
                if let strikerID {
                    isStriker = id == strikerID
                } else {
                    isStriker = !notOutPlayers.isEmpty && idx == 0
                }
                return BatterStat(
                    id: id,
                    name: fullName,
                    shortName: Self.shortPlayerName(fullName),
                    runs: Int(player.runs ?? "") ?? 0,
                    balls: Int(player.ballsFaced ?? "") ?? 0,
                    fours: Int(player.fours ?? "") ?? 0,
                    sixes: Int(player.sixes ?? "") ?? 0,
                    isOnStrike: isStriker
                )
            }
        }

        return []
    }

    private static func extractBowlers(
        fromRosters rosters: [RosterDTO],
        fallbackCards cards: [MatchCardDTO],
        currentPeriod: Int?,
        activeBowlerID: String?,
        otherBowlerID: String?,
        latestCommentary: CommentaryDTO?
    ) -> [BowlerStat] {
        let allEntries = rosters.flatMap { $0.roster ?? [] }
        let commInSamePeriod = (currentPeriod == nil || latestCommentary?.period == currentPeriod)
            ? latestCommentary
            : nil
        let commBowlers: [CommentaryBowlerDTO] = [
            commInSamePeriod?.bowler,
            commInSamePeriod?.otherBowler
        ].compactMap { $0 }

        func makeBowler(from entry: RosterEntryDTO, stats: [String: String], isBowling: Bool, fallbackIndex: Int) -> BowlerStat {
            let athlete = entry.athlete
            let id = athlete?.id ?? "bowler-\(fallbackIndex)"
            let name = athlete?.battingName
                ?? athlete?.displayName
                ?? athlete?.name
                ?? athlete?.shortName
                ?? "Bowler"

            var parsedOvers = Self.splitOvers(Double(stats["overs"] ?? "") ?? 0)
            var maidens = Int(stats["maidens"] ?? "") ?? 0
            var conceded = Int(stats["conceded"] ?? "") ?? 0
            var wickets = Int(stats["wickets"] ?? "") ?? 0

            // Prefer ball-by-ball commentary figures if commentary is strictly ahead of roster stats.
            if let comm = commBowlers.first(where: { $0.athlete?.id == id }) {
                let commOvers = Self.splitOvers(comm.overs ?? 0)
                let commBalls = commOvers.completed * 6 + commOvers.balls
                let rosterBalls = parsedOvers.completed * 6 + parsedOvers.balls
                if commBalls > rosterBalls {
                    parsedOvers = commOvers
                    maidens = comm.maidens ?? maidens
                    conceded = comm.conceded ?? conceded
                    wickets = comm.wickets ?? wickets
                }
            }

            return BowlerStat(
                id: id,
                name: name,
                overs: parsedOvers.completed,
                ballsInCurrentOver: parsedOvers.balls,
                maidens: maidens,
                runsConceded: conceded,
                wickets: wickets,
                isBowling: isBowling
            )
        }

        // 1. Primary: real-time active bowlers from `rosters` (`current bowler` / `previous bowler`).
        let activeEntries = allEntries.filter { entry in
            guard entry.active?.boolValue == true, let role = entry.activeName?.lowercased() else { return false }
            return role == "current bowler" || role == "previous bowler"
        }.sorted { lhs, rhs in
            let lCur = lhs.activeName?.lowercased() == "current bowler" ? 0 : 1
            let rCur = rhs.activeName?.lowercased() == "current bowler" ? 0 : 1
            return lCur < rCur
        }

        if !activeEntries.isEmpty {
            return Array(activeEntries.prefix(2)).enumerated().map { idx, entry in
                let stats = Self.rosterStats(for: entry, period: currentPeriod)
                let isCurrent = entry.activeName?.lowercased() == "current bowler"
                return makeBowler(from: entry, stats: stats, isBowling: isCurrent, fallbackIndex: idx)
            }
        }

        // 2. Roster fallback for completed matches where `active` is cleared.
        let rosterBowled: [(entry: RosterEntryDTO, stats: [String: String])] = allEntries.compactMap { entry in
            let stats = Self.rosterStats(for: entry, period: currentPeriod)
            guard stats["overs"] != nil else { return nil }
            let didBowl = stats["bowled"] == "1" || (Double(stats["overs"] ?? "") ?? 0) > 0
            return didBowl ? (entry, stats) : nil
        }

        if !rosterBowled.isEmpty {
            let sorted = rosterBowled.sorted { lhs, rhs in
                let lW = Int(lhs.stats["wickets"] ?? "") ?? 0
                let rW = Int(rhs.stats["wickets"] ?? "") ?? 0
                if lW != rW { return lW > rW }
                let lO = Double(lhs.stats["overs"] ?? "") ?? 0
                let rO = Double(rhs.stats["overs"] ?? "") ?? 0
                return lO > rO
            }
            return Array(sorted.prefix(2)).enumerated().map { idx, pair in
                makeBowler(from: pair.entry, stats: pair.stats, isBowling: false, fallbackIndex: idx)
            }
        }

        // 3. Fallback to latest commentary bowler / otherBowler.
        if !commBowlers.isEmpty {
            return Array(commBowlers.prefix(2)).enumerated().map { idx, bowler in
                let name = bowler.athlete?.displayName ?? bowler.athlete?.name ?? "Bowler"
                let parsedOvers = Self.splitOvers(bowler.overs ?? 0)
                return BowlerStat(
                    id: bowler.athlete?.id ?? "bowler-\(idx)",
                    name: name,
                    overs: parsedOvers.completed,
                    ballsInCurrentOver: parsedOvers.balls,
                    maidens: bowler.maidens ?? 0,
                    runsConceded: bowler.conceded ?? 0,
                    wickets: bowler.wickets ?? 0,
                    isBowling: idx == 0
                )
            }
        }

        // 4. Last-resort fallback to matchcards.
        let bowlingCards = cards.filter { $0.typeID == "12" }
        let selectedCard = bowlingCards.first(where: { $0.inningsNumber?.intValue == currentPeriod })
            ?? bowlingCards.max(by: { ($0.inningsNumber?.intValue ?? 0) < ($1.inningsNumber?.intValue ?? 0) })

        if let details = selectedCard?.playerDetails, !details.isEmpty {
            var ordered: [MatchCardPlayerDTO] = []
            if let activeID = activeBowlerID, let active = details.first(where: { $0.playerID == activeID }) {
                ordered.append(active)
            }
            if let otherID = otherBowlerID,
               otherID != activeBowlerID,
               let other = details.first(where: { $0.playerID == otherID }) {
                ordered.append(other)
            }

            let existingIDs = Set(ordered.compactMap(\.playerID))
            let remaining = details
                .filter { !existingIDs.contains($0.playerID ?? "") }
                .sorted {
                    let w0 = Int($0.wickets ?? "") ?? 0
                    let w1 = Int($1.wickets ?? "") ?? 0
                    if w0 != w1 { return w0 > w1 }
                    return (Double($0.overs ?? "") ?? 0) > (Double($1.overs ?? "") ?? 0)
                }

            for bowler in remaining where ordered.count < 2 {
                ordered.append(bowler)
            }

            return ordered.enumerated().map { idx, player in
                let id = player.playerID ?? "bowler-\(idx)"
                let parsedOvers = Self.splitOvers(Double(player.overs ?? "") ?? 0)
                let isActive = activeBowlerID != nil ? (id == activeBowlerID) : (idx == 0)
                return BowlerStat(
                    id: id,
                    name: player.playerName ?? "Bowler",
                    overs: parsedOvers.completed,
                    ballsInCurrentOver: parsedOvers.balls,
                    maidens: Int(player.maidens ?? "") ?? 0,
                    runsConceded: Int(player.conceded ?? "") ?? 0,
                    wickets: Int(player.wickets ?? "") ?? 0,
                    isBowling: isActive
                )
            }
        }

        return []
    }

    private static func parseSessionStatus(
        matchState: MatchState,
        isMultiDay: Bool,
        status: StatusDTO?,
        startDateString: String?
    ) -> SessionStatus {
        let desc = status?.type?.description ?? ""
        let detail = status?.type?.detail ?? ""
        let shortDetail = status?.type?.shortDetail ?? ""
        let sessionStr = status?.session ?? ""
        let summary = status?.summary ?? ""

        if matchState == .completed {
            let result = !summary.isEmpty ? summary : (!desc.isEmpty ? desc : "Final")
            return .matchEnded(result: result)
        }

        if matchState == .upcoming {
            if let date = Self.parseISODate(startDateString) {
                let formatter = DateFormatter()
                formatter.dateFormat = "EEE HH:mm"
                return .scheduled(startText: formatter.string(from: date))
            }
            let text = !shortDetail.isEmpty ? shortDetail : (!detail.isEmpty ? detail : "Scheduled")
            return .scheduled(startText: text)
        }

        let day = Self.extractDayNumber(from: "\(sessionStr) \(detail) \(desc) \(summary)") ?? (isMultiDay ? 1 : 0)
        let combined = "\(desc) \(detail) \(shortDetail) \(sessionStr)".lowercased()

        if combined.contains("stumps") || combined.contains("close of play") {
            return .stumps(day: day)
        }
        if combined.contains("lunch") {
            return .lunch(day: day)
        }
        if combined.contains("tea") {
            return .tea(day: day)
        }
        if combined.contains("drinks") {
            return .drinks(day: day)
        }
        if combined.contains("innings break") || combined.contains("between innings") {
            return .inningsBreak(day: day)
        }
        if combined.contains("rain") || combined.contains("wet") || combined.contains("delayed") {
            return .rainDelay(day: day)
        }
        if combined.contains("bad light") || combined.contains("light") {
            return .badLight(day: day)
        }

        if isMultiDay {
            let sessionNum = Self.extractSessionNumber(from: "\(sessionStr) \(detail)") ?? 1
            return .live(day: max(day, 1), session: sessionNum)
        }

        return .liveLimitedOvers
    }

    private static func extractDayNumber(from text: String) -> Int? {
        guard let range = text.range(of: #"Day\s+(\d+)"#, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        let match = text[range]
        let digits = match.filter(\.isNumber)
        return Int(digits)
    }

    private static func extractSessionNumber(from text: String) -> Int? {
        guard let range = text.range(of: #"Session\s+(\d+)"#, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        let match = text[range]
        let digits = match.filter(\.isNumber)
        return Int(digits)
    }

    private static func formatBadge(intlID: String, generalCard: String?, eventType: String?) -> String {
        switch intlID {
        case "1": return "TEST"
        case "2": return "ODI"
        case "3": return "T20I"
        case "8": return "W-TEST"
        case "9": return "W-ODI"
        case "10": return "W-T20I"
        default: break
        }

        let card = (generalCard ?? eventType ?? "").lowercased()
        if card.contains("test") { return "TEST" }
        if card.contains("first-class") { return "FC" }
        if card.contains("odi") { return "ODI" }
        if card.contains("t20i") { return "T20I" }
        if card.contains("t20") || card.contains("twenty20") { return "T20" }
        if card.contains("list a") || card.contains("other od") { return "LIST A" }
        return card.isEmpty ? "MATCH" : card.prefix(6).uppercased()
    }

    private static func teamCode(for competitor: CompetitorDTO) -> String {
        let raw = competitor.team?.abbreviation
            ?? competitor.team?.shortDisplayName
            ?? competitor.team?.displayName
            ?? "TBD"
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 5 {
            return trimmed.uppercased()
        }
        return String(trimmed.prefix(4)).uppercased()
    }

    private static func shortPlayerName(_ fullName: String) -> String {
        let parts = fullName.split(separator: " ")
        guard let last = parts.last else { return fullName }
        return String(last)
    }

    private static func splitOvers(_ overs: Double) -> (completed: Int, balls: Int) {
        let whole = max(0, Int(overs.rounded(.towardZero)))
        let fractional = Int(((overs - Double(whole)) * 10.0).rounded())
        let clampedBalls = min(max(fractional, 0), 5)
        return (whole, clampedBalls)
    }

    private static func parseISODate(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: string) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: string) { return date }
        // ESPN sometimes omits seconds: "2026-12-16T23:30Z"
        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.timeZone = TimeZone(secondsFromGMT: 0)
        fallback.dateFormat = "yyyy-MM-dd'T'HH:mm'Z'"
        return fallback.date(from: string)
    }
}

// MARK: - ESPN Site v2 Cricket DTOs

private struct ScorepanelResponse: Decodable, Sendable {
    let scores: [ScoreGroupDTO]?
}

private struct ScoreGroupDTO: Decodable, Sendable {
    let leagues: [LeagueDTO]?
    let events: [ScorepanelEvent]?
}

private struct LeagueDTO: Decodable, Sendable {
    let id: String?
    let name: String?
    let abbreviation: String?
}

private struct ScorepanelEvent: Decodable, Sendable {
    let id: String?
    let leagueId: String?
    let date: String?
    let name: String?
    let shortName: String?
    let description: String?
    let links: [LinkDTO]?
    let competitions: [CompetitionDTO]?
}

private struct LinkDTO: Decodable, Sendable {
    let href: String?
}

private struct CompetitionDTO: Decodable, Sendable {
    let id: String?
    let date: String?
    let description: String?
    let classInfo: MatchClassDTO?
    let venue: VenueDTO?
    let competitors: [CompetitorDTO]?
    let status: StatusDTO?
    let commentaries: FlexibleCommentaries?

    enum CodingKeys: String, CodingKey {
        case id, date, description, venue, competitors, status, commentaries
        case classInfo = "class"
    }
}

private struct MatchClassDTO: Decodable, Sendable {
    let internationalClassId: String?
    let generalClassCard: String?
    let eventType: String?
}

private struct VenueDTO: Decodable, Sendable {
    let fullName: String?
}

private struct CompetitorDTO: Decodable, Sendable {
    let id: String?
    let homeAway: String?
    let score: String?
    let team: TeamDTO?
    let linescores: [LineScoreDTO]?
}

private struct TeamDTO: Decodable, Sendable {
    let abbreviation: String?
    let displayName: String?
    let shortDisplayName: String?
}

private struct LineScoreDTO: Decodable, Sendable {
    let period: Int?
    let runs: Int?
    let wickets: Int?
    let overs: Double?
    let isBatting: Bool?
    let isCurrent: FlexibleBool?
    let description: String?
}

private struct StatusDTO: Decodable, Sendable {
    let period: Int?
    let session: String?
    let summary: String?
    let type: StatusTypeDTO?
}

private struct StatusTypeDTO: Decodable, Sendable {
    let description: String?
    let detail: String?
    let shortDetail: String?
    let state: String?
}

private struct SummaryResponse: Decodable, Sendable {
    let header: SummaryHeaderDTO?
    let matchcards: [MatchCardDTO]?
    let rosters: [RosterDTO]?
}

private struct RosterDTO: Decodable, Sendable {
    let roster: [RosterEntryDTO]?
}

private struct RosterEntryDTO: Decodable, Sendable {
    let active: FlexibleBool?
    let activeName: String?
    let athlete: RosterAthleteDTO?
    let linescores: [RosterLinescoreDTO]?
}

private struct RosterAthleteDTO: Decodable, Sendable {
    let id: String?
    let name: String?
    let lastName: String?
    let shortName: String?
    let displayName: String?
    let battingName: String?
}

private struct RosterLinescoreDTO: Decodable, Sendable {
    let period: FlexibleInt?
    let statistics: RosterStatisticsDTO?
}

private struct RosterStatisticsDTO: Decodable, Sendable {
    let categories: [RosterStatCategoryDTO]?
}

private struct RosterStatCategoryDTO: Decodable, Sendable {
    let name: String?
    let stats: [RosterStatDTO]?
}

private struct RosterStatDTO: Decodable, Sendable {
    let name: String?
    let value: FlexibleString?
    let displayValue: FlexibleString?
}

private struct SummaryHeaderDTO: Decodable, Sendable {
    let name: String?
    let shortName: String?
    let description: String?
    let links: [LinkDTO]?
    let competitions: [CompetitionDTO]?
}

private struct MatchCardDTO: Decodable, Sendable {
    let typeID: String?
    let inningsNumber: FlexibleInt?
    let teamName: String?
    let playerDetails: [MatchCardPlayerDTO]?
}

private struct MatchCardPlayerDTO: Decodable, Sendable {
    let playerID: String?
    let playerName: String?
    let dismissal: String?
    let runs: String?
    let ballsFaced: String?
    let fours: String?
    let sixes: String?
    let overs: String?
    let maidens: String?
    let conceded: String?
    let wickets: String?
    let economyRate: String?
}

private struct CommentaryDTO: Decodable, Sendable {
    let id: String?
    let period: Int?
    let preText: String?
    let text: String?
    let postText: String?
    let shortText: String?
    let scoreValue: Int?
    let sequence: Int?
    let sortOrder: Double?
    let boundary: Bool?
    let innings: CommentaryInningsDTO?
    let over: CommentaryOverDTO?
    let dismissal: CommentaryDismissalDTO?
    let batsman: CommentaryBatterDTO?
    let otherBatsman: CommentaryBatterDTO?
    let bowler: CommentaryBowlerDTO?
    let otherBowler: CommentaryBowlerDTO?
}

private struct CommentaryInningsDTO: Decodable, Sendable {
    let runs: FlexibleInt?
    let wickets: FlexibleInt?
    let balls: FlexibleInt?
}

private struct CommentaryOverDTO: Decodable, Sendable {
    let ball: Int?
    let balls: Int?
    let complete: Bool?
    let noBall: Int?
    let wide: Int?
    let legByes: Int?
    let byes: Int?
    let number: Int?
    let overs: Double?
}

private struct CommentaryDismissalDTO: Decodable, Sendable {
    let dismissal: Bool?
}

private struct CommentaryBatterDTO: Decodable, Sendable {
    let athlete: CommentaryAthleteDTO?
    let totalRuns: Int?
    let faced: Int?
    let fours: Int?
    let sixes: Int?
}

private struct CommentaryBowlerDTO: Decodable, Sendable {
    let athlete: CommentaryAthleteDTO?
    let overs: Double?
    let maidens: Int?
    let conceded: Int?
    let wickets: Int?
}

private struct CommentaryAthleteDTO: Decodable, Sendable {
    let id: String?
    let name: String?
    let shortName: String?
    let displayName: String?
}

/// Decodes ESPN `commentaries` whether returned as a keyed JSON object `{id: {...}}` or an array `[...]`.
private struct FlexibleCommentaries: Decodable, Sendable {
    let items: [CommentaryDTO]

    init(from decoder: Decoder) throws {
        if let dict = try? decoder.singleValueContainer().decode([String: CommentaryDTO].self) {
            self.items = Array(dict.values)
        } else if let array = try? decoder.singleValueContainer().decode([CommentaryDTO].self) {
            self.items = array
        } else {
            self.items = []
        }
    }
}

/// Decodes JSON fields that ESPN encodes inconsistently as `0`/`1`, `true`/`false`, or `"true"`/`"1"`.
private struct FlexibleBool: Decodable, Sendable {
    let boolValue: Bool

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let b = try? container.decode(Bool.self) {
            self.boolValue = b
        } else if let i = try? container.decode(Int.self) {
            self.boolValue = i != 0
        } else if let s = try? container.decode(String.self) {
            self.boolValue = s == "1" || s.lowercased() == "true"
        } else {
            self.boolValue = false
        }
    }
}

/// Decodes JSON integer fields that ESPN encodes inconsistently as `Int`, `Double`, or numeric `String`.
private struct FlexibleInt: Decodable, Sendable {
    let intValue: Int

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let i = try? container.decode(Int.self) {
            self.intValue = i
        } else if let s = try? container.decode(String.self), let i = Int(s) {
            self.intValue = i
        } else if let d = try? container.decode(Double.self) {
            self.intValue = Int(d)
        } else {
            self.intValue = 0
        }
    }
}

/// Decodes JSON scalar fields that ESPN encodes inconsistently as `String`, `Int`, `Double`, or `Bool`.
private struct FlexibleString: Decodable, Sendable {
    let stringValue: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let s = try? container.decode(String.self) {
            self.stringValue = s
        } else if let i = try? container.decode(Int.self) {
            self.stringValue = String(i)
        } else if let d = try? container.decode(Double.self) {
            self.stringValue = String(d)
        } else if let b = try? container.decode(Bool.self) {
            self.stringValue = b ? "true" : "false"
        } else {
            self.stringValue = ""
        }
    }
}
