import Foundation
import Testing
@testable import T3BarCore

// Method: the provider runs a CLI that answers with output captured from the real `agy usage --json` (see
// `AntigravityFixtures`), or with the failures the real CLI was seen to give, and the snapshot or error it makes is
// checked as the app would show it.
@Suite struct AntigravityUsageReading {
    @Test func unusedGroupsAreHiddenWhenAnotherGroupIsInUse() async throws {
        let snapshot = try await provider().fetchUsage()

        #expect(snapshot.provider == ProviderID("antigravity"))
        #expect(snapshot.windows.map(\.id) == ["gemini-5h", "gemini-weekly"])
        #expect(snapshot.windows.map(\.kind) == [.fiveHour, .weekly])
        #expect(snapshot.windows.map(\.title) == ["Gemini · 5-hour", "Gemini · Weekly"])
        #expect(snapshot.primaryWindow?.id == "gemini-5h")
    }

    @Test func everyActiveGroupBecomesWindowsTheFiveHourOneFirstInEachGroup() throws {
        let windows = try report(groups: """
            [{"name":"Gemini Models","buckets":[
               \(bucket(id: "gemini-weekly", window: "weekly", name: "Weekly Limit Remaining", remaining: 0.9)),
               \(bucket(id: "gemini-5h", window: "5h", name: "Five Hour Limit Remaining", remaining: 0.8))]},
             {"name":"Claude and GPT models","buckets":[
               \(bucket(id: "3p-weekly", window: "weekly", name: "Weekly Limit Remaining", remaining: 0.95)),
               \(bucket(id: "3p-5h", window: "5h", name: "Five Hour Limit Remaining", remaining: 0.7))]}]
            """).windows()

        #expect(windows.map(\.id) == ["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"])
        #expect(windows.map(\.kind) == [.fiveHour, .weekly, .fiveHour, .weekly])
        #expect(windows.map(\.title)
                == ["Gemini · 5-hour", "Gemini · Weekly", "Claude & GPT · 5-hour", "Claude & GPT · Weekly"])
    }

    @Test func onlyTheActiveGroupIsShownEvenWhenItIsNotFirst() throws {
        let windows = try report(groups: """
            [{"name":"Gemini Models","buckets":[
               \(bucket(id: "gemini-5h", window: "5h", remaining: 1, reset: "1970-01-01T00:00:00Z"))]},
             {"name":"Claude and GPT models","buckets":[
               \(bucket(id: "3p-weekly", window: "weekly", remaining: 0.9)),
               \(bucket(id: "3p-5h", window: "5h", remaining: 1, reset: "1970-01-01T00:00:00Z"))]}]
            """).windows()

        #expect(windows.map(\.id) == ["3p-5h", "3p-weekly"])
        #expect(windows.map(\.title) == ["Claude & GPT · 5-hour", "Claude & GPT · Weekly"])
    }

    // 0.7709… left of the 5-hour limit is 22.9…% used.
    @Test func theShareRemainingBecomesThePercentUsed() async throws {
        let windows = try await provider().fetchUsage().windows

        let used = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0.percentUsed) })
        #expect(abs(try #require(used["gemini-5h"]) - 22.90674448013306) < 1e-9)
        #expect(abs(try #require(used["gemini-weekly"]) - 6.18985295295715) < 1e-9)
    }

    @Test func aBucketOverItsLimitIsNotBelowZero() throws {
        let windows = try report(groups: #"[{"name":"Gemini Models","buckets":[\#(bucket(remaining: 1.2))]}]"#)
            .windows()

        #expect(windows.map(\.percentUsed) == [0])
    }

    @Test func aWindowKeepsItsResetTime() async throws {
        let windows = try await provider().fetchUsage().windows

        #expect(windows[0].resetsAt == AntigravityFixtures.geminiFiveHourReset)
        #expect(windows[1].resetsAt == AntigravityFixtures.geminiWeeklyReset)
    }

    // Antigravity dates an unopened window at the epoch. Taken at its word that would be a reset 56 years ago:
    // "resets now", a time cursor pinned at the end of the bar, and no forecast ever. As no reset it reads as what
    // it is, a window nothing has been used in. When no group has been used yet, the first group stays visible.
    @Test func anUnopenedWindowHasNoResetTime() throws {
        let windows = try report(groups: """
            [{"name":"Gemini Models","buckets":[
               \(bucket(id: "gemini-5h", window: "5h", remaining: 1, reset: "1970-01-01T00:00:00Z"))]},
             {"name":"Claude and GPT models","buckets":[
               \(bucket(id: "3p-5h", window: "5h", remaining: 1, reset: "1970-01-01T00:00:00Z"))]}]
            """).windows()
        let unopened = try #require(windows.first)
        let now = Date()

        #expect(windows.map(\.id) == ["gemini-5h"])
        #expect(unopened.percentUsed == 0)
        #expect(unopened.resetsAt == nil)
        #expect(!unopened.isPastReset(now: now))
        #expect(UsageText.resetsIn(unopened.resetsAt, now: now) == "—")
        #expect(UsageText.tooltip(providerName: "Antigravity", window: unopened, forecast: nil, errorDescription: nil,
                                  now: now) == "Antigravity Gemini · 5-hour: 0%")
        #expect(UsageBar(window: unopened, forecast: nil, now: now).elapsedFraction == nil)
        let forecast = DrainEstimator(windowLength: RollingWindow.fiveHours)
            .forecast(for: unopened, samples: [UsageSample(at: now, percentUsed: 0)], now: now)
        #expect(forecast.outlook == .unknown)
    }

    @Test func aBucketsDescriptionIsOptional() throws {
        let windows = try report(groups: #"[{"name":"Gemini Models","buckets":[\#(bucket(window: "5h"))]}]"#)
            .windows()

        #expect(windows.map(\.id) == ["b"])
    }

    // A length the app does not know is still shown, under Antigravity's own name for it, and without a forecast.
    @Test func groupsAndWindowsOfOtherNamesGetPlainTitles() throws {
        let windows = try report(groups: """
            [{"name":"Experimental","buckets":[\(bucket(window: "daily", name: "Daily Limit Remaining"))]},
             {"name":"","buckets":[\(bucket(window: "weekly"))]}]
            """).windows()

        #expect(windows.map(\.kind) == [.other, .weekly])
        #expect(windows.map(\.title) == ["Experimental · Daily", "Weekly"])
    }

    @Test func aResetTimeThatIsNotADateCostsOnlyTheCountdown() throws {
        let windows = try report(groups: #"[{"name":"Gemini Models","buckets":[\#(bucket(reset: "soon"))]}]"#)
            .windows()

        #expect(windows.map(\.resetsAt) == [nil])
    }

    @Test func theCLIIsAskedForItsUsageAsJSON() async throws {
        let calls = AntigravityFixtures.Calls()

        _ = try await AntigravityUsageProvider(cli: AntigravityFixtures.cli(calls: calls)).fetchUsage()

        #expect(calls.all == [["usage", "--json"]])
    }

    @Test func itIsFetchedOnTheScheduleNotOnEveryChangeInT3Code() {
        let provider = provider()

        #expect(!provider.refreshesOnT3CodeChanges)
        #expect(provider.defaultPlacement == .popoverOnly)
        #expect(provider.driver == "antigravity")
        #expect(provider.pool == nil)
    }
}

// Method: the CLI answers with each failure the real one was seen to give, or with output it could plausibly give,
// and the error is checked by what the user would read.
@Suite struct AntigravityUsageFailures {
    @Test func signedOutTellsTheUserHowToSignIn() async {
        await #expect(throws: AntigravityUsageError.notSignedIn) {
            try await provider(AntigravityFixtures.notSignedIn).fetchUsage()
        }
        #expect(AntigravityUsageError.notSignedIn.localizedDescription.contains("Run agy in Terminal"))
    }

    @Test func offlineGivesTheCLIsReason() async {
        await #expect(throws: AntigravityUsageError.cliFailed(
            "retrieving quota summary: dial tcp: lookup cloudcode-pa.googleapis.com: no such host")) {
            try await provider(AntigravityFixtures.offline).fetchUsage()
        }
    }

    @Test func aFailureWithoutAReasonGivesTheExitStatus() async {
        await #expect(throws: AntigravityUsageError.cliFailed("agy exited with status 2.")) {
            try await provider(ChildProcess.Output(status: 2, stdout: Data(), stderr: Data())).fetchUsage()
        }
    }

    @Test func aFailureExplainedInJSONGivesThatExplanation() async {
        let output = ChildProcess.Output(status: 1, stdout: Data(#"{"status":"ERROR","error":"quota service down"}"#.utf8),
                                         stderr: Data())

        await #expect(throws: AntigravityUsageError.cliFailed("quota service down")) {
            try await provider(output).fetchUsage()
        }
    }

    @Test func anAnswerOtherThanSuccessIsAFailure() async {
        await #expect(throws: AntigravityUsageError.cliFailed("rate limited")) {
            try await provider(.succeeding(#"{"status":"ERROR","error":{"message":"rate limited"}}"#)).fetchUsage()
        }
        await #expect(throws: AntigravityUsageError.cliFailed("it answered with status PENDING.")) {
            try await provider(.succeeding(#"{"status":"PENDING"}"#)).fetchUsage()
        }
    }

    @Test func anAnswerWithoutBucketsHasNoLimits() async {
        await #expect(throws: AntigravityUsageError.noLimits) {
            try await provider(.succeeding(#"{"status":"SUCCESS","command":{"data":{"groups":[]}}}"#)).fetchUsage()
        }
        await #expect(throws: AntigravityUsageError.noLimits) {
            try await provider(.succeeding(#"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini","buckets":[]}]}}}"#))
                .fetchUsage()
        }
    }

    @Test func anAnswerThatIsNotJSONIsUnreadable() async {
        await #expect(throws: AntigravityUsageError.unreadableResponse) {
            try await provider(.succeeding("Gemini Models\tWeekly Limit Remaining\t94%")).fetchUsage()
        }
        await #expect(throws: AntigravityUsageError.unreadableResponse) {
            try await provider(.succeeding("")).fetchUsage()
        }
    }

    @Test func aHungCLIReportsTheTimeout() async {
        let cli = AntigravityFixtures.cli(throwing: ChildProcess.TimedOut(timeout: .seconds(15)))

        await #expect(throws: AntigravityUsageError.timedOut(.seconds(15))) {
            try await AntigravityUsageProvider(cli: cli).fetchUsage()
        }
        #expect(AntigravityUsageError.timedOut(.seconds(15)).localizedDescription.contains("15 seconds"))
    }

    @Test func aCLIThatCannotStartSaysWhy() async {
        let cli = AntigravityFixtures.cli(throwing: CocoaError(.fileNoSuchFile))

        await #expect(throws: AntigravityUsageError.self) { try await AntigravityUsageProvider(cli: cli).fetchUsage() }
    }

    // A refresh the app gives up on must not show up as a failed one.
    @Test func cancellationStaysCancellation() async {
        let cli = AntigravityFixtures.cli(throwing: CancellationError())

        await #expect(throws: CancellationError.self) { try await AntigravityUsageProvider(cli: cli).fetchUsage() }
    }
}

