import Testing
@testable import CaliLockMacKit

@Suite("Single running copy")
struct SingleInstancePolicyTests {
    @Test("A lone copy runs whoever started it")
    func loneCopyRuns() {
        #expect(SingleInstancePolicy.decide(isLaunchAgentProcess: false, otherInstancePIDs: []) == .run(terminating: []))
        #expect(SingleInstancePolicy.decide(isLaunchAgentProcess: true, otherInstancePIDs: []) == .run(terminating: []))
    }

    @Test("The login agent's copy takes over from a copy opened by hand")
    func agentCopyWins() {
        #expect(SingleInstancePolicy.decide(isLaunchAgentProcess: true, otherInstancePIDs: [412]) == .run(terminating: [412]))
    }

    @Test("A copy opened by hand exits when another is already running")
    func manualCopyExits() {
        #expect(SingleInstancePolicy.decide(isLaunchAgentProcess: false, otherInstancePIDs: [412]) == .exitAsDuplicate)
    }

    @Test("Only launchd's job label marks the agent's copy")
    func detectsAgentProcess() {
        #expect(SingleInstancePolicy.isLaunchAgentProcess(environment: ["XPC_SERVICE_NAME": "com.saint.calilock"]))
        #expect(!SingleInstancePolicy.isLaunchAgentProcess(environment: ["XPC_SERVICE_NAME": "application.com.saint.calilock.294775789.294775794"]))
        #expect(!SingleInstancePolicy.isLaunchAgentProcess(environment: [:]))
    }
}
