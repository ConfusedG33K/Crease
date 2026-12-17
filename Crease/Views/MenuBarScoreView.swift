import SwiftUI

/// Fixed-width, compact SwiftUI view rendered at Retina resolution into `NSStatusBarButton.image`.
/// Using image rendering keeps animations crisp while allowing macOS to mirror the status item
/// across all displays simultaneously and avoiding `NSHostingView`-in-`NSStatusBarButton` layout recursion.
struct MenuBarScoreView: View {
    static let fixedWidth: CGFloat = 76
    static let fixedHeight: CGFloat = 22

    let snapshot: MatchSnapshot?
    let activeAlert: MatchEvent?
    let alertElapsed: Double
    let alertDuration: Double
    let isDarkAppearance: Bool

    var body: some View {
        ZStack {
            if let alert = activeAlert {
                EventAlertPillView(
                    event: alert,
                    elapsed: alertElapsed,
                    duration: alertDuration
                )
            } else if let snapshot {
                CompactScoreIconView(
                    snapshot: snapshot,
                    isDark: isDarkAppearance
                )
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "sportscourt")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("LIVE")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.3)
                }
                .foregroundStyle(isDarkAppearance ? .white : .black)
            }
        }
        .frame(width: Self.fixedWidth, height: Self.fixedHeight)
        .environment(\.colorScheme, isDarkAppearance ? .dark : .light)
    }
}

private struct CompactScoreIconView: View {
    let snapshot: MatchSnapshot
    let isDark: Bool

    private var primaryInk: Color {
        isDark ? .white : .black
    }

    private var subtitleInk: Color {
        isDark ? Color.white.opacity(0.94) : Color.black.opacity(0.84)
    }

    private var shadowColor: Color {
        isDark ? Color.black.opacity(0.5) : .clear
    }

    private var isUpcomingEmpty: Bool {
        if case .scheduled = snapshot.sessionStatus, snapshot.totalBalls == 0, snapshot.runs == 0 {
            return true
        }
        return false
    }

    var body: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: -1) {
                HStack(spacing: 2.5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 4.5, height: 4.5)

                    Text(snapshot.battingTeamCode)
                        .font(.system(size: 8, weight: .bold))
                        .tracking(0.25)
                        .foregroundStyle(subtitleInk)
                        .lineLimit(1)
                }

                Text(snapshot.wicketsScoreText)
                    .font(.system(size: isUpcomingEmpty ? 9.5 : 11, weight: .bold))
                    .foregroundStyle(primaryInk)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .shadow(color: shadowColor, radius: 1, y: 0.5)

            OverProgressRingView(
                completedOvers: snapshot.completedOvers,
                currentOverBalls: snapshot.currentOverBalls,
                totalDots: snapshot.totalDotsInCurrentOver,
                inkColor: primaryInk,
                isDark: isDark
            )
            .opacity(isUpcomingEmpty ? 0.45 : 1.0)
            .shadow(color: shadowColor, radius: 1, y: 0.5)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statusDotColor: Color {
        switch snapshot.sessionStatus {
        case .live, .liveLimitedOvers:
            return Color(red: 0.22, green: 0.90, blue: 0.48)
        case .rainDelay, .badLight:
            return Color(red: 0.35, green: 0.76, blue: 1.0)
        case .stumps, .tea, .lunch, .drinks, .inningsBreak:
            return Color(red: 1.0, green: 0.65, blue: 0.18)
        case .scheduled:
            return Color(red: 0.48, green: 0.70, blue: 1.0)
        case .matchEnded:
            return isDark ? Color.white.opacity(0.65) : Color.black.opacity(0.45)
        }
    }
}

/// Compact 20×20 circular indicator showing the over number encircled by 6 ball dots
/// (dynamically expanding to 7, 8, etc. when wides or no-balls occur) that change color per delivery.
private struct OverProgressRingView: View {
    let completedOvers: Int
    let currentOverBalls: [RecentBall]
    let totalDots: Int
    let inkColor: Color
    let isDark: Bool

    private let ringSize: CGFloat = 20
    private let dotRadius: CGFloat = 8.4

    private var displayedDotCount: Int {
        min(max(totalDots, 6), 12)
    }

    private var bowledDotDiameter: CGFloat {
        switch displayedDotCount {
        case ...6: return 2.8
        case 7...8: return 2.5
        default: return 2.1
        }
    }

    private var unbowledDotDiameter: CGFloat {
        switch displayedDotCount {
        case ...6: return 2.1
        case 7...8: return 1.85
        default: return 1.6
        }
    }