// Method: hand the lookup a made-up environment and set of executable files, so the result does not depend on
// what the machine running the tests has installed.
@Suite struct AntigravityCLILookup {
    let home = URL(filePath: "/Users/someone", directoryHint: .isDirectory)

    @Test func agyPathWinsOverEverythingElse() {
        let cli = AntigravityCLI.installed(environment: ["AGY_PATH": "/opt/agy/agy", "PATH": "/usr/bin"], home: home,
                                           isExecutable: { ["/opt/agy/agy", "/usr/bin/agy"].contains($0) })

        #expect(cli?.executable.path(percentEncoded: false) == "/opt/agy/agy")
    }

    @Test func aMissingAgyPathFallsBackToTheSearch() {
        let cli = AntigravityCLI.installed(environment: ["AGY_PATH": "/gone/agy", "PATH": "/usr/bin"], home: home,
                                           isExecutable: { $0 == "/usr/bin/agy" })

        #expect(cli?.executable.path(percentEncoded: false) == "/usr/bin/agy")
    }

    @Test func pathIsSearchedInOrder() {
        let cli = AntigravityCLI.installed(environment: ["PATH": "/a:/b:/c"], home: home,
                                           isExecutable: { ["/b/agy", "/c/agy"].contains($0) })

        #expect(cli?.executable.path(percentEncoded: false) == "/b/agy")
    }

