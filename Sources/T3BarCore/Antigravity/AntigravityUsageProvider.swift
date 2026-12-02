import Foundation

/// Antigravity's limits read from its own CLI, for when T3 Code does not report them itself.
///
/// Each fetch starts the CLI, which asks Google's servers and takes a few seconds, so it is fetched on the polling
/// schedule and when asked, not on every change T3 Code reports.
public struct AntigravityUsageProvider: UsageProvider {
    /// T3 Code's id for its Antigravity instance, so the placement the user chose carries over between the two.
    public static let providerID = ProviderID("antigravity")
    public let id = providerID
    public let displayName = "Antigravity"
    public let driver = "antigravity"
    public let defaultPlacement = ProviderPlacement.popoverOnly
    public let refreshesOnT3CodeChanges = false
    private let cli: AntigravityCLI

    public init(cli: AntigravityCLI) {
        self.cli = cli
    }

    public func fetchUsage() async throws -> UsageSnapshot {
        let json = try await cli.usageReport()
        let fetchedAt = Date()
        let report: AntigravityUsageReport
        do {
            report = try AntigravityUsageReport(json: json)
        } catch {
            throw AntigravityUsageError.unreadableResponse
        }
        return UsageSnapshot(provider: id, fetchedAt: fetchedAt, windows: try report.windows())
    }
}

public enum AntigravityUsageError: Error, Equatable, LocalizedError {
    case notSignedIn
    case timedOut(Duration)
    /// The CLI's own reason, e.g. "retrieving quota summary: …" when offline.
    case cliFailed(String)
    case unreadableResponse
    /// The CLI answered, but with no limit to show.
    case noLimits

    public var errorDescription: String? {
        switch self {
        case .notSignedIn: "Antigravity isn't signed in. Run agy in Terminal to sign in."
        case .timedOut(let timeout): "Antigravity's CLI didn't answer within \(timeout.components.seconds) seconds."
        case .cliFailed(let reason): "Antigravity's CLI failed: \(reason)"
        case .unreadableResponse: "Antigravity's CLI answered in a way T3 Bar can't read."
        case .noLimits: "Antigravity reported no usage limits."
        }
    }
}
