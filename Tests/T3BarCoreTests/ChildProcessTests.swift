import Foundation
import Testing
@testable import T3BarCore

// Method: run small `/bin/sh` scripts that stand in for a CLI behaving well, writing a lot, or hanging, and check
// what comes back and how soon. Timeouts are short so a hang costs the suite under a second.
@Suite struct ChildProcessRunning {
    @Test func collectsBothStreamsAndTheExitStatus() async throws {
        let output = try await sh("printf out; printf err >&2; exit 3")

        #expect(output.status == 3)
        #expect(String(decoding: output.stdout, as: UTF8.self) == "out")
        #expect(String(decoding: output.stderr, as: UTF8.self) == "err")
    }

    // Far more than a pipe buffers (16–64 KB) on both streams: read only after exit, the tool would block forever.
    @Test func aToolWritingALotOnBothStreamsFinishes() async throws {
        let output = try await sh("head -c 1000000 /dev/zero; head -c 1000000 /dev/zero >&2")

        #expect(output.stdout.count == 1_000_000)
        #expect(output.stderr.count == 1_000_000)
    }

    @Test func standardInputIsEmptySoAPromptCannotWait() async throws {
        let output = try await sh("read answer; echo \"[$answer]\"")

        #expect(String(decoding: output.stdout, as: UTF8.self) == "[]\n")
    }

    @Test func aHungToolIsStoppedAtTheTimeout() async throws {
        let started = ContinuousClock.now

        await #expect(throws: ChildProcess.TimedOut.self) {
            try await sh("sleep 30", timeout: .milliseconds(300))
        }
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func cancellingTheAskingTaskStopsTheTool() async throws {
        let started = ContinuousClock.now
        let run = Task { try await sh("sleep 30") }
        try await Task.sleep(for: .milliseconds(200))

        run.cancel()

        await #expect(throws: CancellationError.self) { try await run.value }
        #expect(ContinuousClock.now - started < .seconds(5))
    }
}

private func sh(_ script: String, timeout: Duration = .seconds(10)) async throws -> ChildProcess.Output {
    try await ChildProcess.run(URL(filePath: "/bin/sh"), arguments: ["-c", script], timeout: timeout)
}
