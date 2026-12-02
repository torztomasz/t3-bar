import Foundation

/// The providers the app shows.
public enum UsageProviders {
    /// Every provider T3 Code has usage for, then Antigravity from its own CLI unless T3 Code already reports it,
    /// then every account of the cliproxy hubs connected in T3 Code. Called on every refresh, so a provider set up in
    /// T3 Code, or a CLI installed, appears without relaunching the app.
    ///
    /// `antigravity` has no default, so a test cannot pick up whatever CLI the machine running it has installed.
    public static func all(t3Code cache: T3CodeProviderCache = T3CodeProviderCache(), antigravity: AntigravityCLI?,
                           hubs: T3CodeHubs) -> [any UsageProvider] {
        let instances: [any UsageProvider] = cache.instancesWithUsage()
            .map { T3CodeUsageProvider(instance: $0, cache: cache) }
        let isAntigravityInT3Code = instances.contains { $0.id == AntigravityUsageProvider.providerID }
        let antigravityCLI: [any UsageProvider] = if let antigravity, !isAntigravityInT3Code {
            [AntigravityUsageProvider(cli: antigravity)]
        } else {
            []
        }
        let accounts: [any UsageProvider] = hubs.hubs.flatMap { hub -> [any UsageProvider] in
            if let error = hub.error, hub.accounts.isEmpty {
                return [T3CodeUnreadHubProvider(hub: hub, reason: error)]
            }
            let shown = hub.accounts.filter { $0.usage != nil }
            return zip(shown, T3CodeHubAccount.names(of: shown)).map { account, name in
                T3CodeHubAccountProvider(account: account, named: name, in: hub, hubs: hubs)
            }
        }
        return instances + antigravityCLI + accounts
    }
}
