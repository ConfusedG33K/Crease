# Crease

A lightweight, native macOS menu bar app for live cricket scores.

> **AI-Built Project Notice:** This app was built with AI using **Antigravity**. I created Crease to solve an issue I was running into myself—wanting a clean, low-energy native macOS menu bar tracker for live cricket—and since I don't know enough programming to build a macOS app from scratch, I used Antigravity to design and build it.

## Features

- **Glanceable Menu Bar Score & Over Ring:** Compact score (`AUS 245/4`) next to a dynamic 6+ dot over ring (automatically expands for wides and no-balls) that mirrors cleanly across multi-monitor macOS setups.
- **Live Match Event Pills:** Animated 4-second menu bar badges for **4s**, **6s**, **Wickets**, **Batting Milestones (50 / 100 / 150 / 200)**, and **DRS Reviews**.
- **Full Scorecard Popover:** Active crease batters, current and other-end bowlers, recent balls strip, previous innings chips, session/break pills, and a direct **Cricinfo ↗** link.
- **Smart Sorting & Filtering:**
  - Reorderable and hideable match categories (**Featured Tests**, **International Tests**, **ODIs**, **County Championship**, **T20Is**, **T20 Leagues**, **Other Domestic**).
  - **By Priority** or **Live First** sort modes.
  - **Associate Nations Toggle:** Optionally hide Associate-only internationals whenever other matches are on (while always keeping them searchable).
  - Instant search bar and **Live-only** filter pill.
- **Battery & Network Friendly:**
  - Adaptive polling (`15s` during live play, `60s` during breaks/idle), automatic pause on system/display sleep, and a one-click **Pause / Resume** button in the footer for zero network activity when no matches are on.
  - ~0% idle CPU usage.
- **Mock Event Simulator:** Built-in `Mock` mode in the popover footer to test every event animation without waiting for a live ball.
- **Launch at Login:** Optional native `SMAppService` startup toggle in Preferences.

## Installation (Homebrew)

Crease is available via [`ConfusedG33K/homebrew-tap`](https://github.com/ConfusedG33K/homebrew-tap):

```bash
brew install --cask ConfusedG33K/tap/crease
```

Or tap first:

```bash
brew tap ConfusedG33K/tap
brew install --cask crease
```

> **First Launch (Gatekeeper):** Because Crease is ad-hoc signed rather than notarized with a paid Apple Developer ID, macOS will block the first launch. After installing (or dragging `Crease.app` from `Crease-1.0.0.dmg` in [Releases](https://github.com/ConfusedG33K/Crease/releases)), allow it once via **System Settings → Privacy & Security → Open Anyway**, or run:
> ```bash
> xattr -cr /Applications/Crease.app
> ```

### Requirements

- macOS 15.0 (Sequoia) or later

## Building from Source

1. Clone the repository:
   ```bash
   git clone https://github.com/ConfusedG33K/Crease.git
   cd Crease
   ```
2. Open `Crease.xcodeproj` in Xcode and build/run the `Crease` scheme.

## Data Source

Live match data is fetched directly from ESPN's public Site v2 cricket JSON endpoints (`site.api.espn.com`), with direct links to full scorecards on ESPNcricinfo. No API keys or third-party proxy servers are required.

## License

[MIT](LICENSE)
