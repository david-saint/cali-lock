import Darwin
import Foundation
import os

// MARK: - Launchctl Types & Errors

/// Result returned by executing `/bin/launchctl`.
public struct LaunchctlExecutionResult: Sendable, Equatable {
    public let exitCode: Int32
    public let standardOutput: String
    public let standardError: String

    public init(exitCode: Int32, standardOutput: String = "", standardError: String = "") {
        self.exitCode = exitCode
        self.standardOutput = standardOutput
        self.standardError = standardError
    }
}

/// Errors thrown by `LaunchAgentInstaller`.
public enum LaunchAgentError: Error, Sendable, Equatable, LocalizedError {
    case invalidExecutablePath
    case launchctlFailed(command: String, exitCode: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .invalidExecutablePath:
            "LaunchAgent executable path must not be empty."
        case .launchctlFailed(let command, let exitCode, let stderr):
            if stderr.isEmpty {
                "launchctl \(command) failed with exit code \(exitCode)."
            } else {
                "launchctl \(command) failed with exit code \(exitCode): \(stderr)"
            }
        }
    }
}

// MARK: - LaunchAgentInstaller

/// Generates, installs, queries, and uninstalls `~/Library/LaunchAgents/com.saint.calilock.plist`
/// (`KeepAlive = true`, `RunAtLoad = true`, `ProcessType = "Interactive"`) via `/bin/launchctl`.
public struct LaunchAgentInstaller: LaunchAgentInstalling, Sendable {
    public typealias LaunchctlRunner = @Sendable (_ arguments: [String]) throws -> LaunchctlExecutionResult

    public let label: String
    public let plistURL: URL
    public let logsDirectory: URL
    public let uid: uid_t

    private let launchctlRunner: LaunchctlRunner

    public var standardOutLogURL: URL {
        logsDirectory.appendingPathComponent("\(label).stdout.log", isDirectory: false)
    }

    public var standardErrorLogURL: URL {
        logsDirectory.appendingPathComponent("\(label).stderr.log", isDirectory: false)
    }

    public var launchDomainTarget: String {
        "gui/\(uid)"
    }

    public var launchServiceTarget: String {
        "\(launchDomainTarget)/\(label)"
    }

    /// Standard production initializer targeting `~/Library/LaunchAgents/<label>.plist`
    /// and `/bin/launchctl` for the current user's GUI domain.
    public init(
        label: String = "com.saint.calilock",
        launchAgentsDirectory: URL? = nil
    ) {
        self.init(
            label: label,
            launchAgentsDirectory: launchAgentsDirectory,
            logsDirectory: nil,
            uid: getuid(),
            launchctlRunner: Self.liveLaunchctlRunner
        )
    }

    /// Injectable initializer for deterministic unit testing without touching the user's real `~/Library/LaunchAgents`
    /// or invoking live `/bin/launchctl`.
    public init(
        label: String = "com.saint.calilock",
        launchAgentsDirectory: URL? = nil,
        logsDirectory: URL? = nil,
        uid: uid_t = getuid(),
        launchctlRunner: @escaping LaunchctlRunner
    ) {
        self.label = label
        let home = FileManager.default.homeDirectoryForCurrentUser
        let agentsDir = launchAgentsDirectory ?? home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
        self.plistURL = agentsDir.appendingPathComponent("\(label).plist", isDirectory: false)

        if let logsDirectory {
            self.logsDirectory = logsDirectory
        } else {
            self.logsDirectory = home
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Logs", isDirectory: true)
                .appendingPathComponent("CaliLock", isDirectory: true)
        }
        self.uid = uid
        self.launchctlRunner = launchctlRunner
    }

    public func status() -> LaunchAgentStatus {
        let isInstalled = FileManager.default.fileExists(atPath: plistURL.path)
        var executablePath: String?
        var lastError: String?

        if isInstalled {
            do {
                let data = try Data(contentsOf: plistURL)
                let plist = try PropertyListSerialization.propertyList(
                    from: data,
                    options: [],
                    format: nil
                )
                if let dict = plist as? [String: Any],
                   let args = dict["ProgramArguments"] as? [String] {
                    executablePath = args.first
                }
            } catch {
                lastError = "Failed to read LaunchAgent plist: \(error.localizedDescription)"
            }
        }

        let isLoaded: Bool
        do {
            let result = try launchctlRunner(["print", launchServiceTarget])
            isLoaded = (result.exitCode == 0)
        } catch {
            isLoaded = false
            if lastError == nil {
                lastError = error.localizedDescription
            }
        }

        return LaunchAgentStatus(
            label: label,
            plistPath: plistURL.path,
            isInstalled: isInstalled,
            isLoaded: isLoaded,
            executablePath: executablePath,
            lastError: lastError
        )
    }

