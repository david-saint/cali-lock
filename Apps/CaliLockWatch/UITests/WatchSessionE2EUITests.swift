import XCTest

/// Drives the watch through a Mac-led session end to end. Needs a Mac on the same network playing the lock session
/// with the same pairing code (the scratch `WatchHarness`, or CaliLock itself), so it only runs when asked:
/// `TEST_RUNNER_CALI_E2E_CODE=K7QF9-MX2HD xcodebuild test -scheme CaliLockWatch -destination 'platform=watchOS Simulator,…'`
@MainActor
final class WatchSessionE2EUITests: XCTestCase {
    func testHeadsUpChoiceThroughProof() throws {
        let code = try XCTUnwrap(
            ProcessInfo.processInfo.environment["CALI_E2E_CODE"],
            "Set TEST_RUNNER_CALI_E2E_CODE to run the end-to-end watch session."
        )
        let app = XCUIApplication()
        app.launchArguments += ["-CaliPairingCode", code]
        app.launch()

        // HealthKit asks once per install, at launch (never mid-session); allow it so heart rate streams.
        allowHealthAccessIfAsked(in: app)

        // Heads-up from the Mac: pick Standing quiet.
        let standing = app.buttons["Standing quiet, Hinge, squat, march"]
        XCTAssertTrue(standing.waitForExistence(timeout: 120), "No heads-up arrived from the Mac")
        standing.tap()
        XCTAssertTrue(app.staticTexts["Got it. Starting soon."].waitForExistence(timeout: 10), "The choice didn't register on the watch")

        // Proof: the Mac's verified finish. Stay on it so the harness can photograph it.
        XCTAssertTrue(app.staticTexts["91%"].firstMatch.waitForExistence(timeout: 120), "No proof screen")
        Thread.sleep(forTimeInterval: 12)
        XCTAssertTrue(app.staticTexts["91%"].firstMatch.exists, "Proof screen did not stay up")
    }

    /// Walks the HealthKit sheet, which watchOS draws in Carousel (the system shell), not in the app:
    /// Review, then on each page (write, then read) turn on "All Requested Data Below" and confirm.
    private func allowHealthAccessIfAsked(in app: XCUIApplication) {
        let system = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        let review = system.buttons["Review"].firstMatch
        guard review.waitForExistence(timeout: 15) else { return }
        review.tap()
        sleep(2)
        for _ in 0..<6 {
            // Read access asks how far back to share: pick the smallest window.
            let window = system.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH %@", "Past 30 Days")).firstMatch
            for _ in 0..<4 where !window.exists || !window.isHittable {
                guard system.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "How much data")).firstMatch.exists else { break }
                XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
                sleep(1)
            }
            if window.exists, window.isHittable {
                window.tap()
                sleep(1)
            }
            let toggle = system.cells["UIA.Health.WatchAuthSheet.SwitchCellALL_REQUESTED_DATA"].switches.firstMatch
            if toggle.waitForExistence(timeout: 4), (toggle.value as? String) != "1" {
                toggle.tap()
            }
            // The confirm button sits at the end of a lazily loaded list; swipes don't scroll it, the crown does.
            var confirm: XCUIElement?
            for _ in 0..<10 {
                // "Next" / "Allow" are list cells, not buttons.
                let match = system.descendants(matching: .any)
                    .matching(NSPredicate(format: "label IN %@", ["Next", "Allow", "Done", "Continue"]))
                    .firstMatch
                confirm = match.exists && match.isHittable ? match : nil
                if confirm != nil { break }
                XCUIDevice.shared.rotateDigitalCrown(delta: 1.0)
                sleep(1)
            }
            print("HEALTH SHEET confirm: \(confirm?.label ?? "none")")
            guard let confirm else { break }
            confirm.tap()
            sleep(2)
            if !system.buttons["BackButton"].exists { break } // the sheet closed
        }
    }
}
