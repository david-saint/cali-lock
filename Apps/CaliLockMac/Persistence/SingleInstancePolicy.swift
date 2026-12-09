import Foundation

/// Decides which CaliLock process keeps running when more than one is alive.
///
/// launchd starts the login agent's copy directly, bypassing Launch Services' one-copy rule, so a
/// copy opened by hand and the agent's copy can run side by side and each fire its own lock session.
/// The agent's copy always wins: it is the one launchd keeps alive and restarts at login.
public enum SingleInstancePolicy {
    public enum Decision: Equatable, Sendable {
        /// Keep running and quit these other copies.
        case run(terminating: [pid_t])
        /// Another copy is already running; this one should exit without starting a scheduler.
        case exitAsDuplicate
    }

    /// True when launchd started this process for the CaliLock login agent.
    /// launchd sets `XPC_SERVICE_NAME` to the job label; Launch Services uses `application.<bundle id>.…`.
    public static func isLaunchAgentProcess(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        agentLabel: String = "com.saint.calilock"
    ) -> Bool {
        environment["XPC_SERVICE_NAME"] == agentLabel
    }

    public static func decide(isLaunchAgentProcess: Bool, otherInstancePIDs: [pid_t]) -> Decision {
        if otherInstancePIDs.isEmpty {
            return .run(terminating: [])
        }
        return isLaunchAgentProcess ? .run(terminating: otherInstancePIDs) : .exitAsDuplicate
    }
}
