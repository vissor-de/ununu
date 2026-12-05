// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import os

// What is running right now: the current user's processes and Xcode's simulator runtimes. Read-only: it lists
// processes, reads their metadata and app Info.plists, and runs `xcrun simctl` list commands. It never quits,
// signals or changes any process.

public struct RunningProcess: Sendable, Codable, Equatable {
    public var pid: Int32
    /// The short command name (p_comm, at most 16 characters).
    public var name: String
    /// proc_pidpath.
    public var executablePath: String?
    public var argv0: String?
    /// The first argument (KERN_PROCARGS2). For a script interpreter, the script it runs.
    public var argv1: String?
    /// The working folder (PROC_PIDVNODEPATHINFO, pvi_cdir).
    public var cwd: String?
    /// From the outermost .app around the executable.
    public var appBundleId: String?
    public var appName: String?

    public init(pid: Int32, name: String, executablePath: String? = nil, argv0: String? = nil, argv1: String? = nil,
                cwd: String? = nil, appBundleId: String? = nil, appName: String? = nil) {
        self.pid = pid
        self.name = name
        self.executablePath = executablePath
        self.argv0 = argv0
        self.argv1 = argv1
        self.cwd = cwd
        self.appBundleId = appBundleId
        self.appName = appName
    }
}

extension RunningProcess {
    /// Script interpreters: when one of these runs, the script it runs (argv1) names the process too, so npm, pnpm,
    /// yarn or brew running as scripts are recognised.
    public static let scriptInterpreters: Set<String> = [
        "node", "bun", "deno", "python", "python3", "ruby", "perl", "bash", "zsh", "sh",
    ]

    /// Whether `name` is an interpreter, versioned Python names such as python3.12 included.
    fileprivate static func isInterpreter(_ name: String) -> Bool {
        if scriptInterpreters.contains(name) { return true }
        guard name.hasPrefix("python3.") else { return false }
        return !name.dropFirst(8).isEmpty && name.dropFirst(8).allSatisfy(\.isNumber)
    }

    /// The names a rule's `inUse.processes` and `requiresRunning` are compared with: the command name, the executable's
    /// and argv0's file names, and for a script interpreter also the file name of argv1.
    public var processNames: Set<String> {
        var names: Set<String> = [name]
        let executable = executablePath.map(Self.lastComponent)
        if let executable { names.insert(executable) }
        if let argv0 { names.insert(Self.lastComponent(argv0)) }
        if let argv1, Self.isInterpreter(name) || executable.map(Self.isInterpreter) == true {
            names.insert(Self.lastComponent(argv1))
        }
        return names
    }

    static func lastComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}

public struct SimulatorRuntime: Sendable, Codable, Equatable {
    /// What `xcrun simctl runtime delete` takes (a UUID).
    public var identifier: String
    /// iOS, watchOS, tvOS, visionOS, ...
    public var platform: String
    public var version: String
    public var build: String?
    /// The mobile asset folder on disk (".../<hash>.asset") when the JSON names one, else the image path.
    public var path: String?
    public var lastUsedAt: Date?
    public var sizeBytes: Int64?
    /// Such as "com.apple.CoreSimulator.SimRuntime.iOS-18-6". Booted devices are listed under this key.
    public var runtimeIdentifier: String?

    public init(identifier: String, platform: String, version: String, build: String? = nil, path: String? = nil,
                lastUsedAt: Date? = nil, sizeBytes: Int64? = nil, runtimeIdentifier: String? = nil) {
        self.identifier = identifier
        self.platform = platform
        self.version = version
        self.build = build
        self.path = path
        self.lastUsedAt = lastUsedAt
        self.sizeBytes = sizeBytes
        self.runtimeIdentifier = runtimeIdentifier
    }
}

/// The simulator devices and device types simctl lists: what runtimes the devices depend on, and the device type names.
public struct SimulatorDevices: Sendable, Codable, Equatable {
    /// Devices per runtime key of `simctl list devices -j` ("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4").
    public var countByRuntime: [String: Int]
    /// Device type display names by the device suffix of a runtime identifier: the model identifier with "," as "-"
    /// ("iPhone19-4" gives "iPhone Duo").
    public var namesBySuffix: [String: String]

    public init(countByRuntime: [String: Int] = [:], namesBySuffix: [String: String] = [:]) {
        self.countByRuntime = countByRuntime
        self.namesBySuffix = namesBySuffix
    }
}

/// What simctl reported: the runtimes, which have a booted simulator, the devices (nil when they could not be read)
/// and why something could not be read.
public struct SimulatorList: Sendable, Equatable {
    public var runtimes: [SimulatorRuntime]
    public var booted: Set<String>
    public var devices: SimulatorDevices?
    public var notes: [String]

