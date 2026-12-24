# Sources map

One executable target, no dependencies. This file sits above `ClaudeStatus/` because
SwiftPM warns about unhandled `.md` files inside a target directory: do not add a
CLAUDE.md under `Sources/ClaudeStatus/`.

## Files (`ClaudeStatus/`)

| File | Owns |
|------|------|
| `Main.swift` | `@main`; dispatches `--selftest` before AppKit starts |
| `ClaudeStatusApp.swift` | `MenuBarExtra` and `Settings` scenes, owns the single `StatusStore` |
| `StatusStore.swift` | All mutable state: polling, wake refresh, uptime TTL, `iconState`, tracked components, hidden services, `CLAUDE_STATUS_FORCE_STATE` |
| `StatusAPIClient.swift` | All networking: 3 endpoints, 15s request timeout, 8 MB response cap, `CLAUDE_STATUS_BASE_URL` |
| `HomepageUptimeParser.swift` | Lazy and inline uptime extraction, merged into `ComponentUptime` |
| `Models.swift` | Wire models (`Summary`, `UptimeShowcase`, ...) and view models (`ComponentUptime`, `DayBar` with tooltip text) |
| `SelfTest.swift` | Unit checks, then an end-to-end parse of a fixture or the live site |
| `StatusIconRenderer.swift` | Clawd pixel grid + status dot, one cached `NSImage` per `IconState` |
| `Views/StatusPanelView.swift` | Fixed-height panel: header, scrolling card list, footer, launch-at-login toggle |
| `Views/SettingsView.swift` | Settings window: one visibility switch per service, plus the button that opens it |
| `Views/ComponentCardView.swift` | One service card, the same height with or without bars |
| `Views/UptimeBarsView.swift` | The day-bars with `.help` tooltips |
| `Views/ColorHex.swift` | `Color(hex:)`, plus status and page-indicator labels/colors |

## Icon state rules (`StatusStore.iconState`)

First match wins:

1. Forced state, if set. It affects the icon only; the panel still shows fetched data.
2. No summary yet, or 3 consecutive summary failures -> `unknown` (gray).
3. Any tracked component in `major_outage` -> `major`.
4. Any tracked component degraded, partially out, or under maintenance -> `degraded`.
5. No component matches the tracked names or ids, or a tracked one has an unrecognized
   status -> `unknown`.
6. Otherwise `operational`. One tracked component missing while the other matches is
   not detected.

The panel header dot uses the page-wide `status.indicator`, not the tracked
components, so it can legitimately differ from the icon.

## Visible services

Hidden component ids are stored in `UserDefaults` under `hiddenComponentIDs`, so a
service added to the status page is visible by default. Hiding a service affects only
its panel card; the icon and the header dot ignore it.

The card area always fits exactly four cards (`StatusPanelView.cardsInView`). More
services scroll; fewer leave empty space below the cards. The loading and "No services
selected" states are centered in the same area.

## Failure behavior

| Failure | Result |
|---------|--------|
| Summary, before any success | Panel stays on "Loading status..." with a spinner |
| Summary, after a success | Panel keeps the last data; only the "Updated" time shows its age |
| Uptime, nothing cached | Status-only cards plus header hint |
| Uptime, bars cached | Old bars stay, no hint |
| One component without 85-95 rects | That card alone loses its bars |
| Day count differs from rect count | That card keeps bars, loses tooltips |
| Bad `timelines` entry, lazy shape | That card keeps bars, loses tooltips |
| Bad `uptimeData`, inline shape | All cards keep bars, lose tooltips |

## When changing things

- New status value: add it to `ComponentStatus` (Models), then `label` and `color`
  (ColorHex), and check `iconState`. Unrecognized values decode to `.unknown`.
- New fetch: go through `StatusAPIClient.get`, which enforces the status check and
  size cap.
- New pure logic: add a check to `SelfTest.unitChecks()`. It runs before any network
  or file access. Pass remote strings through `sanitized` before printing them.
- Lazy ids are restricted to `[a-z0-9]+` because they are placed in a URL unescaped.
- Bar colors come from the site's markup; `Color(hex:)` handles 3 and 6 digit hex and
  the bar falls back to gray for anything else.
