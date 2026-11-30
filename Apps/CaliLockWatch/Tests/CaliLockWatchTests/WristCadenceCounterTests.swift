@testable import CaliLockWatchKit
import Foundation
import Testing

@Suite("Wrist cadence counter")
struct WristCadenceCounterTests {
    /// A march-like swing: |a| follows a rectified sine at `hz` beats per second, sampled at 25 Hz.
    private func swing(hz: Double, seconds: Double, peakG: Double, start: TimeInterval = 0) -> [AccelerationVector] {
        let rate = 25.0
        return (0..<Int(seconds * rate)).map { i in
            let t = start + Double(i) / rate
            let magnitude = peakG * abs(sin(Double.pi * hz * t))
            return AccelerationVector(x: magnitude * 0.6, y: magnitude * 0.8, z: 0, timestamp: t)
        }
    }

    @Test("Counts one beat per swing at an ordinary march pace")
    func marchPace() {
        var counter = WristCadenceCounter()
        for sample in swing(hz: 1.8, seconds: 10, peakG: 0.9) { counter.ingest(sample) }
        #expect((17...19).contains(counter.count))

        var gentle = WristCadenceCounter()
        for sample in swing(hz: 2.2, seconds: 10, peakG: 0.35) { gentle.ingest(sample) }
        #expect((20...22).contains(gentle.count))
    }

    @Test("Stillness and low-level tremor never count")
    func stillness() {
        var counter = WristCadenceCounter()
        for sample in swing(hz: 6, seconds: 10, peakG: 0.12) { counter.ingest(sample) }
        for sample in swing(hz: 6, seconds: 10, peakG: 0.3, start: 10) { counter.ingest(sample) }
        #expect(counter.count == 0)
    }

    @Test("The refractory gap caps fast buzzing well below the raw rate")
    func buzzing() {
        var counter = WristCadenceCounter(configuration: .init(smoothing: 1.0))
        for sample in swing(hz: 8, seconds: 5, peakG: 1.2) { counter.ingest(sample) }
        #expect(counter.count <= Int(5 / 0.28) + 1)
    }

    @Test("Non-finite and out-of-order samples are ignored; reset clears the count")
    func robustness() {
        var counter = WristCadenceCounter()
        let nanCounted = counter.ingest(AccelerationVector(x: .nan, y: 0, z: 0, timestamp: 1))
        #expect(!nanCounted)
        for sample in swing(hz: 1.5, seconds: 4, peakG: 0.9, start: 10) { counter.ingest(sample) }
        let counted = counter.count
        #expect(counted > 0)
        let lateCounted = counter.ingest(AccelerationVector(x: 2, y: 2, z: 2, timestamp: 0))
        #expect(!lateCounted)
        #expect(counter.count == counted)
        counter.reset()
        #expect(counter.count == 0)
        #expect(counter.smoothedMagnitudeG == 0)
        #expect(counter.midlineG == 0)
    }
}
