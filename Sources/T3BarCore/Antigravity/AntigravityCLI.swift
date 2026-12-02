import Foundation

/// Antigravity's own CLI, `agy`, which reports the signed-in account's limits with `agy usage --json`.
///
/// Antigravity's terms allow its usage to be read only through its official, unmodified CLI, so the app runs the
/// binary as installed and never reads its sign-in or calls Google's endpoints itself.
public struct AntigravityCLI: Sendable {
    public let executable: URL
    /// Runs `executable` with the given arguments; replaced in tests so they never start the real CLI.
    private let run: @Sendable ([String]) async throws -> ChildProcess.Output

    /// Long enough for a slow network (a failing one takes the CLI about 7 seconds to give up on), short enough
    /// that a hung CLI frees its refresh before the next poll.
    static let timeout: Duration = .seconds(15)

    public init(executable: URL) {
        self.init(executable: executable) { arguments in
            try await ChildProcess.run(executable, arguments: arguments, timeout: Self.timeout)
        }
    }

    init(executable: URL, run: @escaping @Sendable ([String]) async throws -> ChildProcess.Output) {
        self.executable = executable
        self.run = run
    }

    /// The installed `agy`, or nil without one. Only looks at files, so calling it on every refresh starts nothing.
    ///
    /// `AGY_PATH` names it explicitly; otherwise it is the first on `PATH`, then where its installer and Homebrew
    /// put it, since an app opened from Finder gets a `PATH` without the user's shell setup.
    public static func installed(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> AntigravityCLI? {
        let explicit = environment["AGY_PATH"].map { [$0] } ?? []
        let onPath = (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/agy" }
        let usual = [home.appending(path: ".local/bin/agy").path(percentEncoded: false),
                     "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
        return (explicit + onPath + usual).first(where: isExecutable)
            .map { AntigravityCLI(executable: URL(filePath: $0)) }
    }

    /// The JSON `agy usage --json` printed, with the CLI's failures put in the user's terms.
    func usageReport() async throws -> Data {
        let output: ChildProcess.Output
        do {
            output = try await run(["usage", "--json"])
        } catch is ChildProcess.TimedOut {
            throw AntigravityUsageError.timedOut(Self.timeout)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AntigravityUsageError.cliFailed(error.localizedDescription)
        }
        guard output.status == 0 else { throw Self.failure(of: output) }
        guard !output.stdout.isEmpty else { throw AntigravityUsageError.unreadableResponse }
        return output.stdout
    }

    /// The CLI says why it failed on stderr, as `Error: <reason>`, or in its JSON's `error`.
    private static func failure(of output: ChildProcess.Output) -> AntigravityUsageError {
        let reported = (try? AntigravityUsageReport(json: output.stdout))?.error?.text
        let reason = (reported ?? String(decoding: output.stderr, as: UTF8.self))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if reason.localizedCaseInsensitiveContains("sign in") { return .notSignedIn }
        let firstLine = reason.split(separator: "\n").first.map(String.init) ?? ""
        let message = firstLine.hasPrefix("Error: ") ? String(firstLine.dropFirst("Error: ".count)) : firstLine
        return .cliFailed(message.isEmpty ? "agy exited with status \(output.status)." : message)
    }
}
