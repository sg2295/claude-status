import Dispatch
import Foundation

// Regression canary for the fragile HTML parsing layer, runnable without
// XCTest (Command Line Tools ship no test framework). Wired to `make check`.
enum SelfTest {
    static func runBlocking(arguments: [String]) -> Never {
        Task.detached {
            exit(await run(arguments: arguments))
        }
        dispatchMain()
    }

    static func run(arguments: [String]) async -> Int32 {
        var failures = await unitChecks()
        print(failures.isEmpty ? "Unit checks passed" : "Unit checks: \(failures.count) failing")
        do {
            let html: String
            let isFixture: Bool
            if let path = arguments.first(where: { $0.hasSuffix(".html") }) {
                print("Parsing fixture \(path)")
                html = try String(contentsOfFile: path, encoding: .utf8)
                isFixture = true
            } else {
                print("Fetching live homepage...")
                html = try await StatusAPIClient().fetchHomepageHTML()
                isFixture = false
            }

            // Lazy shape: the bars live in a separate uptime_showcase response,
            // read from uptime_showcase.json beside a fixture or fetched live.
            let uptime: [String: ComponentUptime]
            let lazyIDs = HomepageUptimeParser.parseLazyComponentIDs(html)
            if lazyIDs.isEmpty {
                print("Inline uptime data")
                uptime = try HomepageUptimeParser.assemble(html: html)
            } else if isFixture, let path = arguments.first(where: { $0.hasSuffix(".html") }) {
                let showcasePath = URL(fileURLWithPath: path)
                    .deletingLastPathComponent().appendingPathComponent("uptime_showcase.json")
                print("Lazy uptime data (\(lazyIDs.count) ids), parsing \(showcasePath.path)")
                uptime = try HomepageUptimeParser.assemble(showcase: Data(contentsOf: showcasePath))
            } else {
                print("Lazy uptime data (\(lazyIDs.count) ids), fetching uptime_showcase...")
                uptime = try HomepageUptimeParser.assemble(
                    showcase: await StatusAPIClient().fetchUptimeShowcase(componentIDs: lazyIDs))
            }
            for (id, componentUptime) in uptime.sorted(by: { $0.key < $1.key }) {
                let bars = componentUptime.bars
                let eventDays = bars.filter { !$0.eventNames.isEmpty }.count
                let datedBars = bars.filter { $0.date != nil }.count
                print("  \(sanitized(id)): bars=\(bars.count) dated=\(datedBars) eventDays=\(eventDays) ninety=\(componentUptime.ninetyDayPercent)")
                if bars.count != 90 {
                    failures.append("\(sanitized(id)): expected 90 bars, got \(bars.count)")
                }
                if !(0...100).contains(componentUptime.ninetyDayPercent) {
                    failures.append("\(sanitized(id)): implausible ninety value \(componentUptime.ninetyDayPercent)")
                }
            }
            if uptime.count < 3 {
                failures.append("only \(uptime.count) components parsed")
            }

            if !isFixture {
                let summary = try await StatusAPIClient().fetchSummary()
                print("Summary: \(sanitized(summary.status.description))")
                for component in summary.components where component.showcase {
                    print("  \(sanitized(component.name)): \(component.status.rawValue)")
                }
                if summary.components.isEmpty {
                    failures.append("summary has no components")
                }
            }

            guard failures.isEmpty else {
                print("SELFTEST FAIL")
                failures.forEach { print("  - \($0)") }
                return 1
            }
            print("SELFTEST PASS")
            return 0
        } catch {
            print("SELFTEST FAIL: \(error)")
            return 1
        }
    }

    // Remote-origin strings (component names, incident text) are printed to
    // the terminal here; anything outside printable ASCII could smuggle
    // terminal escape sequences, so it is replaced with "?".
    static func sanitized(_ s: String) -> String {
        String(s.unicodeScalars.map { scalar in
            (32...126).contains(scalar.value) ? Character(scalar) : "?"
        })
    }

    // MARK: - Unit checks

    // Pure-logic checks for the hardening layer, run before the parse so a
    // network failure cannot skip them.
    private static func unitChecks() async -> [String] {
        var failures: [String] = []
        let defaultBase = "https://status.claude.com"

        if StatusAPIClient.resolveBaseURL(nil).absoluteString != defaultBase {
            failures.append("resolveBaseURL(nil) should be the default base")
        }
        if StatusAPIClient.resolveBaseURL("").absoluteString != defaultBase {
            failures.append("resolveBaseURL(empty) should fall back, not crash")
        }
        if StatusAPIClient.resolveBaseURL("not a url").absoluteString != defaultBase {
            failures.append("resolveBaseURL(garbage) should fall back to the default base")
        }
        if StatusAPIClient.resolveBaseURL("http://localhost:8080").absoluteString != "http://localhost:8080" {
            failures.append("resolveBaseURL should honor an http mock override")
        }

        switch await collectResult(byteCount: 10, limit: 100) {
        case .success(let data) where data.count == 10: break
        default: failures.append("collect should pass a 10-byte stream through a 100-byte limit")
        }
        switch await collectResult(byteCount: 101, limit: 100) {
        case .failure: break
        default: failures.append("collect should throw when the stream exceeds the limit")
        }

        let lazyHTML = #"<div data-uptime-lazy="abc1"></div><div data-uptime-lazy="x y"></div><div data-uptime-lazy="abc1"></div><div data-uptime-lazy="def2"></div>"#
        if HomepageUptimeParser.parseLazyComponentIDs(lazyHTML) != ["abc1", "def2"] {
            failures.append("parseLazyComponentIDs should dedupe and reject non [a-z0-9] ids")
        }

        failures += showcaseDecodeChecks()
        failures += iconStateChecks()
        failures += visibilityChecks()

        if sanitized("claude.ai: OK") != "claude.ai: OK" {
            failures.append("sanitized should keep printable ASCII unchanged")
        }
        if sanitized("a\u{1B}[31mb") != "a?[31mb" {
            failures.append("sanitized should replace the ESC control character")
        }
        return failures
    }

