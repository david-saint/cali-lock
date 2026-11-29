import Foundation

/// Scaffold stub for Wave 2 `kiosk` worker.
/// Generates and bootstraps `~/Library/LaunchAgents/com.saint.calilock.plist`
/// (`KeepAlive = true`, `RunAtLoad = true`).
public struct LaunchAgentInstaller: LaunchAgentInstalling, Sendable {
    public let label: String
    public let plistURL: URL

    public init(
        label: String = "com.saint.calilock",
        launchAgentsDirectory: URL? = nil
    ) {
        self.label = label
        let directory = launchAgentsDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
        self.plistURL = directory.appendingPathComponent("\(label).plist", isDirectory: false)
    }

    public func status() -> LaunchAgentStatus {
        LaunchAgentStatus(
            label: label,
            plistPath: plistURL.path,
            isInstalled: FileManager.default.fileExists(atPath: plistURL.path),
            isLoaded: false
        )
    }

    public func renderPlistData(executablePath: String) throws -> Data {
        let payload: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": true
        ]
        return try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0)
    }

    public func install(executablePath: String, bootstrapWithLaunchctl: Bool) throws -> LaunchAgentStatus {
        _ = bootstrapWithLaunchctl
        let data = try renderPlistData(executablePath: executablePath)
        try FileManager.default.createDirectory(
            at: plistURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: plistURL, options: [.atomic])
        return LaunchAgentStatus(
            label: label,
            plistPath: plistURL.path,
            isInstalled: true,
            isLoaded: false,
            executablePath: executablePath
        )
    }

    public func uninstall(bootoutWithLaunchctl: Bool) throws -> LaunchAgentStatus {
        _ = bootoutWithLaunchctl
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
        return LaunchAgentStatus(
            label: label,
            plistPath: plistURL.path,
            isInstalled: false,
            isLoaded: false
        )
    }
}
