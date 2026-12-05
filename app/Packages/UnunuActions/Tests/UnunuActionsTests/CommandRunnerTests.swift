// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import os
import Testing
@testable import UnunuActions

// Only /bin/echo, /usr/bin/false and /bin/sleep are started here, never a tool from the real allowlist.

private let systemResolver = ToolResolver(searchDirectories: ["/bin", "/usr/bin"])

private func runner(timeout: Duration = .seconds(30)) -> CommandRunner {
    CommandRunner(resolver: systemResolver, allowedTools: ["echo", "false", "sleep"], timeout: timeout)
}

private final class PidBox: Sendable {
    private let value = OSAllocatedUnfairLock<Int32?>(initialState: nil)
    func set(_ pid: Int32) { value.withLock { $0 = pid } }
    var pid: Int32? { value.withLock { $0 } }
}

/// The child no longer exists (it exited and was reaped).
private func isGone(_ pid: Int32) -> Bool {
    kill(pid, 0) == -1 && errno == ESRCH
}

@Test(.tags(.system), .unlessSystemSkipped) func runnerRunsAllowedToolsAndRefusesTheRest() async throws {
    let echo = try await runner().run(tool: "echo", arguments: ["hello", "ununu"])
    #expect(echo.stdoutTail == "hello ununu\n")
    #expect(echo.exitCode == 0)
    #expect(echo.executable == "/bin/echo")
    #expect(!echo.timedOut)

    let failing = try await runner().run(tool: "false", arguments: [])
    #expect(failing.exitCode == 1)

    let pid = PidBox()
    let start = Date()
    let slow = try await runner(timeout: .seconds(1)).run(tool: "sleep", arguments: ["30"], onLaunch: { pid.set($0) })
    #expect(slow.timedOut)
    #expect(slow.exitCode == nil)
    #expect(Date().timeIntervalSince(start) < 10)
    let slowPid = try #require(pid.pid)
    #expect(isGone(slowPid))

    #expect(FileManager.default.isExecutableFile(atPath: "/bin/rm"))
    await #expect(throws: CommandRunnerError.notAllowed("rm")) { try await runner().run(tool: "rm", arguments: ["--version"]) }
    await #expect(throws: CommandRunnerError.notAllowed("/bin/echo")) { try await runner().run(tool: "/bin/echo", arguments: []) }
    await #expect(throws: CommandRunnerError.invalidArgument("a;b")) { try await runner().run(tool: "echo", arguments: ["a;b"]) }
    await #expect(throws: CommandRunnerError.invalidArgument("unresolved {runtimeIdentifier}")) {
        try await runner().run(tool: "echo", arguments: ["{runtimeIdentifier}"])
    }
}

@Test(.tags(.system), .unlessSystemSkipped) func cancellingARunEndsTheChild() async throws {
    let pid = PidBox()
    let task = Task {
        try await runner().run(tool: "sleep", arguments: ["30"], onLaunch: { pid.set($0) })
    }
    let deadline = Date().addingTimeInterval(10)
    while pid.pid == nil && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
    let child = try #require(pid.pid)
    #expect(kill(child, 0) == 0)  // running

    let start = Date()
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(Date().timeIntervalSince(start) < 10)
    #expect(isGone(child))
}

// MARK: - Exact allowlist

@Test func productionRunnerAcceptsOnlyExactAllowedCommands() throws {
    let root = realPath(FileManager.default.temporaryDirectory.path) + "/ununu-runner-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: root) }
    let bin = root + "/opt/homebrew/bin"
    try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: URL(fileURLWithPath: bin + "/npm"))
    chmod(bin + "/npm", 0o755)
    let production = CommandRunner(resolver: ToolResolver(searchDirectories: [bin], home: root + "/home", systemRoot: root))

    #expect(try production.check(tool: "npm", arguments: ["cache", "clean", "--force"]) == bin + "/npm")
    #expect(throws: CommandRunnerError.notAllowed("npm cache clean --force --global")) {
        try production.check(tool: "npm", arguments: ["cache", "clean", "--force", "--global"])
    }
    #expect(throws: (any Error).self) { try production.check(tool: "xcrun", arguments: ["simctl", "runtime", "delete", "all"]) }
    #expect(throws: (any Error).self) { try production.check(tool: "/opt/homebrew/bin/npm", arguments: ["cache", "clean", "--force"]) }
}