    public init(runtimes: [SimulatorRuntime] = [], booted: Set<String> = [], devices: SimulatorDevices? = nil,
                notes: [String] = []) {
        self.runtimes = runtimes
        self.booted = booted
        self.devices = devices
        self.notes = notes
    }
}

public struct SystemSnapshot: Sendable, Codable, Equatable {
    public var processes: [RunningProcess]
    public var runtimes: [SimulatorRuntime]
    /// `SimulatorRuntime.identifier` values of runtimes with a booted simulator.
    public var bootedRuntimeIdentifiers: Set<String>
    /// The simulator devices and device types. Nil when they could not be read: then which runtime a device depends
    /// on is unknown, and every runtime is kept.
    public var simulatorDevices: SimulatorDevices?
    /// Why something could not be read, for display.
    public var notes: [String]
    public var takenAt: Date

    public init(processes: [RunningProcess] = [], runtimes: [SimulatorRuntime] = [], bootedRuntimeIdentifiers: Set<String> = [],
                simulatorDevices: SimulatorDevices? = nil, notes: [String] = [], takenAt: Date = Date()) {
        self.processes = processes
        self.runtimes = runtimes
        self.bootedRuntimeIdentifiers = bootedRuntimeIdentifiers
        self.simulatorDevices = simulatorDevices
        self.notes = notes
        self.takenAt = takenAt
    }

    /// Fills in the runtimes, booted runtimes, devices and notes from simctl.
    public mutating func add(_ list: SimulatorList) {
        runtimes = list.runtimes
        bootedRuntimeIdentifiers = list.booted
        simulatorDevices = list.devices
        notes += list.notes
    }
}

public enum SystemSnapshotter {
    fileprivate static let toolTimeout: TimeInterval = 15
    static let xcrun = "/usr/bin/xcrun"

    public static func take(includeRuntimes: Bool = true) async -> SystemSnapshot {
        let processes = processes()
        guard includeRuntimes else { return SystemSnapshot(processes: processes) }
        var snapshot = SystemSnapshot(processes: processes)
        snapshot.add(await runtimes())
        return snapshot
    }

    // MARK: - Processes