    // An app opened from Finder gets a PATH without the user's shell setup, so the installer's spot is checked too.
    @Test func theUsualPlacesAreFoundWithoutPath() {
        for place in ["/Users/someone/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"] {
            let cli = AntigravityCLI.installed(environment: ["PATH": "/usr/bin:/bin"], home: home,
                                               isExecutable: { $0 == place })
            #expect(cli?.executable.path(percentEncoded: false) == place)
        }
    }

    @Test func withoutAgyThereIsNoCLI() {
        #expect(AntigravityCLI.installed(environment: [:], home: home, isExecutable: { _ in false }) == nil)
    }
}

// Method: build the app's provider list as each refresh does, from a caches directory and a CLI that is never run.
@Suite struct AntigravityAmongProviders {
    @Test func theCLIAddsAntigravityAfterT3CodesProviders() throws {
        let cache = try T3CodeFixtures.cache(["claudeAgent": T3CodeFixtures.claude(checkedAt: Date())])
        defer { T3CodeFixtures.remove(cache) }

        let providers = UsageProviders.all(t3Code: cache, antigravity: AntigravityFixtures.cli(), hubs: T3CodeHubs())

        #expect(providers.map(\.id.rawValue) == ["claudeAgent", "antigravity"])
        #expect(providers.last is AntigravityUsageProvider)
    }

