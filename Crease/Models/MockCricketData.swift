import Foundation

enum MockCricketData {
    static let defaultPinnedMatchID = "ind-aus-3rd-test"

    /// Replacement batters brought to the crease when a wicket is simulated.
    static let benchBattersByTeam: [String: [(id: String, name: String, shortName: String)]] = [
        "IND": [
            ("ind-pant", "R. Pant", "Pant"),
            ("ind-jadeja", "R. Jadeja", "Jadeja"),
            ("ind-reddy", "N. Reddy", "Reddy"),
            ("ind-sundar", "W. Sundar", "Sundar"),
            ("ind-bumrah", "J. Bumrah", "Bumrah"),
            ("ind-siraj", "M. Siraj", "Siraj")
        ],
        "ENG": [
            ("eng-smith", "J. Smith", "Smith"),
            ("eng-woakes", "C. Woakes", "Woakes"),
            ("eng-atkinson", "G. Atkinson", "Atkinson"),
            ("eng-carse", "B. Carse", "Carse")
        ],
        "SA": [
            ("sa-stubbs", "T. Stubbs", "Stubbs"),
            ("sa-bedingham", "D. Bedingham", "Bedingham"),
            ("sa-verreynne", "K. Verreynne", "Verreynne"),
            ("sa-jansen", "M. Jansen", "Jansen")
        ]
    ]