    /// The current user's processes. A process whose details cannot be read is listed with what is available.
    public static func processes() -> [RunningProcess] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var entries = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)  // room for new processes
        size = entries.count * stride
        guard sysctl(&mib, UInt32(mib.count), &entries, &size, nil, 0) == 0 else { return [] }
        entries.removeSubrange((size / stride)...)

        return entries.compactMap { entry -> RunningProcess? in
            let pid = entry.kp_proc.p_pid
            guard pid > 0 else { return nil }
            var comm = entry.kp_proc.p_comm
            let name = withUnsafeBytes(of: &comm) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            let path = executablePath(pid)
            let app = path.flatMap(appInfo)
            let args = arguments(pid)
            return RunningProcess(pid: pid, name: name, executablePath: path, argv0: args.argv0, argv1: args.argv1,
                                  cwd: workingFolder(pid), appBundleId: app?.bundleId, appName: app?.name)
        }
    }

    static func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))  // PROC_PIDPATHINFO_MAXSIZE
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    fileprivate static func workingFolder(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    /// argv[0] and argv[1] from KERN_PROCARGS2: argc, the executable path, padding, then argc arguments (then the
    /// environment, which is never read).
    static func arguments(_ pid: Int32) -> (argv0: String?, argv1: String?) {
        var argmax: Int32 = 0
        var size = MemoryLayout<Int32>.size
        var argmaxMib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        guard sysctl(&argmaxMib, 2, &argmax, &size, nil, 0) == 0, argmax > 0 else { return (nil, nil) }
        var buffer = [UInt8](repeating: 0, count: Int(argmax))
        size = buffer.count
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return (nil, nil) }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size && buffer[index] != 0 { index += 1 }  // executable path
        while index < size && buffer[index] == 0 { index += 1 }  // padding
        var arguments: [String] = []
        while arguments.count < min(Int(argc), 2) && index < size {
            let start = index
            while index < size && buffer[index] != 0 { index += 1 }
            arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        let argv0 = arguments.first.flatMap { $0.isEmpty ? nil : $0 }
        let argv1 = arguments.count > 1 && !arguments[1].isEmpty ? arguments[1] : nil
        return (argv0, argv1)
    }

    private static let appCache = OSAllocatedUnfairLock(initialState: [String: (bundleId: String?, name: String?)]())

    /// Bundle id and name of the outermost .app around `executablePath`, cached per bundle path.
    static func appInfo(_ executablePath: String) -> (bundleId: String?, name: String?)? {
        guard executablePath.contains(".app/Contents/"), let range = executablePath.range(of: ".app/") else { return nil }
        let bundlePath = String(executablePath[..<range.lowerBound]) + ".app"
        if let cached = appCache.withLock({ $0[bundlePath] }) { return cached }
        let info = Bundle(url: URL(fileURLWithPath: bundlePath))?.infoDictionary
        let name = (info?["CFBundleName"] as? String) ?? (info?["CFBundleDisplayName"] as? String)
        let value = (bundleId: info?["CFBundleIdentifier"] as? String, name: name)
        appCache.withLock { $0[bundlePath] = value }
        return value
    }

    // MARK: - Simulator runtimes

    /// Never throws: when xcrun or simctl is missing, fails or times out, the lists are empty and a note says why. When
    /// the devices cannot be read, `devices` is nil (every runtime is then kept); when only the device types cannot,
    /// the names are missing and the device suffix stands in for them.
    public static func runtimes() async -> SimulatorList {
        guard FileManager.default.isExecutableFile(atPath: xcrun) else { return SimulatorList(notes: ["xcrun not found at \(xcrun)"]) }
        var notes: [String] = []
        let listOutput = await run(xcrun, ["simctl", "runtime", "list", "-j"])
        guard let listData = listOutput.data else {
            return SimulatorList(notes: ["simctl runtime list: \(listOutput.problem ?? "failed")"])
        }
        guard let runtimes = parseRuntimes(listData) else {
            return SimulatorList(notes: ["simctl runtime list: output not understood"])
        }
        var booted = Set<String>()
        var devices: SimulatorDevices?
        let devicesOutput = await run(xcrun, ["simctl", "list", "devices", "-j"])
        if let devicesData = devicesOutput.data, let parsed = parseBooted(devicesData, runtimes: runtimes),
           let counts = parseDeviceCounts(devicesData) {
            booted = parsed
            devices = SimulatorDevices(countByRuntime: counts)
        } else {
            notes.append("simctl list devices: \(devicesOutput.problem ?? "output not understood"); runtimes are all kept")
        }
        if devices != nil {
            let typesOutput = await run(xcrun, ["simctl", "list", "devicetypes", "-j"])
            if let typesData = typesOutput.data, let names = parseDeviceTypeNames(typesData) {
                devices?.namesBySuffix = names
            } else {
                notes.append("simctl list devicetypes: \(typesOutput.problem ?? "output not understood")")
            }
        }
        return SimulatorList(runtimes: runtimes, booted: booted, devices: devices, notes: notes)
    }

    /// `simctl list devices -j`: the number of devices per runtime key.
    static func parseDeviceCounts(_ data: Data) -> [String: Int]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = object["devices"] as? [String: Any] else { return nil }
        var counts: [String: Int] = [:]
        for (runtimeKey, list) in devices { counts[runtimeKey] = (list as? [[String: Any]])?.count ?? 0 }
        return counts
    }

    /// `simctl list devicetypes -j`: display names by model identifier, "," written "-" as in runtime identifiers
    /// ("iPhone19,4" gives the key "iPhone19-4").
    static func parseDeviceTypeNames(_ data: Data) -> [String: String]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let types = object["devicetypes"] as? [[String: Any]] else { return nil }
        var names: [String: String] = [:]
        for type in types {
            guard let model = type["modelIdentifier"] as? String, let name = type["name"] as? String else { continue }
            names[model.replacingOccurrences(of: ",", with: "-")] = names[model.replacingOccurrences(of: ",", with: "-")] ?? name
        }
        return names
    }

    /// `simctl runtime list -j`: an object keyed by runtime UUID.
    static func parseRuntimes(_ data: Data) -> [SimulatorRuntime]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let dates = ISO8601DateFormatter()
        var runtimes: [SimulatorRuntime] = []
        for (key, value) in object {
            guard let entry = value as? [String: Any] else { continue }
            let identifier = entry["identifier"] as? String ?? key
            let runtimeIdentifier = entry["runtimeIdentifier"] as? String
            let version = entry["version"] as? String ?? "unknown"
            let rawPath = entry["path"] as? String
            let assetFolder = ["path", "parentImagePath", "parentMountPath"]
                .compactMap { entry[$0] as? String }
                .lazy.compactMap(assetFolder(in:)).first
            runtimes.append(SimulatorRuntime(
                identifier: identifier,
                platform: platform(runtimeIdentifier: runtimeIdentifier, platformIdentifier: entry["platformIdentifier"] as? String),
                version: version,
                build: entry["build"] as? String,
                path: assetFolder ?? rawPath.map(SafetyGuard.normalize),
                lastUsedAt: (entry["lastUsedAt"] as? String).flatMap(dates.date(from:)),
                sizeBytes: (entry["sizeBytes"] as? NSNumber)?.int64Value,
                runtimeIdentifier: runtimeIdentifier))
        }
        return runtimes.sorted {
            $0.platform != $1.platform ? $0.platform < $1.platform
                : compareVersions($0.version, $1.version) != .orderedSame ? compareVersions($0.version, $1.version) == .orderedDescending
                : $0.identifier < $1.identifier
        }
    }

    /// `simctl list devices booted -j`: {"devices": {runtimeIdentifier: [device]}}. Returns runtime UUIDs.
    static func parseBooted(_ data: Data, runtimes: [SimulatorRuntime]) -> Set<String>? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = object["devices"] as? [String: Any] else { return nil }
        var bootedKeys = Set<String>()
        for (runtimeKey, list) in devices {
            let entries = list as? [[String: Any]] ?? []
            if entries.contains(where: { ($0["state"] as? String) == "Booted" }) { bootedKeys.insert(runtimeKey) }
        }
        return Set(runtimes.filter { runtime in
            runtime.runtimeIdentifier.map(bootedKeys.contains) ?? false
        }.map(\.identifier))
    }

    /// ".../<hash>.asset" from any path inside it.
    fileprivate static func assetFolder(in path: String) -> String? {
        let components = SafetyGuard.normalize(path).split(separator: "/")
        guard let index = components.firstIndex(where: { $0.hasSuffix(".asset") }) else { return nil }
        return "/" + components[...index].joined(separator: "/")
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-18-6" gives "iOS"; else from the platform identifier.
    static func platform(runtimeIdentifier: String?, platformIdentifier: String?) -> String {
        let marker = "SimRuntime."
        if let id = runtimeIdentifier, let range = id.range(of: marker) {
            let rest = id[range.upperBound...]
            if let name = rest.split(separator: "-").first, !name.isEmpty { return String(name) }
        }
        switch platformIdentifier {
        case "com.apple.platform.iphonesimulator": return "iOS"
        case "com.apple.platform.watchsimulator": return "watchOS"
        case "com.apple.platform.appletvsimulator": return "tvOS"
        case "com.apple.platform.xrsimulator": return "visionOS"
        default: return "unknown"
        }
    }

    /// The device suffix of a runtime identifier: the part after the version ("com.apple.CoreSimulator.SimRuntime.
    /// iOS-27-2-iPhone19-4" gives "iPhone19-4"); nil for a general runtime or an identifier not in that form.
    public static func deviceSuffix(runtimeIdentifier: String) -> String? {
        guard let range = runtimeIdentifier.range(of: "SimRuntime.") else { return nil }
        let parts = runtimeIdentifier[range.upperBound...].split(separator: "-", omittingEmptySubsequences: false)
        let rest = parts.dropFirst().drop { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
        return rest.isEmpty ? nil : rest.joined(separator: "-")
    }

    /// Builds by their runs of digits (as numbers) and letters: "24B9020s" is higher than "24B5010". Nil is lowest.
    public static func compareBuilds(_ a: String?, _ b: String?) -> ComparisonResult {
        guard let a else { return b == nil ? .orderedSame : .orderedAscending }
        guard let b else { return .orderedDescending }
        let x = buildParts(a), y = buildParts(b)
        for (l, r) in zip(x, y) where l != r {
            switch (Int(l), Int(r)) {
            case let (li?, ri?): return li < ri ? .orderedAscending : .orderedDescending
            default: return l < r ? .orderedAscending : .orderedDescending
            }
        }
        return x.count == y.count ? .orderedSame : x.count < y.count ? .orderedAscending : .orderedDescending
    }

    private static func buildParts(_ build: String) -> [String] {
        var parts: [String] = []
        for character in build {
            if let last = parts.last?.last, last.isNumber == character.isNumber {
                parts[parts.count - 1].append(character)
            } else {
                parts.append(String(character))
            }
        }
        return parts
    }

    /// Numeric, component by component: "18.10" is newer than "18.9".
    public static func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    // MARK: - Running a tool

    /// Runs a tool without a shell, off the cooperative pool, with a timeout. Returns its output or why it failed.
    static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval = toolTimeout) async
        -> (data: Data?, problem: String?) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runBlocking(tool, arguments, timeout: timeout))
            }
        }
    }

    private static func runBlocking(_ tool: String, _ arguments: [String], timeout: TimeInterval) -> (data: Data?, problem: String?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let collected = OSAllocatedUnfairLock(initialState: Data())
        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            collected.withLock { $0.append(chunk) }
        }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            return (nil, "could not start (\(error.localizedDescription))")
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()  // our own child, never another process
            _ = finished.wait(timeout: .now() + 1)
            output.fileHandleForReading.readabilityHandler = nil
            return (nil, "timed out after \(Int(timeout)) s")
        }
        output.fileHandleForReading.readabilityHandler = nil
        let rest = output.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else { return (nil, "exited with status \(process.terminationStatus)") }
        return (collected.withLock { $0 } + rest, nil)
    }
}
