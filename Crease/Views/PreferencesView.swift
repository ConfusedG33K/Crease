import SwiftUI

/// Inline preferences view rendered inside the popover for customizing match sort priority,
/// hiding unwanted categories (e.g., domestic first-class), and toggling Launch at Login.
struct PreferencesView: View {
    let store: CricketScoreStore
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                Button {
                    onDone()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Scorecard")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)

                Spacer()

                Text("Preferences")
                    .font(.system(size: 12, weight: .semibold))

                Spacer()

                Button("Reset") {
                    withAnimation(.snappy(duration: 0.2)) {
                        store.resetSortPreferences()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }

            Divider()

            // Sort Strategy
            VStack(alignment: .leading, spacing: 5) {
                Text("SORT STRATEGY")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)

                HStack(spacing: 4) {
                    ForEach(MatchSortMode.allCases, id: \.self) { mode in
                        let selected = store.sortPreferences.sortMode == mode
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                store.setSortMode(mode)
                            }
                        } label: {
                            Text(mode.rawValue)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .foregroundStyle(selected ? .primary : .secondary)
                                .background(
                                    selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(
                                            selected ? Color.accentColor.opacity(0.45) : Color.clear,
                                            lineWidth: 1
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text(
                    store.sortPreferences.sortMode == .categoryPriority
                        ? "Follows your category priority order first (live → upcoming → final within each)."
                        : "Shows live matches from enabled categories first, sorted by your priority order."
                )
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            }

            // Reorderable Category Priority List
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("CATEGORY PRIORITY")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.5)
                    Spacer()
                    Text("Toggle or reorder")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }

                VStack(spacing: 4) {
                    let order = store.sortPreferences.categoryOrder
                    ForEach(Array(order.enumerated()), id: \.element.id) { index, category in
                        CategoryPriorityRow(
                            category: category,
                            rank: index + 1,
                            isVisible: store.sortPreferences.isVisible(category),
                            canMoveUp: index > 0,
                            canMoveDown: index < order.count - 1,
                            onToggleVisibility: {
                                withAnimation(.snappy(duration: 0.2)) {
                                    store.toggleCategoryVisibility(category)
                                }
                            },
                            onMoveUp: {
                                withAnimation(.snappy(duration: 0.2)) {
                                    store.moveCategory(at: index, offset: -1)
                                }
                            },
                            onMoveDown: {
                                withAnimation(.snappy(duration: 0.2)) {
                                    store.moveCategory(at: index, offset: 1)
                                }
                            }
                        )
                    }
                }
            }

            Divider()

            // General
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle(isOn: Binding(
                        get: { store.sortPreferences.includeAssociates },
                        set: { newValue in
                            withAnimation(.snappy(duration: 0.2)) {
                                store.setIncludeAssociates(newValue)
                            }
                        }
                    )) {
                        HStack(spacing: 6) {
                            Image(systemName: "globe")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("Always Show Associate Nations")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                    Text("When off, Associate matches only appear if nothing else is on (always searchable).")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }

                Toggle(isOn: Binding(
                    get: { store.isLaunchAtLoginEnabled },
                    set: { store.setLaunchAtLogin($0) }
                )) {
                    HStack(spacing: 6) {
                        Image(systemName: "power")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("Launch Crease at Login")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
            }
        }
    }
}

private struct CategoryPriorityRow: View {
    let category: MatchCategory
    let rank: Int
    let isVisible: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onToggleVisibility: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            Button(action: onToggleVisibility) {
                Image(systemName: isVisible ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(isVisible ? Color.accentColor : .secondary.opacity(0.5))
            }
            .buttonStyle(.plain)
            .help(isVisible ? "Hide \(category.displayName)" : "Show \(category.displayName)")

            Image(systemName: category.systemImage)
                .font(.system(size: 10.5))
                .foregroundStyle(isVisible ? .secondary : .tertiary)
                .frame(width: 14)

            VStack(alignment: .leading, spacing: 0.5) {
                Text(category.displayName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isVisible ? .primary : .secondary)
                    .lineLimit(1)
                Text(category.subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                Button(action: onMoveUp) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9.5, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .foregroundStyle(canMoveUp ? .secondary : .quaternary)
                        .background(Color.primary.opacity(canMoveUp ? 0.06 : 0.02), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .disabled(!canMoveUp)

                Button(action: onMoveDown) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .foregroundStyle(canMoveDown ? .secondary : .quaternary)
                        .background(Color.primary.opacity(canMoveDown ? 0.06 : 0.02), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .disabled(!canMoveDown)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            Color.primary.opacity(isVisible ? 0.045 : 0.02),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .opacity(isVisible ? 1.0 : 0.65)
    }
}
