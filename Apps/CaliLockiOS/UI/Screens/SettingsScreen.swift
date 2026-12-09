import CaliLockCore
import CaliLockStudio
import SwiftUI
#if os(iOS) && canImport(FamilyControls)
import FamilyControls
#endif
#if os(iOS) && canImport(UIKit)
import UIKit
#endif

/// Interactive rules & setup: Screen Time, editable active hours, camera mirror, voice coach, haptics, equipment, and sync.
struct SettingsScreen: View {
    private enum ActivePINSheet: Identifiable {
        case setup
        case unlockSchedule
        case unlockAllowList
        case disablePIN

        var id: Int {
            switch self {
            case .setup: 0
            case .unlockSchedule: 1
            case .unlockAllowList: 2
            case .disablePIN: 3
            }
        }
    }

    let model: CaliLockAppModel
    @State private var showingPicker = false
    @State private var activePINSheet: ActivePINSheet?
    @State private var isSchedulePINUnlocked = false
    @Environment(\.openURL) private var openURL

    private var profile: UserProgressionProfile { model.machine.profile }
    private var prefs: IOSUserPreferences { model.preferences }
    private var isLocked: Bool { model.machine.isLocked }
    private var isScheduleGated: Bool {
        isLocked || (model.isPartnerPINRequired && !isSchedulePINUnlocked)
    }
    private var daysElapsed: Int {
        max(0, Calendar.current.dateComponents([.day], from: profile.startedAt, to: model.now).day ?? 0)
    }
    private var tier4Unlocked: Bool { daysElapsed >= ProgressionEngine.minTendonPrepDaysForTier4 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Settings").studioLabel(11.5)
                    .padding(.top, 18)
                Text("Your rules")
                    .posterStyle(58)
                    .padding(.top, 8)
                Text("The lock is only as fair as these. Change them any time you're not locked.")
                    .coachStyle(19, color: StudioPalette.boneLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                // MARK: Screen Time
                section("Screen Time") {
                    row(title: "Lock apps on this iPhone", detail: authorizationDetail) {
                        switch model.screenTime.authorization {
                        case .notDetermined:
                            Button("Allow") { Task { await model.requestScreenTimeAccess() } }
                                .buttonStyle(StudioPrimaryButtonStyle(fill: StudioPalette.volt, height: 36))
                                .frame(width: 92)
                        case .denied:
                            Button("Allow") { Task { await model.requestScreenTimeAccess() } }
                                .buttonStyle(StudioPrimaryButtonStyle(fill: StudioPalette.volt, height: 36))
                                .frame(width: 92)
                        case .approved:
                            statusTag("On", tint: StudioPalette.volt)
                        case .unavailable:
                            statusTag("Demo", tint: StudioPalette.boneTertiary)
                        }
                    }
                    Hairline()
                    row(title: "Always allowed", detail: "Phone stays allowed. Tap Edit to keep Messages, Maps, or other essentials open.") {
                        Button("Edit") {
                            if model.isPartnerPINRequired {
                                activePINSheet = .unlockAllowList
                            } else {
                                showingPicker = true
                            }
                        }
                            .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 36))
                            .frame(width: 80)
                            .disabled(model.screenTime.authorization != .approved)
                            .opacity(model.screenTime.authorization == .approved ? 1 : 0.4)
                    }
                    Hairline()
                    row(title: "Partner PIN", detail: partnerPINDetail) {
                        if profile.currentStage == .mastery {
                            if model.isPartnerPINRequired {
                                Button("Remove") { activePINSheet = .disablePIN }
                                    .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 36))
                                    .frame(width: 92)
                            } else {
                                Button("Set PIN") { activePINSheet = .setup }
                                    .buttonStyle(StudioPrimaryButtonStyle(fill: StudioPalette.volt, height: 36))
                                    .frame(width: 92)
                            }
                        } else {
                            statusTag("Mastery", tint: StudioPalette.boneTertiary)
                        }
                    }
                    Hairline()
                    row(title: "Preview lock screen", detail: "Walk through the shield, surface pick, and reset without waiting for the timer.") {
                        Button("Preview") { model.send(.previewLock) }
                            .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 36))
                            .frame(width: 92)
                    }
                }

                // MARK: Schedule
                section("Schedule") {
                    if model.isPartnerPINRequired && !isSchedulePINUnlocked && !isLocked {
                        row(title: "Schedule locked by Partner PIN", detail: "Ask your partner to enter the PIN to change active hours or snack cadence.") {
                            Button("Unlock") { activePINSheet = .unlockSchedule }
                                .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 36))
                                .frame(width: 88)
                        }
                        Hairline()
                    }
                    Group {
                    timePickerRow(title: "Weekday start", keyPath: \.weekdayStartMinute)
                    Hairline()
                    timePickerRow(title: "Weekday end", keyPath: \.weekdayEndMinute)
                    Hairline()
                    toggleRow(
                        title: "Weekend locks",
                        detail: profile.activeHours.enableWeekendLocks
                            ? "Active \(fmt(profile.activeHours.weekendStartMinute))–\(fmt(profile.activeHours.weekendEndMinute)) on weekends."
                            : "Weekends stay unlocked.",
                        isOn: Binding(
                            get: { profile.activeHours.enableWeekendLocks },
                            set: { enabled in
                                var updated = profile.activeHours
                                updated.enableWeekendLocks = enabled
                                model.updateActiveHours(updated)
                            }
                        )
                    )
                    if profile.activeHours.enableWeekendLocks {
                        Hairline()
                        timePickerRow(title: "Weekend start", keyPath: \.weekendStartMinute)
                        Hairline()
                        timePickerRow(title: "Weekend end", keyPath: \.weekendEndMinute)
                    }
                    Hairline()
                    if profile.currentStage == .mastery {
                        row(title: "Snack cadence", detail: "Between-anchor posture snacks (60–90 min).") {
                            Stepper(
                                "\(profile.effectiveSnackIntervalMinutes) min",
                                value: Binding(
                                    get: { profile.effectiveSnackIntervalMinutes },
                                    set: { model.updateCustomSnackInterval($0) }
                                ),
                                in: 60...90,
                                step: 5
                            )
                            .labelsHidden()
                            .overlay(alignment: .leading) {
                                Text("\(profile.effectiveSnackIntervalMinutes)m")
                                    .font(StudioType.ui(14, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(StudioPalette.volt)
                                    .offset(x: -44)
                            }
                        }
                    } else {
                        row(title: "Reset every", detail: "\(profile.effectiveSnackIntervalMinutes) minutes at \(profile.currentStage.displayName). Custom cadence unlocks at Mastery.") {
                            statusTag("\(profile.effectiveSnackIntervalMinutes) min", tint: StudioPalette.boneSecondary)
                        }
                    }
                    }
                    .disabled(isScheduleGated)
                    .opacity(isScheduleGated ? 0.5 : 1)
                }

                // MARK: Camera & Mirror
                section("Camera & mirror") {
                    toggleRow(
                        title: "Live camera preview",
                        detail: "Show your camera in Live Mirror and the corner preview during reps.",
                        isOn: Binding(
                            get: { prefs.showLiveCameraPreview },
                            set: { val in model.updatePreferences { $0.showLiveCameraPreview = val } }
                        )
                    )
                    Hairline()
                    toggleRow(
                        title: "Skeleton & joint angles",
                        detail: "Overlay live posture bones, joint arcs, and depth checks.",
                        isOn: Binding(
                            get: { prefs.showSkeletonOverlay },
                            set: { val in model.updatePreferences { $0.showSkeletonOverlay = val } }
                        )
                    )
                    Hairline()
                    toggleRow(
                        title: "Default to standing",
                        detail: "Pre-select apartment-quiet standing moves on the Choose screen.",
                        isOn: Binding(
                            get: { prefs.preferStandingByDefault },
                            set: { val in model.updatePreferences { $0.preferStandingByDefault = val } }
                        )
                    )
                }

                // MARK: Voice Coach & Haptics
                section("Coach & feel") {
                    toggleRow(
                        title: "Voice coaching",
                        detail: "Spoken move intros, form alerts, and victory chime. Ducks background audio.",
                        isOn: Binding(
                            get: { prefs.voiceCoachingEnabled },
                            set: { val in model.updatePreferences { $0.voiceCoachingEnabled = val } }
                        )
                    )
                    Hairline()
                    toggleRow(
                        title: "Announce rep counts",
                        detail: "Call out each rep as Vision or manual taps count it.",
                        isOn: Binding(
                            get: { prefs.announceRepCounts },
                            set: { val in model.updatePreferences { $0.announceRepCounts = val } }
                        )
                    )
                    .disabled(!prefs.voiceCoachingEnabled)
                    .opacity(prefs.voiceCoachingEnabled ? 1 : 0.45)
                    Hairline()
                    toggleRow(
                        title: "3–2–1 countdowns",
                        detail: "Voice and haptic ticks in the final three seconds of work and rest.",
                        isOn: Binding(
                            get: { prefs.announceCountdowns },
                            set: { val in model.updatePreferences { $0.announceCountdowns = val } }
                        )
                    )
                    Hairline()
                    toggleRow(
                        title: "Haptic feedback",
                        detail: "Tactile pulses on reps, phase shifts, and controls.",
                        isOn: Binding(
                            get: { prefs.hapticsEnabled },
                            set: { val in model.updatePreferences { $0.hapticsEnabled = val } }
                        )
                    )
                    Hairline()
                    row(title: "Check audio & haptics", detail: "Play a short sample cue right now.") {
                        Button("Test") { model.testVoiceAndHaptics() }
                            .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 36))
                            .frame(width: 80)
                    }
                }

                // MARK: Equipment & Baseline
                section("Equipment & baseline") {
                    toggleRow(
                        title: "Floor mat",
                        detail: "Include dead bugs, glute bridges, bird dogs, and planks.",
                        isOn: Binding(
                            get: { profile.equipment.hasFloorMat },
                            set: { val in model.updateEquipment { $0.hasFloorMat = val } }
                        )
                    )
                    Hairline()
                    toggleRow(
                        title: "Pull-up bar",
                        detail: gearCaption("Negative and strict pull-ups"),
                        isOn: Binding(
                            get: { profile.equipment.hasPullUpBar },
                            set: { val in model.updateEquipment { $0.hasPullUpBar = val } }
                        )
                    )
                    Hairline()
                    toggleRow(
                        title: "Parallettes",
                        detail: gearCaption("Parallette dips and L-sit holds"),
                        isOn: Binding(
                            get: { profile.equipment.hasParallettes },
                            set: { val in model.updateEquipment { $0.hasParallettes = val } }
                        )
                    )
                    Hairline()
                    row(title: "Resting heart rate", detail: "Baseline for Watch biometric effort scoring.") {
                        HStack(spacing: 10) {
                            Text("\(Int(profile.restingHeartRateBPM.rounded())) bpm")
                                .font(StudioType.ui(14, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(StudioPalette.bone)
                            Stepper(
                                "Resting heart rate",
                                value: Binding(
                                    get: { Int(profile.restingHeartRateBPM.rounded()) },
                                    set: { model.updateRestingHeartRate(Double($0)) }
                                ),
                                in: 40...110
                            )
                            .labelsHidden()
                        }
                    }
                }

                // MARK: Unlock Sync
                section("Unlock sync") {
                    row(title: "Mac and iPhone", detail: "Finish on either and both open, through your private iCloud.") {
                        HStack(spacing: 10) {
                            statusTag(
                                model.demo.isEnabled ? "Demo" : (model.isCloudKitSyncActive ? "iCloud" : "Local"),
                                tint: model.isCloudKitSyncActive ? StudioPalette.volt : StudioPalette.boneTertiary
                            )
                            Button(model.isSyncingNow ? "…" : "Sync") {
                                Task { await model.syncNow() }
                            }
                            .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 34))
                            .frame(width: 72)
                            .disabled(model.isSyncingNow)
                        }
                    }
                }
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, PhoneLayout.tabBarClearance)
        }
        .scrollIndicators(.hidden)
        .tint(StudioPalette.volt)
        #if os(iOS) && canImport(FamilyControls)
        .sheet(isPresented: $showingPicker) {
            AllowListPicker()
        }
        #endif
        .sheet(item: $activePINSheet) { sheet in
            pinSheetView(for: sheet)
        }
    }

    @ViewBuilder
    private func pinSheetView(for sheet: ActivePINSheet) -> some View {
        switch sheet {
        case .setup:
            PartnerPINSheet(
                mode: .setup,
                onVerify: { model.verifyPartnerPIN($0) },
                onSave: { model.configurePartnerPIN($0) },
                onSuccess: {
                    isSchedulePINUnlocked = false
                    activePINSheet = nil
                },
                onCancel: { activePINSheet = nil }
            )
        case .unlockSchedule:
            PartnerPINSheet(
                mode: .verify(
                    title: "Unlock schedule",
                    detail: "Enter the Partner PIN to edit active hours and Mastery snack cadence."
                ),
                onVerify: { model.verifyPartnerPIN($0) },
                onSave: { _ in .success(()) },
                onSuccess: {
                    isSchedulePINUnlocked = true
                    activePINSheet = nil
                },
                onCancel: { activePINSheet = nil }
            )
        case .unlockAllowList:
            PartnerPINSheet(
                mode: .verify(
                    title: "Edit allowed apps",
                    detail: "Enter the Partner PIN to modify the Screen Time always-allowed list."
                ),
                onVerify: { model.verifyPartnerPIN($0) },
                onSave: { _ in .success(()) },
                onSuccess: {
                    activePINSheet = nil
                    showingPicker = true
                },
                onCancel: { activePINSheet = nil }
            )
        case .disablePIN:
            PartnerPINSheet(
                mode: .verify(
                    title: "Remove Partner PIN",
                    detail: "Enter the current Partner PIN to turn off Mastery PIN protection."
                ),
                onVerify: { model.disablePartnerPIN(verifying: $0) },
                onSave: { _ in .success(()) },
                onSuccess: {
                    isSchedulePINUnlocked = false
                    activePINSheet = nil
                },
                onCancel: { activePINSheet = nil }
            )
        }
    }

    private var partnerPINDetail: String {
        if profile.currentStage != .mastery {
            return "Unlocks at Stage 4 Mastery — let a friend hold the PIN for Screen Time & rule changes."
        }
        return model.isPartnerPINRequired
            ? "Active — protects Screen Time allow-list, schedule edits, and Mastery overrides."
            : "Optional friend-held PIN protecting Screen Time allow-list, schedule, and overrides."
    }

    // MARK: Helpers

    private var authorizationDetail: String {
        switch model.screenTime.authorization {
        case .approved: "Screen Time access granted"
        case .denied: "Access was declined — tap Allow to enable app shielding"
        case .notDetermined: "Needs Screen Time access"
        case .unavailable: "Unavailable in the simulator — demo shield"
        }
    }

    private func gearCaption(_ moves: String) -> String {
        if tier4Unlocked { return "\(moves) join your Mastery circuits." }
        let remaining = max(0, ProgressionEngine.minTendonPrepDaysForTier4 - daysElapsed)
        return "\(moves) unlock after \(remaining) more days of tendon prep."
    }

    private func fmt(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    private func timePickerRow(title: String, keyPath: WritableKeyPath<ActiveHoursSchedule, Int>) -> some View {
        row(title: title, detail: "Locks fire inside your active window.") {
            DatePicker(
                title,
                selection: minuteBinding(for: keyPath),
                displayedComponents: .hourAndMinute
            )
            .labelsHidden()
            .colorScheme(.dark)
        }
    }

    private func minuteBinding(for keyPath: WritableKeyPath<ActiveHoursSchedule, Int>) -> Binding<Date> {
        let calendar = Calendar.current
        return Binding<Date>(
            get: {
                let minutes = min(max(profile.activeHours[keyPath: keyPath], 0), 1439)
                return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: model.now) ?? model.now
            },
            set: { newDate in
                let comps = calendar.dateComponents([.hour, .minute], from: newDate)
                let minutes = min(max((comps.hour ?? 0) * 60 + (comps.minute ?? 0), 0), 1439)
                var updated = profile.activeHours
                updated[keyPath: keyPath] = minutes
                model.updateActiveHours(updated)
            }
        )
    }

    private func toggleRow(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).coachStyle(17, weight: .medium)
                Text(detail)
                    .font(StudioType.ui(13, weight: .regular))
                    .foregroundStyle(StudioPalette.boneTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .tint(StudioPalette.volt)
        }
        .padding(.vertical, 14)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).studioLabel(11.5)
                .padding(.bottom, 4)
            content()
        }
        .padding(.top, 36)
    }

    private func row<Accessory: View>(title: String, detail: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).coachStyle(17, weight: .medium)
                Text(detail)
                    .font(StudioType.ui(13, weight: .regular))
                    .foregroundStyle(StudioPalette.boneTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            accessory()
        }
        .padding(.vertical, 14)
    }

    private func statusTag(_ text: String, tint: Color) -> some View {
        Text(text).studioLabel(10.5, color: tint)
    }
}

#if os(iOS) && canImport(FamilyControls)
/// The system allow-list picker, saved to the App Group for the shield to read.
private struct AllowListPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selection = ShieldStoreController().loadAllowList()

    var body: some View {
        NavigationStack {
            FamilyActivityPicker(selection: $selection)
                .navigationTitle("Always allowed")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            ShieldStoreController().saveAllowList(selection)
                            dismiss()
                        }
                    }
                }
        }
        .preferredColorScheme(.dark)
    }
}
#endif
