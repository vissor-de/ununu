// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import os
import UnunuRules

public struct CommandResult: Sendable, Codable, Equatable {
    public var tool: String
    /// The absolute path that was started.
    public var executable: String
    public var arguments: [String]
    /// Nil when the tool did not exit on its own (it was ended by a signal).
    public var exitCode: Int32?
    public var timedOut: Bool
    public var duration: TimeInterval
    /// The last 64 KB of each stream.
    public var stdoutTail: String
    public var stderrTail: String

    public init(tool: String, executable: String, arguments: [String], exitCode: Int32?, timedOut: Bool,
                duration: TimeInterval, stdoutTail: String, stderrTail: String) {
        self.tool = tool
        self.executable = executable
        self.arguments = arguments
        self.exitCode = exitCode
        self.timedOut = timedOut
        self.duration = duration
        self.stdoutTail = stdoutTail
        self.stderrTail = stderrTail
    }
}

public enum CommandRunnerError: Error, Equatable {
    case notAllowed(String)
    case toolNotFound(String)
    case invalidArgument(String)
    case launchFailed(String)
}

/// The only place in Ununu that starts tool commands.
///
/// A command is started directly with its resolved absolute path and its arguments as given, never through a shell,
/// with a fixed environment (PATH from the resolver, HOME, LANG), stdin from /dev/null and the home folder as working
/// directory. On timeout or task cancellation the child gets SIGTERM, then SIGKILL 5 seconds later. Only the child this
/// runner started is ever signalled.
public struct CommandRunner: Sendable {
    public let resolver: ToolResolver
    /// Nil: only the exact commands of AllowedCommands run. Tests set a few harmless system tools (echo, sleep)
    /// that run with any arguments.
    let testTools: Set<String>?
    public let timeout: Duration

    fileprivate static let tailBytes = 64 * 1024
    fileprivate static let killGrace: TimeInterval = 5

    public init(resolver: ToolResolver, timeout: Duration = .seconds(600)) {
        self.resolver = resolver
        self.testTools = nil
        self.timeout = timeout
    }

    /// Tests only: runs `allowedTools` with any arguments instead of the AllowedCommands list.
    init(resolver: ToolResolver, allowedTools: Set<String>, timeout: Duration = .seconds(600)) {
        self.resolver = resolver
        self.testTools = allowedTools
        self.timeout = timeout
    }

    public func run(tool: String, arguments: [String]) async throws -> CommandResult {
        try await run(tool: tool, arguments: arguments, onLaunch: nil)
    }

    /// `onLaunch` gets the child's pid right after it started (tests use it to check the child is gone).
    func run(tool: String, arguments: [String], onLaunch: (@Sendable (Int32) -> Void)?) async throws -> CommandResult {
        try await run(tool: tool, executable: try check(tool: tool, arguments: arguments), arguments: arguments, onLaunch: onLaunch)
    }