    // T3 Code's reading takes precedence: it costs no CLI run, and two providers must not share an id.
    @Test func antigravityReportedByT3CodeIsNotAddedAgain() throws {
        let cache = try T3CodeFixtures.cache(["antigravity": T3CodeFixtures.antigravity(checkedAt: Date())])
        defer { T3CodeFixtures.remove(cache) }

        let providers = UsageProviders.all(t3Code: cache, antigravity: AntigravityFixtures.cli(), hubs: T3CodeHubs())

        #expect(providers.map(\.id.rawValue) == ["antigravity"])
        #expect(providers.first is T3CodeUsageProvider)
    }

    @Test func withoutTheCLIThereIsNoAntigravity() {
        let cache = T3CodeProviderCache(directory: URL(filePath: "/nonexistent/T3BarCoreTests"))

        #expect(UsageProviders.all(t3Code: cache, antigravity: nil, hubs: T3CodeHubs()).isEmpty)
    }
}

private func provider(_ output: ChildProcess.Output = .succeeding(AntigravityFixtures.usage))
    -> AntigravityUsageProvider {
    AntigravityUsageProvider(cli: AntigravityFixtures.cli(answering: output))
}

private func report(groups: String) throws -> AntigravityUsageReport {
    try AntigravityUsageReport(json: Data(#"{"status":"SUCCESS","command":{"data":{"groups":\#(groups)}}}"#.utf8))
}

private func bucket(id: String = "b", window: String = "5h", name: String = "Five Hour Limit Remaining",
                    remaining: Double = 0.5, reset: String = "2026-12-02T14:56:19Z") -> String {
    #"{"id":"\#(id)","name":"\#(name)","window":"\#(window)","remaining_fraction":\#(remaining),"reset_time":"\#(reset)"}"#
}

private extension ChildProcess.Output {
    static func succeeding(_ stdout: String) -> ChildProcess.Output {
        AntigravityFixtures.succeeding(stdout)
    }
}