    static func initialMatches(now: Date = Date()) -> [CricketMatch] {
        [
            CricketMatch(
                id: "ind-aus-3rd-test",
                leagueID: "mock-ind-aus",
                title: "IND vs AUS",
                seriesSubtitle: "3rd Test • MCG, Melbourne",
                formatBadge: "TEST",
                isInternational: true,
                matchState: .live,
                cricinfoURL: URL(string: "https://www.espncricinfo.com"),
                snapshot: MatchSnapshot(
                    matchID: "ind-aus-3rd-test",
                    battingTeamCode: "IND",
                    bowlingTeamCode: "AUS",
                    runs: 248,
                    wickets: 4,
                    completedOvers: 68,
                    ballsInOver: 2,
                    sessionStatus: .live(day: 2, session: 2),
                    batters: [
                        BatterStat(
                            id: "ind-kohli",
                            name: "V. Kohli",
                            shortName: "Kohli",
                            runs: 86,
                            balls: 142,
                            fours: 9,
                            sixes: 0,
                            isOnStrike: true
                        ),
                        BatterStat(
                            id: "ind-rahul",
                            name: "KL Rahul",
                            shortName: "Rahul",
                            runs: 41,
                            balls: 94,
                            fours: 5,
                            sixes: 0,
                            isOnStrike: false
                        )
                    ],
                    bowlers: [
                        BowlerStat(
                            id: "aus-cummins",
                            name: "P. Cummins",
                            overs: 16,
                            ballsInCurrentOver: 2,
                            maidens: 4,
                            runsConceded: 49,
                            wickets: 2,
                            isBowling: true
                        ),
                        BowlerStat(
                            id: "aus-lyon",
                            name: "N. Lyon",
                            overs: 21,
                            ballsInCurrentOver: 0,
                            maidens: 5,
                            runsConceded: 68,
                            wickets: 1,
                            isBowling: false
                        )
                    ],
                    recentBalls: [
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "1", kind: .runs),
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "4", kind: .four),
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "2", kind: .runs)
                    ],
                    currentOverBalls: [
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "4", kind: .four)
                    ],
                    situationText: "IND trail by 64 runs",
                    previousInnings: [
                        InningsSummary(
                            id: "aus-1",
                            teamCode: "AUS",
                            inningLabel: "1st Inn",
                            scoreText: "312"
                        )
                    ],
                    lastUpdated: now
                )
            ),
            CricketMatch(
                id: "eng-nz-2nd-test",
                leagueID: "mock-eng-nz",
                title: "ENG vs NZ",
                seriesSubtitle: "2nd Test • Basin Reserve, Wellington",
                formatBadge: "TEST",
                isInternational: true,
                matchState: .live,
                cricinfoURL: URL(string: "https://www.espncricinfo.com"),
                snapshot: MatchSnapshot(
                    matchID: "eng-nz-2nd-test",
                    battingTeamCode: "ENG",
                    bowlingTeamCode: "NZ",
                    runs: 312,
                    wickets: 6,
                    completedOvers: 89,
                    ballsInOver: 0,
                    sessionStatus: .tea(day: 3),
                    batters: [
                        BatterStat(
                            id: "eng-root",
                            name: "J. Root",
                            shortName: "Root",
                            runs: 118,
                            balls: 196,
                            fours: 12,
                            sixes: 0,
                            isOnStrike: true
                        ),
                        BatterStat(
                            id: "eng-stokes",
                            name: "B. Stokes",
                            shortName: "Stokes",
                            runs: 34,
                            balls: 58,
                            fours: 4,
                            sixes: 1,
                            isOnStrike: false
                        )
                    ],
                    bowlers: [
                        BowlerStat(
                            id: "nz-henry",
                            name: "M. Henry",
                            overs: 22,
                            ballsInCurrentOver: 0,
                            maidens: 6,
                            runsConceded: 64,
                            wickets: 3,
                            isBowling: true
                        ),
                        BowlerStat(
                            id: "nz-orourke",
                            name: "W. O'Rourke",
                            overs: 19,
                            ballsInCurrentOver: 0,
                            maidens: 3,
                            runsConceded: 72,
                            wickets: 2,
                            isBowling: false
                        )
                    ],
                    recentBalls: [
                        RecentBall(label: "1", kind: .runs),
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "2", kind: .runs),
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "•", kind: .dot)
                    ],
                    currentOverBalls: [],
                    situationText: "ENG lead by 142 runs",
                    previousInnings: [
                        InningsSummary(
                            id: "eng-1",
                            teamCode: "ENG",
                            inningLabel: "1st Inn",
                            scoreText: "280"
                        ),
                        InningsSummary(
                            id: "nz-1",
                            teamCode: "NZ",
                            inningLabel: "1st Inn",
                            scoreText: "450"
                        )
                    ],
                    lastUpdated: now
                )
            ),
            CricketMatch(
                id: "sa-pak-1st-test",
                leagueID: "mock-sa-pak",
                title: "SA vs PAK",
                seriesSubtitle: "1st Test • SuperSport Park, Centurion",
                formatBadge: "TEST",
                isInternational: true,
                matchState: .live,
                cricinfoURL: URL(string: "https://www.espncricinfo.com"),
                snapshot: MatchSnapshot(
                    matchID: "sa-pak-1st-test",
                    battingTeamCode: "SA",
                    bowlingTeamCode: "PAK",
                    runs: 142,
                    wickets: 2,
                    completedOvers: 41,
                    ballsInOver: 4,
                    sessionStatus: .rainDelay(day: 1),
                    batters: [
                        BatterStat(
                            id: "sa-markram",
                            name: "A. Markram",
                            shortName: "Markram",
                            runs: 67,
                            balls: 112,
                            fours: 9,
                            sixes: 1,
                            isOnStrike: true
                        ),
                        BatterStat(
                            id: "sa-bavuma",
                            name: "T. Bavuma",
                            shortName: "Bavuma",
                            runs: 28,
                            balls: 61,
                            fours: 3,
                            sixes: 0,
                            isOnStrike: false
                        )
                    ],
                    bowlers: [
                        BowlerStat(
                            id: "pak-abbas",
                            name: "M. Abbas",
                            overs: 13,
                            ballsInCurrentOver: 4,
                            maidens: 4,
                            runsConceded: 34,
                            wickets: 1,
                            isBowling: true
                        ),
                        BowlerStat(
                            id: "pak-naseem",
                            name: "Naseem Shah",
                            overs: 11,
                            ballsInCurrentOver: 0,
                            maidens: 2,
                            runsConceded: 41,
                            wickets: 1,
                            isBowling: false
                        )
                    ],
                    recentBalls: [
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "4", kind: .four),
                        RecentBall(label: "•", kind: .dot)
                    ],
                    currentOverBalls: [
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "•", kind: .dot),
                        RecentBall(label: "4", kind: .four),
                        RecentBall(label: "•", kind: .dot)
                    ],
                    situationText: "SA chose to bat • Covers on",
                    previousInnings: [],
                    lastUpdated: now
                )
            )
        ]
    }
}
