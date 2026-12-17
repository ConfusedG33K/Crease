import SwiftUI

/// Interactive simulator controls for testing menu bar animations and snapshot diffing in Mock mode.
struct SimulatorControlView: View {
    let store: CricketScoreStore

    private var isStumps: Bool {
        store.pinnedSnapshot?.sessionStatus.isStumps == true
    }

    private var isAllOut: Bool {
        (store.pinnedSnapshot?.wickets ?? 0) >= 10
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Mock Event Simulator", systemImage: "wand.and.stars")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    store.resetMockData()
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6)
                ],
                spacing: 6
            ) {
                SimulatorActionButton(
                    title: "+1 Run",
                    tint: .primary,
                    fillOpacity: 0.08,
                    isDisabled: isAllOut
                ) {
                    store.simulateSingleRun()
                }

                SimulatorActionButton(
                    title: "FOUR",
                    tint: Color(red: 0.10, green: 0.68, blue: 0.36),
                    fillOpacity: 0.16,
                    isDisabled: isAllOut
                ) {
                    store.simulateFour()
                }

                SimulatorActionButton(
                    title: "SIX",
                    tint: Color(red: 0.56, green: 0.28, blue: 0.88),
                    fillOpacity: 0.16,
                    isDisabled: isAllOut
                ) {
                    store.simulateSix()
                }

                SimulatorActionButton(
                    title: "WICKET",
                    tint: Color(red: 0.88, green: 0.18, blue: 0.22),
                    fillOpacity: 0.16,
                    isDisabled: isAllOut
                ) {
                    store.simulateWicket()
                }

                SimulatorActionButton(
                    title: "100*",
                    tint: Color(red: 0.84, green: 0.54, blue: 0.06),
                    fillOpacity: 0.18,
                    isDisabled: isAllOut
                ) {
                    store.simulateCentury()
                }

                SimulatorActionButton(
                    title: "DRS",
                    tint: Color(red: 0.06, green: 0.56, blue: 0.92),
                    fillOpacity: 0.18,
                    isDisabled: isAllOut
                ) {
                    store.simulateDRS()
                }

                SimulatorActionButton(
                    title: "WIDE",
                    tint: Color(red: 0.86, green: 0.64, blue: 0.06),
                    fillOpacity: 0.16,
                    isDisabled: isAllOut
                ) {
                    store.simulateWide()
                }

                SimulatorActionButton(
                    title: "NO BALL",
                    tint: Color(red: 0.88, green: 0.42, blue: 0.10),
                    fillOpacity: 0.16,
                    isDisabled: isAllOut
                ) {
                    store.simulateNoBall()
                }

                SimulatorActionButton(
                    title: isStumps ? "RESUME" : "STUMPS",
                    tint: .orange,
                    fillOpacity: 0.16,
                    isDisabled: false
                ) {
                    store.simulateStumps()
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct SimulatorActionButton: View {
    let title: String
    let tint: Color
    let fillOpacity: Double
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .foregroundStyle(isDisabled ? .secondary : tint)
                .background(
                    tint.opacity(isDisabled ? 0.05 : fillOpacity),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(tint.opacity(isDisabled ? 0.1 : 0.28), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}