    // A malformed timelines entry must cost only its own component's tooltips.
    private static func showcaseDecodeChecks() -> [String] {
        func rects(_ id: String) -> String {
            (0..<90).map { "<rect class='uptime-day component-\(id) day-\($0)' fill=\"#2fcc66\">" }.joined()
        }
        func days(eventName: Any) -> [String: Any] {
            let day: [String: Any] = ["date": "2026-01-01", "related_events": [["name": eventName, "code": "x"]]]
            return ["days": Array(repeating: day, count: 90)]
        }
        func assemble(timelines: Any) -> [String: ComponentUptime]? {
            let values = ["good1", "bad2"].map { ["component": $0, "ninety": 99.5, "sixty": 99.5, "thirty": 99.5] as [String: Any] }
            let object: [String: Any] = [
                "components": ["good1": rects("good1"), "bad2": rects("bad2")],
                "timelines": timelines,
                "values": values,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
            return try? HomepageUptimeParser.assemble(showcase: data)
        }

        var failures: [String] = []
        let mixed = assemble(timelines: ["good1": days(eventName: "Incident"), "bad2": days(eventName: NSNull())])
        if mixed?["bad2"]?.bars.count != 90 {
            failures.append("a malformed timelines entry should not drop that component's bars")
        }
        if mixed?["bad2"]?.bars.first?.date != nil {
            failures.append("a malformed timelines entry should yield bars without tooltips")
        }
        if mixed?["good1"]?.bars.first?.eventNames != ["Incident"] {
            failures.append("a malformed timelines entry should not affect other components' tooltips")
        }
        if assemble(timelines: "garbage")?.count != 2 {
            failures.append("a timelines value of the wrong type should not drop the bars")
        }
        return failures
    }

    private static func iconStateChecks() -> [String] {
        func component(_ name: String, _ status: ComponentStatus, id: String = "x") -> Component {
            Component(id: id, name: name, status: status, position: 1, showcase: true)
        }
        let cases: [(String, [Component], IconState)] = [
            ("no components", [], .unknown),
            ("no tracked component", [component("Other", .operational)], .unknown),
            ("tracked operational", [component("claude.ai", .operational), component("Claude Code", .operational)], .operational),
            ("tracked by id after a rename", [component("Renamed", .majorOutage, id: "rwppv331jlwc")], .major),
            ("untracked outage", [component("claude.ai", .operational), component("Other", .majorOutage)], .operational),
            ("unrecognized status", [component("claude.ai", .operational), component("Claude Code", .unknown)], .unknown),
            ("maintenance", [component("claude.ai", .underMaintenance)], .degraded),
            ("degraded beside unrecognized", [component("claude.ai", .unknown), component("Claude Code", .partialOutage)], .degraded),
            ("major beside unrecognized", [component("claude.ai", .unknown), component("Claude Code", .majorOutage)], .major),
        ]
        return cases.compactMap { name, components, expected in
            let actual = StatusStore.iconState(for: components)
            return actual == expected ? nil : "iconState (\(name)): expected \(expected), got \(actual)"
        }
    }

    private static func visibilityChecks() -> [String] {
        let components = ["a1", "b2", "c3"].map {
            Component(id: $0, name: $0, status: .operational, position: 1, showcase: true)
        }
        let cases: [(String, Set<String>, [String])] = [
            ("nothing hidden", [], ["a1", "b2", "c3"]),
            ("one hidden", ["b2"], ["a1", "c3"]),
            ("all hidden", ["a1", "b2", "c3"], []),
            ("hidden id absent from the page", ["gone"], ["a1", "b2", "c3"]),
        ]
        return cases.compactMap { name, hidden, expected in
            let actual = StatusStore.visibleComponents(components, hiding: hidden).map(\.id)
            return actual == expected ? nil : "visibleComponents (\(name)): expected \(expected), got \(actual)"
        }
    }

    private static func collectResult(byteCount: Int, limit: Int) async -> Result<Data, any Error> {
        let stream = AsyncStream<UInt8> { continuation in
            for _ in 0..<byteCount { continuation.yield(0x41) }
            continuation.finish()
        }
        do {
            return .success(try await StatusAPIClient.collect(stream, limit: limit, url: "unit-check"))
        } catch {
            return .failure(error)
        }
    }
}
