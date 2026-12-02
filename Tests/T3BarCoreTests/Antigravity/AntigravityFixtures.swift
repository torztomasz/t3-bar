import Foundation
import os
@testable import T3BarCore

/// What `agy usage --json` prints, copied from the real CLI (v1.5.22) with descriptions shortened, and a CLI whose
/// runs return canned output, so the provider is tested without starting `agy`.
enum AntigravityFixtures {
    /// Gemini partly used; Claude & GPT untouched, whose buckets have no description and reset at the Unix epoch.
    static let usage = """
        {"conversation_id":"","status":"SUCCESS",
         "response":"Gemini Models\\tWeekly Limit Remaining\\t94%\\t2026-12-09T09:56:19Z\\n",
         "duration_seconds":0,"num_turns":0,
         "usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0},
         "command":{"name":"usage","data":{
           "description":"Within each group, models share a weekly limit and a 5-hour limit.",
           "groups":[
             {"name":"Gemini Models","description":"Models within this group: Gemini 3.5 Pro, Gemini 3.5 Flash",
              "buckets":[
                {"id":"gemini-weekly","name":"Weekly Limit Remaining","description":"You have used some of it.",
                 "window":"weekly","remaining_fraction":0.9381014704704285,"reset_time":"2026-12-09T09:56:19Z"},
                {"id":"gemini-5h","name":"Five Hour Limit Remaining","description":"You have used some of it.",
                 "window":"5h","remaining_fraction":0.7709325551986694,"reset_time":"2026-12-02T14:56:19Z"}]},
             {"name":"Claude and GPT models","description":"Models within this group: Claude, GPT",
              "buckets":[
                {"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":1,
                 "reset_time":"1970-01-01T00:00:00Z"},
                {"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,
                 "reset_time":"1970-01-01T00:00:00Z"}]}]}}}
        """

    static let geminiFiveHourReset = Date(timeIntervalSince1970: 1_796_223_379)  // 2026-12-02T14:56:19Z
    static let geminiWeeklyReset = Date(timeIntervalSince1970: 1_796_810_179)    // 2026-12-09T09:56:19Z

    /// What the CLI prints when no account is signed in: nothing on stdout, the reason on stderr, status 1.
    static let notSignedIn = ChildProcess.Output(
        status: 1, stdout: Data(),
        stderr: Data("Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.\n".utf8))

    static let offline = ChildProcess.Output(
        status: 1, stdout: Data(),
        stderr: Data("Error: retrieving quota summary: dial tcp: lookup cloudcode-pa.googleapis.com: no such host\n".utf8))

    static func succeeding(_ stdout: String) -> ChildProcess.Output {
        ChildProcess.Output(status: 0, stdout: Data(stdout.utf8), stderr: Data())
    }

    /// A CLI that answers every run with `output`, or throws `error`, recording the arguments it was run with.
    static func cli(answering output: ChildProcess.Output? = nil, throwing error: (any Error)? = nil,
                    calls: Calls = Calls()) -> AntigravityCLI {
        AntigravityCLI(executable: URL(filePath: "/fake/agy")) { arguments in
            calls.record(arguments)
            if let error { throw error }
            return output ?? succeeding(usage)
        }
    }

    final class Calls: Sendable {
        private let recorded = OSAllocatedUnfairLock<[[String]]>(initialState: [])

        func record(_ arguments: [String]) {
            recorded.withLock { $0.append(arguments) }
        }

        var all: [[String]] {
            recorded.withLock { $0 }
        }
    }
}
