import Foundation
import os

/// Runs a command-line tool to completion and collects what it printed, for providers that read usage from a CLI.
///
/// A tool can hang, on the network or on a prompt, and the app has no one to answer it, so stdin is empty and the
/// tool is stopped once `timeout` passes or the asking task is cancelled. Both pipes are read while the tool runs,
/// because a tool that fills one pipe's buffer while the app waits on the other would never finish.
enum ChildProcess {
    struct Output: Sendable {
        let status: Int32
        let stdout: Data
        let stderr: Data
    }

    struct TimedOut: Error {
        let timeout: Duration
    }

    static func run(_ executable: URL, arguments: [String], timeout: Duration) async throws -> Output {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let stdout = PipeReader()
        let stderr = PipeReader()
        process.standardOutput = stdout.pipe
        process.standardError = stderr.pipe
        // Set before launch, so an exit that comes before anyone waits is not missed.
        let exit = AsyncStream<Void> { continuation in
            process.terminationHandler = { _ in continuation.finish() }
        }
        let child = RunningChild(process)
        try process.run()

        guard await finishes(exit, within: timeout) else {
            child.stop()
            stdout.stop()
            stderr.stop()
            try Task.checkCancellation()
            throw TimedOut(timeout: timeout)
        }
        await waitForEndOfOutput(stdout, stderr)
        return Output(status: process.terminationStatus, stdout: stdout.data, stderr: stderr.data)
    }

    /// False when `timeout` passed first or the task was cancelled.
    private static func finishes(_ exit: AsyncStream<Void>, within timeout: Duration) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in exit {}
                return !Task.isCancelled
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let exited = await group.next() ?? false
            group.cancelAll()
            return exited
        }
    }

    /// The pipes close when the tool exits, unless it left a child behind holding them; the grace keeps such a
    /// child from holding up the reading, which is complete by then anyway.
    private static func waitForEndOfOutput(_ readers: PipeReader...) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for reader in readers {
                    for await _ in reader.endOfFile {}
                }
            }
            group.addTask { try? await Task.sleep(for: .seconds(1)) }
            await group.next()
            group.cancelAll()
        }
        for reader in readers { reader.stop() }
    }
}

/// `Process` is safe to stop from any thread but is not marked `Sendable`.
private struct RunningChild: @unchecked Sendable {
    let process: Process

    init(_ process: Process) {
        self.process = process
    }

    /// Asks politely, then insists: a tool stuck in a network call may not get round to handling SIGTERM.
    func stop() {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        Task.detached { [self] in
            try? await Task.sleep(for: .seconds(2))
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}

/// Collects one pipe's bytes as they arrive.
private final class PipeReader: Sendable {
    let pipe = Pipe()
    let endOfFile: AsyncStream<Void>
    private let buffer = OSAllocatedUnfairLock(initialState: Data())

    init() {
        let handle = pipe.fileHandleForReading
        let buffer = buffer
        endOfFile = AsyncStream { continuation in
            handle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                } else {
                    buffer.withLock { $0.append(chunk) }
                }
            }
        }
    }

    var data: Data {
        buffer.withLock { $0 }
    }

    func stop() {
        pipe.fileHandleForReading.readabilityHandler = nil
    }
}