    /// Runs `executable`, which `check(tool:arguments:)` returned for these arguments (and the final check accepted).
    /// The checks run again, so a different executable is refused.
    func run(tool: String, executable: String, arguments: [String],
             onLaunch: (@Sendable (Int32) -> Void)? = nil) async throws -> CommandResult {
        guard try check(tool: tool, arguments: arguments) == executable else { throw CommandRunnerError.notAllowed(tool) }
        try Task.checkCancellation()

        let control = ChildControl()
        let timeoutSeconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        let home = ToolResolver.realHome
        let path = resolver.pathEnvironment
        let outcome: Outcome = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let thread = Thread {
                    continuation.resume(with: Self.execute(
                        executable: executable, arguments: arguments, environment: ["PATH": path, "HOME": home, "LANG": "en_US.UTF-8"],
                        home: home, timeout: timeoutSeconds, control: control, onLaunch: onLaunch))
                }
                thread.name = "ununu.command.\(tool)"
                thread.start()
            }
        } onCancel: {
            control.cancel()
        }
        if outcome.cancelled { throw CancellationError() }
        return CommandResult(tool: tool, executable: executable, arguments: arguments, exitCode: outcome.exitCode,
                             timedOut: outcome.timedOut, duration: outcome.duration, stdoutTail: outcome.stdout,
                             stderrTail: outcome.stderr)
    }

    /// Everything checked before launch. Returns the resolved absolute executable.
    func check(tool: String, arguments: [String]) throws -> String {
        guard !tool.contains("/") else { throw CommandRunnerError.notAllowed(tool) }
        for argument in arguments {
            if argument.contains(where: { AllowedCommands.forbiddenCharacters.contains($0) }) {
                throw CommandRunnerError.invalidArgument(argument)
            }
            if argument.contains(AllowedCommands.runtimeIdentifierPlaceholder) {
                throw CommandRunnerError.invalidArgument("unresolved \(AllowedCommands.runtimeIdentifierPlaceholder)")
            }
        }
        if let testTools {
            guard testTools.contains(tool) else { throw CommandRunnerError.notAllowed(tool) }
            guard let executable = resolver.resolve(tool) else { throw CommandRunnerError.toolNotFound(tool) }
            return executable
        }
        // Only an exact command from the compiled list, its tool looked up only where that command may be installed.
        guard let allowed = AllowedCommands.entry(tool: tool, arguments: arguments) else {
            throw CommandRunnerError.notAllowed(([tool] + arguments).joined(separator: " "))
        }
        guard let executable = resolver.resolve(allowed) else { throw CommandRunnerError.toolNotFound(tool) }
        return executable
    }

    // MARK: The child, on its own thread

    private struct Outcome: Sendable {
        var exitCode: Int32?
        var timedOut = false
        var cancelled = false
        var duration: TimeInterval = 0
        var stdout = ""
        var stderr = ""
    }

    private static func execute(executable: String, arguments: [String], environment: [String: String], home: String,
                                timeout: TimeInterval, control: ChildControl,
                                onLaunch: (@Sendable (Int32) -> Void)?) -> Result<Outcome, Error> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: home, isDirectory: true)
        process.standardInput = FileHandle(forReadingAtPath: "/dev/null")
        let stdoutPipe = Pipe(), stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        let start = Date()
        do {
            try process.run()
        } catch {
            return .failure(CommandRunnerError.launchFailed("\(executable): \(error.localizedDescription)"))
        }
        control.attach(process)
        onLaunch?(process.processIdentifier)

        // Both streams are drained at the same time so a chatty tool never blocks on a full pipe.
        let readers = DispatchGroup()
        let stdoutTail = TailBuffer(limit: tailBytes), stderrTail = TailBuffer(limit: tailBytes)
        for (pipe, tail) in [(stdoutPipe, stdoutTail), (stderrPipe, stderrTail)] {
            readers.enter()
            Thread {
                let handle = pipe.fileHandleForReading
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    tail.append(chunk)
                }
                readers.leave()
            }.start()
        }

        let deadline = start.addingTimeInterval(timeout)
        var timedOut = false
        var killAt: Date?
        while exited.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            let now = Date()
            if killAt == nil && (control.isCancelled || now >= deadline) {
                timedOut = !control.isCancelled
                control.signal(SIGTERM)
                killAt = now.addingTimeInterval(killGrace)
            } else if let killAt, now >= killAt {
                control.signal(SIGKILL)
            }
        }
        control.detach()
        readers.wait()

        var outcome = Outcome()
        outcome.duration = Date().timeIntervalSince(start)
        outcome.exitCode = process.terminationReason == .exit ? process.terminationStatus : nil
        outcome.timedOut = timedOut
        outcome.cancelled = control.isCancelled
        outcome.stdout = stdoutTail.string
        outcome.stderr = stderrTail.string
        return .success(outcome)
    }
}

/// The running child, shared between the worker thread and the cancellation handler.
private final class ChildControl: Sendable {
    private struct State {
        var process: Process?
        var cancelled = false
    }

    private let state = OSAllocatedUnfairLock<State>(uncheckedState: State())

    var isCancelled: Bool { state.withLock { $0.cancelled } }

    func attach(_ process: Process) {
        let cancelled = state.withLockUnchecked { state in
            state.process = process
            return state.cancelled
        }
        if cancelled { signal(SIGTERM) }
    }

    /// After the child exited: from here on nothing is signalled, so a reused pid is never hit.
    fileprivate func detach() {
        state.withLockUnchecked { $0.process = nil }
    }

    func cancel() {
        state.withLockUnchecked { $0.cancelled = true }
        signal(SIGTERM)
    }

    /// Signals the attached child while it still runs. Never any other process.
    func signal(_ signal: Int32) {
        state.withLockUnchecked { state in
            guard let process = state.process, process.isRunning else { return }
            kill(process.processIdentifier, signal)
        }
    }
}

/// Keeps the last `limit` bytes of a stream.
private final class TailBuffer: Sendable {
    private let data = OSAllocatedUnfairLock(initialState: Data())
    let limit: Int

    init(limit: Int) { self.limit = limit }

    func append(_ chunk: Data) {
        data.withLock { data in
            data.append(chunk)
            if data.count > limit * 2 { data = Data(data.suffix(limit)) }
        }
    }

    var string: String {
        data.withLock { String(decoding: $0.suffix(limit), as: UTF8.self) }
    }
}