    public func renderPlistData(executablePath: String) throws -> Data {
        let trimmed = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LaunchAgentError.invalidExecutablePath
        }

        let payload: [String: Any] = [
            "Label": label,
            "ProgramArguments": [trimmed],
            "KeepAlive": true,
            "RunAtLoad": true,
            "ProcessType": "Interactive",
            "StandardOutPath": standardOutLogURL.path,
            "StandardErrorPath": standardErrorLogURL.path
        ]

        return try PropertyListSerialization.data(
            fromPropertyList: payload,
            format: .xml,
            options: 0
        )
    }

    public func install(
        executablePath: String,
        bootstrapWithLaunchctl: Bool
    ) throws -> LaunchAgentStatus {
        let trimmedPath = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = try renderPlistData(executablePath: trimmedPath)

        try FileManager.default.createDirectory(
            at: plistURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        // Best-effort creation of the log directory; never fail plist install if logs live outside a test sandbox.
        try? FileManager.default.createDirectory(
            at: logsDirectory,
            withIntermediateDirectories: true
        )
        try data.write(to: plistURL, options: [.atomic])

        var isLoaded = false
        if bootstrapWithLaunchctl {
            try bootstrapAgent()
            isLoaded = true
        }

        return LaunchAgentStatus(
            label: label,
            plistPath: plistURL.path,
            isInstalled: true,
            isLoaded: isLoaded,
            executablePath: trimmedPath,
            lastError: nil
        )
    }

    public func uninstall(bootoutWithLaunchctl: Bool) throws -> LaunchAgentStatus {
        if bootoutWithLaunchctl {
            let result = try launchctlRunner(["bootout", launchServiceTarget])
            if result.exitCode != 0 && !Self.isServiceNotLoadedResult(result) {
                throw LaunchAgentError.launchctlFailed(
                    command: "bootout",
                    exitCode: result.exitCode,
                    stderr: result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
        }

        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }

        return LaunchAgentStatus(
            label: label,
            plistPath: plistURL.path,
            isInstalled: false,
            isLoaded: false,
            executablePath: nil,
            lastError: nil
        )
    }

    // MARK: - Private launchctl Helpers

    private func bootstrapAgent() throws {
        let firstAttempt = try launchctlRunner(["bootstrap", launchDomainTarget, plistURL.path])
        if firstAttempt.exitCode == 0 {
            return
        }

        // If already loaded (common on update/re-install, exit 5 or 37), bootout cleanly and retry once.
        if Self.isAlreadyLoadedResult(firstAttempt) {
            _ = try? launchctlRunner(["bootout", launchServiceTarget])
            let retry = try launchctlRunner(["bootstrap", launchDomainTarget, plistURL.path])
            if retry.exitCode == 0 {
                return
            }
            throw LaunchAgentError.launchctlFailed(
                command: "bootstrap",
                exitCode: retry.exitCode,
                stderr: retry.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        throw LaunchAgentError.launchctlFailed(
            command: "bootstrap",
            exitCode: firstAttempt.exitCode,
            stderr: firstAttempt.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func isServiceNotLoadedResult(_ result: LaunchctlExecutionResult) -> Bool {
        if result.exitCode == 3 || result.exitCode == 113 {
            return true
        }
        let combined = (result.standardError + " " + result.standardOutput).lowercased()
        return combined.contains("could not find service")
            || combined.contains("no such process")
            || combined.contains("not loaded")
    }

    private static func isAlreadyLoadedResult(_ result: LaunchctlExecutionResult) -> Bool {
        if result.exitCode == 5 || result.exitCode == 37 {
            return true
        }
        let combined = (result.standardError + " " + result.standardOutput).lowercased()
        return combined.contains("already loaded")
            || combined.contains("already in progress")
            || combined.contains("input/output error")
    }

    private static func liveLaunchctlRunner(arguments: [String]) throws -> LaunchctlExecutionResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()

        // Drain stdout and stderr concurrently to avoid pipe buffer deadlocks.
        let outputLock = OSAllocatedUnfairLock(initialState: (stdout: Data(), stderr: Data()))
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
            outputLock.withLock { $0.stdout = data }
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
            outputLock.withLock { $0.stderr = data }
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        let captured = outputLock.withLock { $0 }
        let stdout = String(data: captured.stdout, encoding: .utf8) ?? ""
        let stderr = String(data: captured.stderr, encoding: .utf8) ?? ""
        return LaunchctlExecutionResult(
            exitCode: process.terminationStatus,
            standardOutput: stdout,
            standardError: stderr
        )
    }
}
