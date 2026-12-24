import AppKit
import Foundation
import Observation

enum IconState: String, Sendable {
    case operational
    case degraded
    case major
    case unknown
}

@MainActor @Observable
final class StatusStore {
    private(set) var summary: Summary?
    private(set) var summaryFetchedAt: Date?
    private(set) var uptime: [String: ComponentUptime] = [:]
    private(set) var uptimeFetchedAt: Date?
    private(set) var uptimeError: String?
    private(set) var consecutiveFailures = 0
    private(set) var isRefreshing = false

    // Hidden ids are stored rather than visible ones, so a service added to the
    // status page shows up by default.
    private(set) var hiddenComponentIDs = Set(
        UserDefaults.standard.stringArray(forKey: hiddenComponentIDsKey) ?? []
    )
    private static let hiddenComponentIDsKey = "hiddenComponentIDs"

    private let client = StatusAPIClient()

    // Testing hook: CLAUDE_STATUS_FORCE_STATE=operational|degraded|major|unknown
    private let forcedState = ProcessInfo.processInfo
        .environment["CLAUDE_STATUS_FORCE_STATE"]
        .flatMap { IconState(rawValue: $0) }

    // The icon reacts only to these components. Matched by name (what the user
    // asked to track) OR id (survives a rename), so either changing alone keeps
    // the tracking intact.
    nonisolated static let trackedNames: Set<String> = ["claude.ai", "Claude Code"]
    nonisolated static let trackedIDs: Set<String> = ["rwppv331jlwc", "yyzkbfz2thpt"]

    static let pollInterval: Duration = .seconds(90)
    static let uptimeTTL: TimeInterval = 300
    static let failuresBeforeUnknown = 3

    var iconState: IconState {
        if let forcedState { return forcedState }
        guard let summary, consecutiveFailures < Self.failuresBeforeUnknown else { return .unknown }
        return Self.iconState(for: summary.components)
    }

    // Green requires evidence: with no tracked component present, or one whose
    // status is not recognized, the state is unknown rather than operational.
    nonisolated static func iconState(for components: [Component]) -> IconState {
        let tracked = components.filter {
            trackedNames.contains($0.name) || trackedIDs.contains($0.id)
        }
        if tracked.contains(where: { $0.status == .majorOutage }) { return .major }
        if tracked.contains(where: { $0.status != .operational && $0.status != .unknown }) { return .degraded }
        if tracked.isEmpty || tracked.contains(where: { $0.status == .unknown }) { return .unknown }
        return .operational
    }

    var showcaseComponents: [Component] {
        (summary?.components ?? [])
            .filter { $0.showcase }
            .sorted { $0.position < $1.position }
    }

    var visibleComponents: [Component] {
        Self.visibleComponents(showcaseComponents, hiding: hiddenComponentIDs)
    }

    nonisolated static func visibleComponents(
        _ components: [Component], hiding hiddenIDs: Set<String>
    ) -> [Component] {
        components.filter { !hiddenIDs.contains($0.id) }
    }

    func isVisible(_ component: Component) -> Bool {
        !hiddenComponentIDs.contains(component.id)
    }

    // Affects the panel's cards only; iconState reads the full component list.
    func setVisible(_ visible: Bool, for component: Component) {
        if visible {
            hiddenComponentIDs.remove(component.id)
        } else {
            hiddenComponentIDs.insert(component.id)
        }
        UserDefaults.standard.set(hiddenComponentIDs.sorted(), forKey: Self.hiddenComponentIDsKey)
    }

    init() {
        Task { await pollLoop() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refreshSummary() }
        }
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            await refreshSummary()
            try? await Task.sleep(for: Self.pollInterval)
        }
    }

    func refreshSummary() async {
        do {
            summary = try await client.fetchSummary()
            summaryFetchedAt = Date()
            consecutiveFailures = 0
        } catch {
            consecutiveFailures += 1
        }
    }

    func refreshUptimeIfStale() async {
        if let fetchedAt = uptimeFetchedAt,
           Date().timeIntervalSince(fetchedAt) < Self.uptimeTTL,
           !uptime.isEmpty {
            return
        }
        await refreshUptime()
    }

    func refreshUptime() async {
        do {
            uptime = try await client.fetchUptime()
            uptimeFetchedAt = Date()
            uptimeError = nil
        } catch {
            // Keep previously cached bars; the panel falls back to status-only cards.
            uptimeError = "\(error)"
        }
    }

    func refreshAll() async {
        isRefreshing = true
        await refreshSummary()
        await refreshUptime()
        isRefreshing = false
    }
}