    var body: some View {
        ZStack {
            ForEach(0..<displayedDotCount, id: \.self) { index in
                let ball = index < currentOverBalls.count ? currentOverBalls[index] : nil
                let stepDegrees = 360.0 / Double(displayedDotCount)
                let angle = (Double(index) * stepDegrees - 90.0) * .pi / 180.0
                let xOffset = CGFloat(cos(angle)) * dotRadius
                let yOffset = CGFloat(sin(angle)) * dotRadius
                let diameter = ball != nil ? bowledDotDiameter : unbowledDotDiameter

                Circle()
                    .fill(dotColor(for: ball))
                    .frame(width: diameter, height: diameter)
                    .offset(x: xOffset, y: yOffset)
            }

            Text("\(completedOvers)")
                .font(.system(size: 7.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(inkColor)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: 12)
        }
        .frame(width: ringSize, height: ringSize)
    }

    private func dotColor(for ball: RecentBall?) -> Color {
        guard let ball else {
            return isDark ? Color.white.opacity(0.30) : Color.black.opacity(0.24)
        }

        switch ball.kind {
        case .dot:
            return isDark ? Color.white.opacity(0.95) : Color.black.opacity(0.82)
        case .runs, .extra:
            return Color(red: 0.34, green: 0.80, blue: 1.0)
        case .four:
            return Color(red: 0.20, green: 0.90, blue: 0.46)
        case .six:
            return Color(red: 0.78, green: 0.45, blue: 1.0)
        case .wicket:
            return Color(red: 1.0, green: 0.28, blue: 0.30)
        case .wide:
            return Color(red: 1.0, green: 0.82, blue: 0.18)
        case .noBall:
            return Color(red: 1.0, green: 0.54, blue: 0.16)
        }
    }
}

private struct EventAlertPillView: View {
    let event: MatchEvent
    let elapsed: Double
    let duration: Double

    /// Smooth fade-in and fade-out envelope for the 4-second alert.
    private var envelope: Double {
        let fadeIn = min(max(elapsed / 0.22, 0), 1)
        let remaining = max(duration - elapsed, 0)
        let fadeOut = min(max(remaining / 0.24, 0), 1)
        return min(fadeIn, fadeOut)
    }

    /// Oscillating pulse factor in 0...1 driven by elapsed time.
    private var pulseWave: Double {
        let frequency: Double = {
            switch event.kind {
            case .wicket:
                return 2.4
            case .drs:
                return 2.0
            default:
                return 1.35
            }
        }()
        return 0.5 + 0.5 * sin(elapsed * .pi * 2.0 * frequency)
    }

    private var pillScale: CGFloat {
        let entryScale = 0.88 + 0.12 * envelope
        let pulseBoost: Double = {
            switch event.kind {
            case .wicket:
                return 0.99 + 0.03 * pulseWave
            case .drs:
                return 0.98 + 0.04 * pulseWave
            default:
                return 0.97 + 0.05 * pulseWave
            }
        }()
        return CGFloat(entryScale * pulseBoost)
    }

    private var pillOpacity: Double {
        let flashFactor: Double = {
            switch event.kind {
            case .wicket:
                return 0.68 + 0.32 * pulseWave
            case .drs:
                return 0.78 + 0.22 * pulseWave
            default:
                return 1.0
            }
        }()
        return envelope * flashFactor
    }

    var body: some View {
        Group {
            switch event.kind {
            case .four:
                Text("4!")
                    .font(.system(size: 12, weight: .heavy))
                    .monospacedDigit()
            case .six:
                Text("6!")
                    .font(.system(size: 12, weight: .heavy))
                    .monospacedDigit()
            case .wicket:
                HStack(spacing: 3) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 8.5, weight: .bold))
                    Text("WICKET!")
                        .font(.system(size: 9, weight: .heavy))
                        .tracking(0.15)
                        .lineLimit(1)
                }
            case .milestone(let batterShortName, let milestone, let currentRuns):
                VStack(spacing: -1.5) {
                    Text("\(milestone >= 100 ? "💯" : "★") \(currentRuns)*")
                        .font(.system(size: 8.5, weight: .heavy))
                        .monospacedDigit()
                        .lineLimit(1)
                    Text(batterShortName)
                        .font(.system(size: 7.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(1)
                }
            case .drs:
                HStack(spacing: 3) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("DRS")
                        .font(.system(size: 10.5, weight: .heavy))
                        .tracking(0.6)
                        .lineLimit(1)
                }
            }
        }
        .foregroundStyle(.white)
        .frame(width: MenuBarScoreView.fixedWidth - 6, height: MenuBarScoreView.fixedHeight - 3)
        .background(pillBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(.white.opacity(0.16 + 0.36 * pulseWave), lineWidth: 0.75)
        )
        .scaleEffect(pillScale)
        .opacity(pillOpacity)
    }

    private var pillBackground: LinearGradient {
        switch event.kind {
        case .four:
            LinearGradient(
                colors: [
                    Color(red: 0.11, green: 0.72, blue: 0.38),
                    Color(red: 0.06, green: 0.56, blue: 0.30)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .six:
            LinearGradient(
                colors: [
                    Color(red: 0.54, green: 0.24, blue: 0.88),
                    Color(red: 0.86, green: 0.58, blue: 0.12)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        case .wicket:
            LinearGradient(
                colors: [
                    Color(red: 0.90, green: 0.17, blue: 0.22),
                    Color(red: 0.72, green: 0.08, blue: 0.14)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .milestone:
            LinearGradient(
                colors: [
                    Color(red: 0.84, green: 0.56, blue: 0.08),
                    Color(red: 0.68, green: 0.39, blue: 0.05)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .drs:
            LinearGradient(
                colors: [
                    Color(red: 0.04, green: 0.60, blue: 0.94),
                    Color(red: 0.25, green: 0.22, blue: 0.86)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}
