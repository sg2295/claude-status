import Foundation

// MARK: - Statuspage summary API (api/v2/summary.json)

struct Summary: Codable, Sendable {
    let components: [Component]
    let status: PageStatus
}

struct PageStatus: Codable, Sendable {
    let indicator: String   // none | minor | major | critical
    let description: String
}

struct Component: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let status: ComponentStatus
    let position: Int
    let showcase: Bool
}

enum ComponentStatus: String, Codable, Sendable {
    case operational
    case degradedPerformance = "degraded_performance"
    case partialOutage = "partial_outage"
    case majorOutage = "major_outage"
    case underMaintenance = "under_maintenance"
    case unknown

    // A future status value must not fail the whole summary decode.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ComponentStatus(rawValue: raw) ?? .unknown
    }
}

// MARK: - Homepage-embedded uptime data

struct UptimeValue: Codable, Sendable {
    let component: String   // component id
    let ninety: Double
    let sixty: Double
    let thirty: Double
}

// Response of GET /uptime_showcase?components=<id>,<id>: the per-component
// SVG bar markup, the uptimeData timelines, and the uptimeValues percentages.
struct UptimeShowcase: Codable, Sendable {
    let components: [String: String]?
    let timelines: [String: UptimeComponentRaw]?
    let values: [UptimeValue]?

    // Timelines only feed tooltips, so an undecodable entry is dropped on its
    // own and never fails the bars and percentages.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        components = try container.decodeIfPresent([String: String].self, forKey: .components)
        values = try container.decodeIfPresent([UptimeValue].self, forKey: .values)
        let entries = try? container.decode([String: Lossy<UptimeComponentRaw>].self, forKey: .timelines)
        timelines = entries?.compactMapValues { $0.value }
    }
}

// Decodes to nil where T would throw.
private struct Lossy<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

struct UptimeComponentRaw: Codable, Sendable {
    let days: [UptimeDayRaw]?
}

struct UptimeDayRaw: Codable, Sendable {
    let date: String?
    let outages: Outages?
    let relatedEvents: [RelatedEvent]?

    struct Outages: Codable, Sendable {
        let p: Int?   // partial outage seconds
        let m: Int?   // major outage seconds
    }

    struct RelatedEvent: Codable, Sendable {
        let name: String
        let code: String
    }

    enum CodingKeys: String, CodingKey {
        case date, outages
        case relatedEvents = "related_events"
    }
}

// MARK: - View-facing models

struct ComponentUptime: Sendable {
    let componentID: String
    let ninetyDayPercent: Double
    let bars: [DayBar]
}

struct DayBar: Identifiable, Sendable {
    let id: Int            // 0 (oldest) ... 89 (today)
    let colorHex: String
    let date: String?
    let partialSeconds: Int
    let majorSeconds: Int
    let eventNames: [String]
}

extension DayBar {
    var tooltip: String {
        guard let date else { return "" }
        var lines = [date]
        if majorSeconds > 0 { lines.append("Major outage: \(Self.duration(majorSeconds))") }
        if partialSeconds > 0 { lines.append("Partial outage: \(Self.duration(partialSeconds))") }
        lines.append(contentsOf: eventNames)
        if lines.count == 1 { lines.append("No incidents") }
        return lines.joined(separator: "\n")
    }

    private static func duration(_ seconds: Int) -> String {
        let minutes = (seconds + 59) / 60
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }
}
