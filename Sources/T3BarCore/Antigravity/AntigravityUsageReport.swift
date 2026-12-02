import Foundation

/// What `agy usage --json` prints: Antigravity's limits as groups of models that share them, each with a 5-hour and
/// a weekly bucket, read for the windows the app shows.
///
/// The output is the CLI's own JSON rather than a published schema, so a field the app does not need is left
/// unread and only a reading without a single bucket counts as unreadable.
struct AntigravityUsageReport: Decodable {
    let status: String?
    let error: Message?
    let command: Command?

    struct Command: Decodable {
        let data: Contents?
    }

    struct Contents: Decodable {
        let groups: [Group]
    }

    struct Group: Decodable {
        let name: String
        let buckets: [Bucket]
    }

    struct Bucket: Decodable {
        let id: String
        let name: String?
        let window: String?
        let remainingFraction: Double
        let resetTime: Date?

        enum CodingKeys: String, CodingKey {
            case id, name, window
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }

        /// A reset time the app cannot read costs the window its countdown, not the whole reading.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            name = try container.decodeIfPresent(String.self, forKey: .name)
            window = try container.decodeIfPresent(String.self, forKey: .window)
            remainingFraction = try container.decode(Double.self, forKey: .remainingFraction)
            resetTime = try? container.decodeIfPresent(Date.self, forKey: .resetTime)
        }
    }

    /// The CLI's `error`, as a bare string or as an object with a `message`.
    struct Message: Decodable {
        let text: String?

        init(from decoder: any Decoder) throws {
            struct Object: Decodable { let message: String? }
            let container = try decoder.singleValueContainer()
            text = (try? container.decode(String.self)) ?? (try? container.decode(Object.self))?.message
        }
    }

    init(json: Data) throws {
        self = try JSONDecoder.t3Code.decode(Self.self, from: json)
    }

    /// Every bucket of every group in use, the groups in Antigravity's order and within each the 5-hour bucket first,
    /// so the first group's 5-hour limit becomes the badge's window. Groups that have not been used at all (every
    /// bucket at 0% with no reset time) are left out while another group is active; when nothing has been used yet,
    /// the first group stays so the provider still shows 0% instead of failing.
    func windows() throws -> [UsageWindow] {
        guard status == nil || status == Self.success else {
            throw AntigravityUsageError.cliFailed(error?.text ?? "it answered with status \(status ?? "").")
        }
        let groups = (command?.data?.groups ?? []).filter { !$0.buckets.isEmpty }
        let active = groups.filter(\.isInUse)
        let shown = active.isEmpty ? Array(groups.prefix(1)) : active
        let windows = shown.flatMap { group in
            group.bucketsByLength.map { $0.window(in: group) }
        }
        guard !windows.isEmpty else { throw AntigravityUsageError.noLimits }
        return windows
    }

    private static let success = "SUCCESS"
}

extension AntigravityUsageReport.Group {
    /// "Gemini Models" → "Gemini", "Claude and GPT models" → "Claude & GPT": short enough to share a popover row
    /// with the window's length.
    var shortName: String {
        var name = name.trimmingCharacters(in: .whitespaces)
        if name.lowercased().hasSuffix(" models") {
            name = String(name.dropLast(" models".count))
        }
        return name.replacingOccurrences(of: " and ", with: " & ")
    }

    /// True once any bucket in the group has recorded usage or opened a rolling window.
    var isInUse: Bool {
        buckets.contains(where: \.isInUse)
    }

    /// Stable, so buckets of the same length keep Antigravity's order.
    var bucketsByLength: [AntigravityUsageReport.Bucket] {
        buckets.enumerated().sorted { ($0.element.lengthRank, $0.offset) < ($1.element.lengthRank, $1.offset) }
            .map(\.element)
    }
}

extension AntigravityUsageReport.Bucket {
    func window(in group: AntigravityUsageReport.Group) -> UsageWindow {
        let groupName = group.shortName
        return UsageWindow(id: id, kind: kind,
                           title: groupName.isEmpty ? windowTitle : "\(groupName) · \(windowTitle)",
                           percentUsed: max(0, (1 - remainingFraction) * 100), resetsAt: resetsAt)
    }

    var kind: UsageWindow.Kind {
        switch window {
        case "5h": .fiveHour
        case "weekly": .weekly
        default: .other
        }
    }

    /// True once the bucket has recorded usage or opened a rolling window.
    var isInUse: Bool {
        remainingFraction < 1 || resetsAt != nil
    }

    /// Antigravity dates a window that has not opened yet, because nothing was used in it, at the Unix epoch. Read
    /// as a reset, that would put the window long past its end, where the app shows "resets now" and forecasts
    /// nothing; read as no reset, it is an unopened window, which is what it is.
    var resetsAt: Date? {
        resetTime.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
    }

    var lengthRank: Int {
        switch kind {
        case .fiveHour: 0
        case .weekly, .weeklyModel: 1
        case .other: 2
        }
    }

    /// The app's own names for the lengths it knows; Antigravity's name, less "Limit Remaining", for any other.
    private var windowTitle: String {
        switch kind {
        case .fiveHour: "5-hour"
        case .weekly, .weeklyModel: "Weekly"
        case .other:
            [" Remaining", " Limit"].reduce(name ?? window ?? id) { title, suffix in
                title.hasSuffix(suffix) ? String(title.dropLast(suffix.count)) : title
            }
        }
    }
}
