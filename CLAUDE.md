# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project scope

ClaudeStatus is a macOS menu bar app (SwiftUI `MenuBarExtra`, no Dock icon) that tracks
https://status.claude.com. The icon reacts only to the "claude.ai" and "Claude Code"
components. The icon is the Claude Code mascot (Clawd) drawn as a code-defined pixel
grid in StatusIconRenderer, in labelColor (white on a dark menu bar), with a status
dot badge at bottom right (green = operational, orange = degraded, red = major outage,
gray = unreachable or status not determinable). Clicking it opens a panel that re-renders the site's uptime section:
one card per visible service (chosen in the Settings window) with status label, 90 colored day-bars, uptime percentage, and
hover tooltips.

## Map

```
Makefile                 # every build, bundle, test and install step
Package.swift            # one executable target, macOS 14+, no dependencies
Resources/Info.plist     # bundle metadata (LSUIElement, version)
Sources/CLAUDE.md        # file-by-file map, icon rules, failure behavior
Sources/ClaudeStatus/    # app code; Views/ holds the panel
```

`build/`, `.build/` and `fixtures/` are generated and gitignored.

## Commands

```
make run                              # build, assemble+sign bundle, launch
make check                            # parser selftest against the live site
make check FIXTURE=fixtures/homepage.html   # selftest against a local fixture
make fixtures                         # download homepage.html, summary.json, uptime_showcase.json into fixtures/
make install                          # copy bundle to ~/Applications and launch
make clean                            # remove .build/, build/ and fixtures/
```

There is no XCTest: the machine has Command Line Tools only (no Xcode, no `xcodebuild`,
no asset catalogs). The regression test is the binary's `--selftest [file.html]` mode
(SelfTest.swift), wired to `make check`. Run it after any change to the parsing layer,
and run `make fixtures` first so a fixture-based run works offline. A fixture run reads
`uptime_showcase.json` from beside the HTML file and skips the summary API, so only a
live run covers the `summary.json` decode.

`make run` and `make install` kill every running ClaudeStatus process first, including
an installed copy.

Build is `swift build -c release` with `SDKROOT` pinned to the macOS 26.5 SDK (Makefile
`SDK` variable): the 27 SDK's SwiftUI `@State` macro needs a `SwiftUIMacros` plugin that
Command Line Tools do not ship, so building against it fails. The `.app` bundle (LSUIElement, ad-hoc codesign)
is assembled by the Makefile `app` target from `Resources/Info.plist`.

## Architecture: two data sources, on purpose

1. `GET /api/v2/summary.json` (official Statuspage API) - polled every 90s by
   StatusStore for the icon state and the per-component status labels.
2. `GET /` (homepage HTML) then `GET /uptime_showcase?components=<id>,...` - fetched
   on panel open (5 min TTL) and parsed by HomepageUptimeParser for the 90-day bars.
   The homepage lazy-loads its uptime section: each component has a
   `data-uptime-lazy="<id>"` placeholder, and the showcase endpoint returns JSON with
   `values` (uptimeValues: the exact displayed percentages), `components` (per-id SVG
   markup whose `<rect>` fills are the exact bar colors), and `timelines` (uptimeData:
   dates, outage seconds, incident names for tooltips). When the homepage has no
   placeholders, the parser reads the same three things inline from the HTML.

Do NOT switch the bars to `/uptime/{id}.json`: it only returns the current calendar
quarter, not the trailing 90 days, and ignores date-range params. The homepage (and its
showcase endpoint) is the only public source of the 90-day window. If `uptimeValues` ever disappears, the
fallback formula is `uptime = 1 - (m + 0.3*p) / (elapsed_days * 86400)` from
uptimeData's day-level outage seconds (documented in the parser).

Degradation is layered by design: summary.json alone renders name + status cards;
bars and tooltips are optional layers on top, and a tooltip failure never costs the bars.
Parser failures
must never propagate past StatusStore - a Statuspage template change should produce
status-only cards plus a header hint, not a crash. `make check` is the canary when
the site's markup changes.

Data flow: StatusAPIClient (fetch) -> HomepageUptimeParser (extract) ->
StatusStore (@MainActor @Observable; polling, TTL cache, iconState) ->
StatusIconRenderer (NSImage per IconState) + Views/ (panel).

## Conventions and constraints

- ASCII only in every file, no em-dashes (user requirement). Check before committing:
  `LC_ALL=C /usr/bin/grep -rn '[^[:print:][:space:]]' Sources Resources Makefile Package.swift *.md`
  must return nothing. Keep the full path: the system grep has no `-P`, and a `grep`
  shell wrapper can miss matches with this pattern. For this reason fetched fixtures are
  gitignored, never committed.
- Swift 6 language mode with strict concurrency; the design that keeps it clean is
  value-type models (Sendable structs), one `@MainActor` store, and a `Sendable`
  stateless client. Keep new code in that shape.
- Tracked components are matched by name ("claude.ai", "Claude Code") OR id
  (`rwppv331jlwc`, `yyzkbfz2thpt`) so either a rename or an id change alone does not
  break tracking.

## Gotchas

- The MenuBarExtra `.window` panel sizes to its content's ideal height. `ScrollView`
  (and other views without intrinsic height) collapse to zero there, so the card
  list's `ScrollView` is an overlay on four hidden placeholder cards that set the
  height. Test any panel layout change by actually opening the panel.
- The panel has one fixed height in every state. The window grows with its content but
  does not shrink with it, and `.fixedSize` does not fix that, so header, cards and
  footer must each keep a constant height: overlay or reserve space for anything that
  comes and goes.
- With "Always" show scroll bars (the automatic choice with some mice) the scroll bar
  takes 15 pt of the panel's width. Check width changes with both styles by passing
  `-AppleShowScrollBars Always` or `WhenScrolling` to the binary.
- `open` does not pass environment variables. Testing hooks must be run against the
  bundle binary directly:
  `CLAUDE_STATUS_FORCE_STATE=degraded build/ClaudeStatus.app/Contents/MacOS/ClaudeStatus`
  (values: operational|degraded|major|unknown), and `CLAUDE_STATUS_BASE_URL=http://...`
  to point every fetch at a mock server. Serve the mock from the root: any path in the
  base URL is dropped. The selftest honors this variable too.
- The bundle version lives in `Resources/Info.plist`; the User-Agent version in
  `StatusAPIClient.swift` is a separate literal. The macOS 14 minimum is set in both
  `Package.swift` and `Info.plist`.
- `--selftest` must run before AppKit starts (Main.swift dispatches it ahead of
  `ClaudeStatusApp.main()`); keep it that way or the selftest spawns a menu bar icon.
- The panel's `.task` runs on every open (window-style MenuBarExtra recreates its
  content view each time); the uptime TTL check lives there, not in a timer.
