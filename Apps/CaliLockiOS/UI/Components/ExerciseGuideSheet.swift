import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Interactive form guide sheet for any catalog exercise: animated CALI loop, camera framing cue,
/// step-by-step coaching cues, and target joint biomechanics.
struct ExerciseGuideSheet: View {
    let exercise: ExerciseSpec
    @Environment(\.dismiss) private var dismiss

    private var shortTitle: String {
        ExerciseCopy.shortName(for: exercise.id, fallback: exercise.name)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CaliMascotVideoView(
                        exerciseId: exercise.id,
                        isPlaying: true,
                        glow: exercise.requiresFloorMat ? nil : StudioPalette.volt,
                        accessibilityLabel: Text("CALI demonstrating \(shortTitle)")
                    )
                    .frame(height: 240)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)

                    HStack(spacing: 10) {
                        Text(exercise.pattern.displayName).studioLabel(11, color: StudioPalette.volt)
                        Text("Tier \(exercise.tier)").studioLabel(11)
                        Text(exercise.requiresFloorMat ? "Floor mat" : "Standing quiet").studioLabel(11)
                    }
                    .padding(.top, 16)

                    Text(exercise.name)
                        .posterStyle(36)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)

                    // Camera framing section
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Camera framing", systemImage: "camera.viewfinder")
                            .studioLabel(11, color: StudioPalette.volt)
                        Text(exercise.coaching.framingCue)
                            .coachStyle(16, color: StudioPalette.bone)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 24)

                    Hairline().padding(.top, 20)

                    // Step-by-step cues
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Form cues").studioLabel(11)
                        ForEach(Array(exercise.coaching.cues.enumerated()), id: \.offset) { index, cue in
                            HStack(alignment: .top, spacing: 12) {
                                Text("\(index + 1)")
                                    .font(StudioType.ui(12, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(StudioPalette.ground)
                                    .frame(width: 22, height: 22)
                                    .background(StudioPalette.volt, in: Circle())
                                Text(cue)
                                    .coachStyle(16, color: StudioPalette.boneLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, 20)

                    // Biomechanics / tracking readout
                    Hairline().padding(.top, 20)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Tracking target").studioLabel(11)
                        Text(trackingSummary)
                            .font(StudioType.ui(14, weight: .medium))
                            .foregroundStyle(StudioPalette.boneSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !exercise.visionSpec.formChecks.isEmpty {
                            ForEach(exercise.visionSpec.formChecks, id: \.id) { check in
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark.shield")
                                        .font(.system(size: 13))
                                        .foregroundStyle(StudioPalette.volt)
                                    Text(check.faultCue)
                                        .font(StudioType.ui(13.5))
                                        .foregroundStyle(StudioPalette.boneSecondary)
                                }
                            }
                        }
                    }
                    .padding(.top, 20)
                }
                .padding(.horizontal, PhoneLayout.side)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(StudioPalette.ground.ignoresSafeArea())
            .inlineNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(StudioPalette.volt)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var trackingSummary: String {
        let spec = exercise.visionSpec
        let joint = spec.primaryTriplet.count == 3 ? spec.primaryTriplet[1].rawValue.capitalized : "Body"
        switch spec.trackingMode {
        case .isotonicRep:
            if let down = spec.downThresholdDeg {
                return "Rep counting on \(joint) · reach under \(Int(down))° for full depth."
            }
            return "Rep counting tracked on \(joint)."
        case .isometricHold:
            if let minD = spec.holdMinValidDeg, let maxD = spec.holdMaxValidDeg {
                return "Isometric hold · keep \(joint) between \(Int(minD))° and \(Int(maxD))°."
            }
            return "Isometric hold tracked continuously."
        case .rhythmicCadence:
            return "Steady rhythmic pace tracked by camera & wrist motion."
        }
    }
}
