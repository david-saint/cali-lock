import CaliLockCore
import CaliLockWatchKit
import Foundation
import Testing

@Suite("WristMotionRMSCalculator Gravity-Free Motion & Window Tests")
struct WristMotionRMSCalculatorTests {

    @Test("Computes exact 3-axis user acceleration RMS and outputs 0 G when stationary")
    func userAccelerationExactRMS() {
        var calc = WristMotionRMSCalculator(windowDurationSeconds: 1.5)
        #expect(calc.latestRMS == 0.0)

        // Stationary user acceleration is 0 G.
        let stationary = calc.ingestUserAcceleration(x: 0.0, y: 0.0, z: 0.0, at: 1.0)
        #expect(stationary == 0.0)

        // Reset and feed a known 3-4-5 vector magnitude (0.3, 0.4, 0.0) -> exact 0.5 G.
        calc.reset()
        let rms1 = calc.ingestUserAcceleration(x: 0.3, y: 0.4, z: 0.0, at: 2.0)
        #expect(abs(rms1 - 0.5) < 1e-9)

        // Second sample (0.0, 0.0, 0.5) also has magnitude 0.5 G -> RMS remains 0.5 G.
        let rms2 = calc.ingestUserAcceleration(x: 0.0, y: 0.0, z: 0.5, at: 2.5)
        #expect(abs(rms2 - 0.5) < 1e-9)
    }

    @Test("Raw accelerometer fallback removes 1 G gravity at any static orientation so stationary watch stays near 0 G")
    func rawAccelerometerGravityRemovalPreventsStationarySpoof() {
        let staticOrientations: [(Double, Double, Double)] = [
            (0.0, 0.0, -1.0),
            (0.6, 0.8, 0.0),
            (-0.57735, 0.57735, -0.57735)
        ]

        for (gx, gy, gz) in staticOrientations {
            var calc = WristMotionRMSCalculator(windowDurationSeconds: 1.5)
            for tick in 0..<40 {
                let t = Double(tick) * 0.04
                let rms = calc.ingestRawAccelerometer(
                    AccelerationVector(x: gx, y: gy, z: gz, timestamp: t)
                )
                #expect(rms < WristAccelBand.minimal.defaultMinWristAccelRMS)
            }
            #expect(calc.latestRMS < 1e-9)
        }
    }

    @Test("Dynamic rhythmic calisthenics oscillation on raw accelerometer yields RMS above moderateCyclic floor")
    func dynamicCyclicMotionProducesExpectedBandRMS() {
        var calc = WristMotionRMSCalculator(windowDurationSeconds: 1.5)

        // Simulate 25 Hz wrist oscillation (+/- 0.45 G at 1.5 Hz) superimposed on -1.0 G gravity.
        for tick in 0..<75 {
            let t = Double(tick) * 0.04
            let dynamicY = 0.45 * sin(2.0 * .pi * 1.5 * t)
            let dynamicZ = 0.25 * cos(2.0 * .pi * 1.5 * t)
            calc.ingestRawAccelerometer(
                AccelerationVector(x: 0.0, y: dynamicY, z: -1.0 + dynamicZ, timestamp: t)
            )
        }

        let finalRMS = calc.currentRMS(at: 3.0)
        #expect(finalRMS > WristAccelBand.moderateCyclic.defaultMinWristAccelRMS)
        #expect(finalRMS < 1.0)
    }

    @Test("Window pruning decays wrist RMS back to 0 G once motion stops and ignores non-finite samples")
    func windowPruningDecayAndNonFiniteSafety() {
        var calc = WristMotionRMSCalculator(windowDurationSeconds: 1.0, maxBufferedSamples: 16)

        for i in 0..<25 {
            calc.ingestUserAcceleration(x: 0.4, y: 0.0, z: 0.0, at: Double(i) * 0.04)
        }
        #expect(calc.bufferedSampleCount <= 16)
        #expect(abs(calc.latestRMS - 0.4) < 1e-9)

        // Non-finite sample does not corrupt RMS.
        let afterNaN = calc.ingestUserAcceleration(x: .nan, y: 0.2, z: 0.0, at: 1.0)
        #expect(afterNaN.isFinite)
        #expect(abs(afterNaN - 0.4) < 1e-9)

        // 2.5 seconds later with no new movement -> window prunes completely to 0.0 G.
        let decayed = calc.currentRMS(at: 3.5)
        #expect(decayed == 0.0)
        #expect(calc.bufferedSampleCount == 0)
    }
}
