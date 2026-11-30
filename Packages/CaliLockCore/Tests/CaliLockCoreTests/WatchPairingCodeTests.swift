@testable import CaliLockCore
import Foundation
import Testing

@Suite("Watch pairing code")
struct WatchPairingCodeTests {
    @Test("Generated codes use the unambiguous alphabet in two groups of five")
    func generated() {
        for _ in 0..<50 {
            let code = WatchPairingCode.generate()
            #expect(code.count == 11)
            #expect(code.split(separator: "-").map(\.count) == [5, 5])
            #expect(WatchPairingCode.normalize(code).allSatisfy { WatchPairingCode.alphabet.contains($0) })
        }
    }

    @Test("Case, spaces and dashes don't change the derived key")
    func normalisedKeysMatch() throws {
        let a = try WatchLANPairingCredential(pairingCode: "K7QF9-MX2HD")
        let b = try WatchLANPairingCredential(pairingCode: " k7qf9 mx2hd ")
        let c = try WatchLANPairingCredential(pairingCode: "K7QF9MX2HE")
        #expect(a == b)
        #expect(a != c)
        #expect(throws: WatchLANPairingError.self) { try WatchLANPairingCredential(pairingCode: "--ab--") }
    }

    @Test("Formatting groups any normalised code")
    func formatting() {
        #expect(WatchPairingCode.format("k7qf9mx2hd") == "K7QF9-MX2HD")
        #expect(WatchPairingCode.format("abc") == "ABC")
    }
}
