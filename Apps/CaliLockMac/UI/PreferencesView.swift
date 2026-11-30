import CaliLockCore
import SwiftUI

/// Tabs available inside CaliLock's macOS Preferences window.
public enum PreferencesTab: String, CaseIterable, Hashable, Sendable {
    case schedule
    case equipment
    case sensorsAndAudio
    case emergencyValve

    public var title: String {
        switch self {
        case .schedule: "Schedule"
        case .equipment: "Equipment"
        case .sensorsAndAudio: "Sensors & audio"
        case .emergencyValve: "Emergency valve"
        }
    }

    public var systemImage: String {
        switch self {
        case .schedule: "calendar.badge.clock"
        case .equipment: "figure.strengthtraining.functional"
        case .sensorsAndAudio: "waveform.and.person.filled"
        case .emergencyValve: "key.horizontal"
        }
    }
}

/// Native macOS preferences window covering Schedule, Equipment & Tendon Prep,
/// Sensors & Audio Coaching, LaunchAgent persistence, and the Emergency Escape Valve.
public struct PreferencesView: View {
    private let coordinator: AppSessionCoordinator
    @State private var selectedTab: PreferencesTab

    public init(
        coordinator: AppSessionCoordinator,
        initialTab: PreferencesTab = .schedule
    ) {
        self.coordinator = coordinator
        self._selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        VStack(spacing: 0) {
            PreferencesToolbarStrip(selectedTab: $selectedTab)

            Rectangle()
                .fill(DirectionCTheme.hairline)
                .frame(height: 1)

            Group {
                switch selectedTab {
                case .schedule:
                    SchedulePreferencesTab(coordinator: coordinator)
                case .equipment:
                    EquipmentPreferencesTab(coordinator: coordinator)
                case .sensorsAndAudio:
                    SensorsAndAudioPreferencesTab(coordinator: coordinator)
                case .emergencyValve:
                    EmergencyValvePreferencesTab(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 600, idealWidth: 640, minHeight: 580, idealHeight: 620)
        .foregroundStyle(DirectionCTheme.bone)
        .tint(DirectionCTheme.volt)
        .formStyle(PrefsFormStyle())
        .labeledContentStyle(PrefsRowStyle())
        .toggleStyle(PrefsSwitchRow())
        .background(DirectionCTheme.ground)
        .background(StudioWindowChrome())
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Studio Black form chrome

/// Sections sit straight on the ground: a header one step above the rows, a hairline over each row, no card fills.
private struct PrefsFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        // ScrollView keeps a 17 pt indicator gutter on the right once content overflows; laying the page out at the
        // full width keeps both margins 32 pt and lets the scroller float over the right one, as the grouped Form did.
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    ForEach(sections: configuration.content) { section in
                        VStack(alignment: .leading, spacing: 0) {
                            section.header
                                .font(.system(size: 15, weight: .semibold))
                                .padding(.bottom, 10)
                            ForEach(subviews: section.content) { row in
                                Rectangle().fill(DirectionCTheme.hairline).frame(height: 1)
                                // One 24 pt control height for every single-line row, so toggles, pop-ups and steppers
                                // share one pitch; taller rows grow from it.
                                row
                                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                                    .padding(.vertical, 10)
                            }
                            if !section.footer.isEmpty {
                                section.footer
                                    .prefsCaption()
                                    .padding(.top, 8)
                                    // The last row's 10 pt inset, so a footer-ended section sits as far from the next one.
                                    .padding(.bottom, 10)
                            }
                        }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 28)
                .frame(width: proxy.size.width)
            }
        }
    }
}

/// Label on the leading edge, value or control on the trailing edge, sharing a baseline. Content keeps its own
/// colour (a foregroundStyle here would dim TextField text).
private struct PrefsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline) {
            configuration.label.modifier(PrefsDimsWhenDisabled())
            Spacer(minLength: 16)
            configuration.content
        }
    }
}

/// The system switch on the trailing edge, centred on the row so it stays level with a label that has a caption
/// under it. The switch carries the label for accessibility; the visible copy is hidden from it.
private struct PrefsSwitchRow: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
                .modifier(PrefsDimsWhenDisabled())
                .accessibilityHidden(true)
            Spacer(minLength: 16)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }
}

private struct PrefsDimsWhenDisabled: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.opacity(isEnabled ? 1 : 0.45)
    }
}

private extension View {
    /// The one Preferences caption: footers and in-row explanations, informative so ≥ 66 % bone.
    func prefsCaption() -> some View {
        font(.system(size: 11.5)).foregroundStyle(DirectionCTheme.boneSecondary)
    }
}


private struct PreferencesToolbarStrip: View {
    @Binding var selectedTab: PreferencesTab
    @Namespace private var underlineNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(PreferencesTab.allCases, id: \.self) { tab in
                let isSelected = (tab == selectedTab)
                Button {
                    withAnimation(reduceMotion ? nil : DirectionCTheme.Motion.base) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            // One weight in both states, so a symbol never shifts when selected; colour carries selection.
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(isSelected ? DirectionCTheme.volt : DirectionCTheme.boneSecondary)
                            .frame(height: 20)

                        Text(tab.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? DirectionCTheme.bone : DirectionCTheme.boneSecondary)
                    }
                    .frame(minWidth: 108)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) {
                        if isSelected {
                            Capsule()
                                .fill(DirectionCTheme.volt)
                                .frame(width: 32, height: 2)
                                .matchedGeometryEffect(id: "tabUnderline", in: underlineNamespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(DirectionCTheme.ground)
    }
}

// MARK: - 1. Schedule Tab

struct SchedulePreferencesTab: View {
    let coordinator: AppSessionCoordinator
    @Environment(\.locale) private var locale
    @State private var isRequestingCalendar = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                timePicker("Weekday start", \.weekdayStartMinute)

                timePicker("Weekday end", \.weekdayEndMinute)
            } header: {
                Text("Weekday active hours")
            } footer: {
                Text("Scheduled locks and their 2-minute heads-up only happen inside these hours.")
            }

            Section("Weekend schedule") {
                Toggle(
                    "Enable weekend locks",
                    isOn: Binding(
                        get: { coordinator.profile.activeHours.enableWeekendLocks },
                        set: { enabled in
                            var updated = coordinator.profile.activeHours
                            updated.enableWeekendLocks = enabled
                            coordinator.updateActiveHours(updated)
                        }
                    )
                )

                timePicker("Weekend start", \.weekendStartMinute)
                .disabled(!coordinator.profile.activeHours.enableWeekendLocks)

                timePicker("Weekend end", \.weekendEndMinute)
                .disabled(!coordinator.profile.activeHours.enableWeekendLocks)
            }

            Section("Call & calendar deferral") {
                Toggle(
                    "Defer during active microphone or camera calls",
                    isOn: Binding(
                        get: { coordinator.preferences.deferDuringActiveCalls },
                        set: { coordinator.setDeferDuringActiveCalls($0) }
                    )
                )

                Toggle(
                    "Defer during busy calendar meetings",
                    isOn: Binding(
                        get: { coordinator.preferences.deferDuringCalendarMeetings },
                        set: { coordinator.setDeferDuringCalendarMeetings($0) }
                    )
                )

                LabeledContent("Right now") {
                    Text(callDeferralStatusLabel)
                        .foregroundStyle(callStatusAccent)
                        .multilineTextAlignment(.trailing)
                }

                HStack {
                    Text("Locks wait until 2 minutes after a meeting ends.")
                        .prefsCaption()
                    Spacer()
                    switch coordinator.calendarAccess {
                    case .notDetermined:
                        Button(isRequestingCalendar ? "Requesting…" : "Request calendar access") {
                            isRequestingCalendar = true
                            Task {
                                await coordinator.requestCalendarAccess()
                                isRequestingCalendar = false
                            }
                        }
                        .disabled(isRequestingCalendar)
                    case .denied:
                        Button("Open System Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                openURL(url)
                            }
                        }
                    case .granted:
                        EmptyView()
                    }
                }
            }
        }
        .environment(\.timeZone, coordinator.displayCalendar.timeZone)
        .environment(\.calendar, coordinator.displayCalendar)
    }

    private var callDeferralStatusLabel: String {
        let status = coordinator.activeCallStatus
        if status.isInCalendarMeeting {
            if let title = status.activeMeetingTitle, !title.isEmpty {
                return "Meeting active: \(title)"
            }
            return "Calendar meeting active"
        }
        if status.isMicrophoneActive || status.isCameraInUseByOtherApp {
            return "On a call, so locks wait"
        }
        if let end = status.deferralEndDate(from: coordinator.currentTime) {
            return "Locks resume at \(MenuBarFormat.clockString(end, calendar: coordinator.displayCalendar, locale: locale))"
        }
        if coordinator.preferences.deferDuringCalendarMeetings, coordinator.calendarAccess != .granted {
            return "Calendar not connected"
        }
        return "No call or meeting"
    }

    private var callStatusAccent: Color {
        coordinator.activeCallStatus.shouldDeferLock(at: coordinator.currentTime)
            ? DirectionCTheme.coral
            : DirectionCTheme.boneSecondary
    }

    /// Native macOS time-of-day picker with keyboard entry, 1-minute precision, VoiceOver support,
    /// localized meridiem sizing, and DST-safe wall-clock hour/minute conversion.
    private func timePicker(_ title: String, _ minute: WritableKeyPath<ActiveHoursSchedule, Int>) -> some View {
        LabeledContent(title) {
            DatePicker(
                title,
                selection: minuteBinding(for: minute),
                displayedComponents: .hourAndMinute
            )
            .labelsHidden()
            .datePickerStyle(.stepperField)
            .fixedSize()
            // The AppKit stepper draws 3 pt past its frame; keep it inside the row like the switches.
            .padding(.trailing, 3)
        }
    }

    private func minuteBinding(for minute: WritableKeyPath<ActiveHoursSchedule, Int>) -> Binding<Date> {
        Binding<Date>(
            get: {
                Self.wallClockDate(
                    forMinuteOfDay: coordinator.profile.activeHours[keyPath: minute],
                    reference: coordinator.currentTime,
                    calendar: coordinator.displayCalendar
                )
            },
            set: { newDate in
                let minutes = Self.minuteOfDay(from: newDate, calendar: coordinator.displayCalendar)
                var updated = coordinator.profile.activeHours
                guard updated[keyPath: minute] != minutes else { return }
                updated[keyPath: minute] = minutes
                coordinator.updateActiveHours(updated)
            }
        )
    }

    /// Maps a clamped minute-of-day (`0...1439`) onto the same wall-clock hour and minute as `reference`,
    /// avoiding DST drift that `startOfDay + minutes` introduces on 23- or 25-hour days.
    static func wallClockDate(forMinuteOfDay minute: Int, reference: Date, calendar: Calendar) -> Date {
        let clamped = min(max(minute, 0), 1439)
        let hour = clamped / 60
        let minPart = clamped % 60
        if let exact = calendar.date(bySettingHour: hour, minute: minPart, second: 0, of: reference) {
            return exact
        }
        var comps = calendar.dateComponents([.year, .month, .day], from: reference)
        comps.hour = hour
        comps.minute = minPart
        comps.second = 0
        return calendar.date(from: comps) ?? reference
    }

    /// Extracts a clamped minute-of-day (`0...1439`) from `date` in `calendar`.
    static func minuteOfDay(from date: Date, calendar: Calendar) -> Int {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return min(max(minutes, 0), 1439)
    }
}

// MARK: - 2. Equipment Tab

struct EquipmentPreferencesTab: View {
    let coordinator: AppSessionCoordinator
    @Environment(\.locale) private var locale

    var body: some View {
        Form {
            Section("Tendon prep") {
                let tendon = TendonPrepProgressModel(
                    progressFraction: coordinator.tendonPrepProgressFraction,
                    weeksElapsed: coordinator.weeksTendonPrepElapsed,
                    isUnlocked: coordinator.isTier4GearUnlocked
                )
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if tendon.isComplete {
                            // Bone, like the popover: a done milestone is calm; volt stays the work accent.
                            Text("Complete")
                                .font(DirectionCTheme.displayHeavy(34))
                        } else {
                            let days = coordinator.tendonPrepDaysRemaining
                            Text("\(days)")
                                .font(DirectionCTheme.displayHeavy(44).monospacedDigit())
                            Text(days == 1 ? "day" : "days")
                                .font(DirectionCTheme.displayHeavy(18))
                                .foregroundStyle(DirectionCTheme.boneSecondary)
                            Spacer()
                            Text(tendon.label)
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .foregroundStyle(DirectionCTheme.boneSecondary)
                        }
                    }
                    // Trim the display face's tall line box so the bar groups with the count it measures; either hero
                    // sits 14 pt under the hairline and its baseline 12.5 pt over the bar (measured at 2x).
                    .padding(.top, tendon.isComplete ? -5 : -8)
                    .padding(.bottom, tendon.isComplete ? -9 : -13)

                    TendonPrepSegments(model: tendon)

                    if !tendon.isComplete {
                        Text(Self.tendonGateLine(coordinator.profile.equipment, on: unlockDateText))
                            .foregroundStyle(DirectionCTheme.boneSecondary)
                    }

                    Text(Self.tendonPrepFootnote(coordinator.profile.equipment, unlocked: coordinator.isTier4GearUnlocked))
                        .prefsCaption()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Optional gear") {
                Toggle(
                    isOn: Binding(
                        get: { coordinator.profile.equipment.hasPullUpBar },
                        set: { enabled in
                            coordinator.updateEquipment { $0.hasPullUpBar = enabled }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pull-up bar")
                        Text(optionalGearCaption(for: "negative and strict pull-ups", owned: coordinator.profile.equipment.hasPullUpBar))
                            .prefsCaption()
                    }
                }

                Toggle(
                    isOn: Binding(
                        get: { coordinator.profile.equipment.hasParallettes },
                        set: { enabled in
                            coordinator.updateEquipment { $0.hasParallettes = enabled }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Parallettes")
                        Text(optionalGearCaption(for: "parallette dips and L-sit holds", owned: coordinator.profile.equipment.hasParallettes))
                            .prefsCaption()
                    }
                }
            }

            Section("Space & noise preferences") {
                Toggle(
                    isOn: Binding(
                        get: { coordinator.profile.equipment.hasFloorMat },
                        set: { enabled in
                            coordinator.updateEquipment { $0.hasFloorMat = enabled }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Floor mat")
                        Text("Adds floor moves: dead bug, bird dog, glute bridge and forearm plank.")
                            .prefsCaption()
                    }
                }

                Toggle(
                    isOn: Binding(
                        get: { coordinator.preferStandingQuiet },
                        set: { coordinator.setPreferStandingQuiet($0) }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Prefer standing quiet")
                        Text("Starts workouts in apartment-quiet standing mode by default. You can still switch to Floor during any lock.")
                            .prefsCaption()
                    }
                }
            }
        }
    }

    /// The gate depends only on days: start of the first day plus 42 days, written in the display calendar.
    private var unlockDateText: String {
        let calendar = coordinator.displayCalendar
        let start = calendar.startOfDay(for: coordinator.profile.startedAt)
        let unlock = calendar.date(byAdding: .day, value: ProgressionEngine.minTendonPrepDaysForTier4, to: start) ?? start
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return unlock.formatted(style.weekday(.abbreviated).month(.abbreviated).day())
    }

    static func tendonPrepFootnote(_ gear: UserEquipmentConfig, unlocked: Bool) -> String {
        guard unlocked else { return "Tendons adapt more slowly than muscle, so those moves wait six weeks." }
        switch (gear.hasPullUpBar, gear.hasParallettes) {
        case (true, true): return "Your pull-up bar and parallette moves are in your circuits."
        case (true, false): return "Parallette moves join your circuits once you turn them on below."
        case (false, true): return "Pull-up bar moves join your circuits once you turn it on below."
        case (false, false): return "Pull-up bar and parallette moves join your circuits once you turn them on below."
        }
    }

    static func tendonGateLine(_ gear: UserEquipmentConfig, on unlockDateText: String) -> String {
        let owned = [gear.hasPullUpBar ? "negative and strict pull-ups" : nil,
                     gear.hasParallettes ? "parallette dips and L-sit holds" : nil].compactMap { $0 }
        if owned.isEmpty { return "Pull-up bar and parallette moves open on \(unlockDateText)." }
        if owned.count == 2 { return "Pull-up bar and parallette moves join your circuits on \(unlockDateText)." }
        return "\(RestCopy.capitalizedFirst(owned[0])) join your circuits on \(unlockDateText)."
    }

    private func optionalGearCaption(for unlocks: String, owned: Bool) -> String {
        if coordinator.isTier4GearUnlocked { return "Adds \(unlocks)." }
        let joins = "\(RestCopy.capitalizedFirst(unlocks)) join when tendon prep ends."
        return owned ? joins : "Got one? Turn it on now. \(joins)"
    }
}

// MARK: - 3. Sensors & Audio Tab

struct SensorsAndAudioPreferencesTab: View {
    private static let customVoiceSentinel = "__custom_gemini_voice__"
    private static let customOpenRouterModelSentinel = "__custom_openrouter_model__"
    /// Display names for the catalog's model ids (the id stays in the picker's tooltip).
    private static let modelNames: [String: String] = [
        "gemini-3.8-flash-lite-tts": "Gemini 3.8 Flash Lite", "gemini-3.8-flash-tts": "Gemini 3.8 Flash",
        "openai/gpt-4o-mini-tts": "OpenAI GPT-4o mini", "elevenlabs/eleven-v4-turbo": "ElevenLabs v4 Turbo",
        "elevenlabs/eleven-v4": "ElevenLabs v4", "qwen/qwen3-tts-1.7b": "Qwen3 TTS 1.7B",
    ]

    static func modelTitle(_ option: TTSPresetOption) -> String {
        let name = modelNames[option.id] ?? option.label
        return option.detail.isEmpty ? name : "\(name) (\(option.detail))"
    }

    let coordinator: AppSessionCoordinator

    @State private var geminiKeyDraft: String = ""
    @State private var openRouterKeyDraft: String = ""
    @State private var useCustomGeminiVoice: Bool = false
    @State private var useCustomOpenRouterModel: Bool = false

    private var audioConfig: AudioCoachConfiguration {
        coordinator.preferences.audioCoach
    }

    private var isCustomGeminiVoiceActive: Bool {
        useCustomGeminiVoice || !TTSCatalog.isPresetGeminiVoice(audioConfig.geminiVoice)
    }

    private var isCustomOpenRouterModelActive: Bool {
        useCustomOpenRouterModel || !TTSCatalog.isPresetOpenRouterModel(audioConfig.openRouterModel)
    }

    var body: some View {
        Form {
            // First, so the "Show sensor diagnostics" switch is above the fold at the window's natural height.
            Section("Camera & Apple Watch") {
                Toggle(
                    "Prefer Continuity Camera (iPhone)",
                    isOn: Binding(
                        get: { coordinator.preferences.preferContinuityCamera },
                        set: { coordinator.setPreferContinuityCamera($0) }
                    )
                )

                Toggle(
                    "Show skeleton and joint angles",
                    isOn: Binding(
                        get: { coordinator.preferences.showSkeletonOverlay },
                        set: { coordinator.setShowSkeletonOverlay($0) }
                    )
                )

                Toggle(
                    "Show live camera video preview",
                    isOn: Binding(
                        get: { coordinator.preferences.showLiveCameraPreview },
                        set: { coordinator.setShowLiveCameraPreview($0) }
                    )
                )

                Toggle(
                    isOn: Binding(
                        get: { coordinator.preferences.showSensorDiagnostics },
                        set: { coordinator.setShowSensorDiagnostics($0) }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show sensor diagnostics")
                        Text("Adds the Watch and camera sensor blend and the camera frame rate to the lock screen header. Heart rate and form score always show.")
                            .prefsCaption()
                    }
                }

                LabeledContent("Resting heart rate baseline") {
                    HStack(spacing: 10) {
                        Text("\(Int(coordinator.profile.restingHeartRateBPM.rounded())) bpm")
                            .monospacedDigit()
                        Stepper(
                            "Resting heart rate baseline",
                            value: Binding(
                                get: { Int(coordinator.profile.restingHeartRateBPM.rounded()) },
                                set: { coordinator.setRestingHeartRateBPM(Double($0)) }
                            ),
                            in: 40...110
                        )
                        .labelsHidden()
                    }
                }

                LabeledContent("Apple Watch") {
                    Text(coordinator.watchConnectionState.shortLabel)
                        .foregroundStyle(watchStatusColor)
                        .help(coordinator.watchConnectionState.statusLabel)
                }

                watchPairingRow
            }

            Section("Audio coach") {
                Toggle(
                    "Enable voice coaching",
                    isOn: Binding(
                        get: { audioConfig.isEnabled },
                        set: { enabled in
                            coordinator.updateAudioCoachConfiguration { $0.isEnabled = enabled }
                        }
                    )
                )

                LabeledContent("Voice provider") {
                    Picker("Voice provider", selection: Binding(
                        get: { audioConfig.provider },
                        set: { provider in coordinator.updateAudioCoachConfiguration { $0.provider = provider } }
                    )) {
                        ForEach(TTSProvider.allCases, id: \.self) { provider in
                            Text(provider == .onDevice ? "On-device" : provider.displayName).tag(provider)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                .disabled(!audioConfig.isEnabled)

                switch audioConfig.provider {
                case .gemini:
                    geminiControls
                case .openRouter:
                    openRouterControls
                case .onDevice:
                    onDeviceControls
                }

                if audioConfig.provider != .onDevice {
                    Toggle(
                        "Automatic on-device fallback",
                        isOn: Binding(
                            get: { audioConfig.enableOnDeviceFallback },
                            set: { enabled in
                                coordinator.updateAudioCoachConfiguration { $0.enableOnDeviceFallback = enabled }
                            }
                        )
                    )
                    .disabled(!audioConfig.isEnabled)
                }

                Toggle(
                    "Announce rep counts",
                    isOn: Binding(
                        get: { audioConfig.announceRepCounts },
                        set: { enabled in
                            coordinator.updateAudioCoachConfiguration { $0.announceRepCounts = enabled }
                        }
                    )
                )
                .disabled(!audioConfig.isEnabled)

                Toggle(
                    "Announce 3–2–1 work/rest countdowns",
                    isOn: Binding(
                        get: { audioConfig.announceCountdownTransitions },
                        set: { enabled in
                            coordinator.updateAudioCoachConfiguration { $0.announceCountdownTransitions = enabled }
                        }
                    )
                )
                .disabled(!audioConfig.isEnabled)

                LabeledContent("Status") {
                    let status = VoiceStatus(summary: coordinator.ttsStatusSummary)
                    Text(status.text(audioConfig))
                        .foregroundStyle(status.accent)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }

                HStack(spacing: 14) {
                    if let feedback = coordinator.ttsCredentialFeedback, !feedback.isEmpty {
                        Text(feedback)
                            .prefsCaption()
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer()
                    Button("Clear audio cache") {
                        coordinator.clearTTSCache()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(DirectionCTheme.boneSecondary)

                    Button("Test voice cue") {
                        coordinator.testAudioCoachVoice()
                    }
                    .disabled(!audioConfig.isEnabled)
                }
            }

            Section("Startup") {
                Toggle(
                    "Open CaliLock at login",
                    isOn: Binding(
                        get: { coordinator.launchAgentStatus.isInstalled },
                        set: { coordinator.setLaunchAtLogin($0) }
                    )
                )
                .help(coordinator.launchAgentStatus.plistPath)

                if coordinator.launchAgentStatus.isInstalled && !coordinator.launchAgentStatus.isLoaded {
                    Text("Starts at your next login.").prefsCaption()
                }

                if let error = coordinator.launchAgentStatus.lastError, !error.isEmpty {
                    Text(error)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DirectionCTheme.coral)
                }
            }
        }
        .onAppear {
            coordinator.refreshLaunchAgentStatus()
            coordinator.refreshTTSCredentialStatus()
            useCustomGeminiVoice = !TTSCatalog.isPresetGeminiVoice(audioConfig.geminiVoice)
            useCustomOpenRouterModel = !TTSCatalog.isPresetOpenRouterModel(audioConfig.openRouterModel)
        }
    }

    /// Pairing: create a code here, type it on the watch. Only the derived key is kept, so the code shows once.
    @ViewBuilder
    private var watchPairingRow: some View {
        if let code = coordinator.displayedWatchPairingCode {
            VStack(alignment: .leading, spacing: 10) {
                Text("On the watch, open CaliLock, tap the key and type:")
                    .prefsCaption()
                Text(code)
                    .font(DirectionCTheme.displayHeavy(34))
                    .tracking(3)
                    .foregroundStyle(DirectionCTheme.volt)
                    .textSelection(.enabled)
                    .accessibilityLabel("Pairing code \(code.map(String.init).joined(separator: " "))")
                HStack(spacing: 10) {
                    Button("Done") { coordinator.dismissWatchPairingCode() }
                        .keyboardShortcut(.defaultAction)
                    Text("This code isn’t stored and won’t show again.")
                        .prefsCaption()
                }
            }
            .padding(.vertical, 4)
        } else {
            LabeledContent("Pairing") {
                HStack(spacing: 10) {
                    Text(coordinator.isWatchPaired ? "Paired" : "Not paired")
                        .foregroundStyle(coordinator.isWatchPaired ? DirectionCTheme.volt : DirectionCTheme.boneSecondary)
                    Button(coordinator.isWatchPaired ? "New code…" : "Create code…") {
                        coordinator.createWatchPairingCode()
                    }
                    if coordinator.isWatchPaired {
                        Button("Forget", role: .destructive) { coordinator.forgetWatchPairing() }
                    }
                }
            }
            if let error = coordinator.watchPairingError {
                Text(error).prefsCaption().foregroundStyle(DirectionCTheme.coral)
            }
        }
    }

    private var watchStatusColor: Color {
        switch coordinator.watchConnectionState {
        case .connected: DirectionCTheme.volt
        case .searching, .disconnected: DirectionCTheme.boneSecondary
        case .failed: DirectionCTheme.coral
        }
    }

    // MARK: - Provider-Specific Controls

    @ViewBuilder
    private var geminiControls: some View {
        let model = TTSCatalog.geminiModels.first { $0.id == audioConfig.geminiModel }
            ?? TTSCatalog.geminiModels.first { $0.id == TTSCatalog.defaultGeminiModel }
        LabeledContent("Model") {
            Picker("Model", selection: Binding(
                get: { model?.id ?? TTSCatalog.defaultGeminiModel },
                set: { id in coordinator.updateAudioCoachConfiguration { $0.geminiModel = id } }
            )) {
                ForEach(TTSCatalog.geminiModels) { option in
                    Text(Self.modelTitle(option)).tag(option.id)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
        .disabled(!audioConfig.isEnabled)
        .help(audioConfig.geminiModel)

        LabeledContent("Studio voice") {
            Picker("Studio voice", selection: Binding(
                get: { isCustomGeminiVoiceActive ? Self.customVoiceSentinel : audioConfig.geminiVoice },
                set: { selection in
                    useCustomGeminiVoice = selection == Self.customVoiceSentinel
                    if !useCustomGeminiVoice {
                        coordinator.updateAudioCoachConfiguration { $0.geminiVoice = selection }
                    }
                }
            )) {
                ForEach(TTSCatalog.geminiVoices) { voice in
                    Text(voice.displayTitle).tag(voice.id)
                }
                Divider()
                Text("Custom voice design ID…").tag(Self.customVoiceSentinel)
            }
            .labelsHidden()
            .fixedSize()
        }
        .disabled(!audioConfig.isEnabled)

        if isCustomGeminiVoiceActive {
            LabeledContent("Custom voice ID") {
                TextField(
                    "Custom voice ID",
                    text: Binding(
                        get: { audioConfig.geminiVoice },
                        set: { value in
                            coordinator.updateAudioCoachConfiguration { $0.geminiVoice = value }
                        }
                    ),
                    prompt: Text("voice_...")
                )
                .labelsHidden()
                .frame(maxWidth: 280)
                .disabled(!audioConfig.isEnabled)
            }
        }

        LabeledContent("Coaching style") {
            TextField(
                "Coaching style",
                text: Binding(
                    get: { audioConfig.geminiStyle },
                    set: { value in
                        coordinator.updateAudioCoachConfiguration { $0.geminiStyle = value }
                    }
                ),
                prompt: Text(TTSCatalog.defaultGeminiStyle)
            )
            .labelsHidden()
            .frame(maxWidth: 310)
            .disabled(!audioConfig.isEnabled)
        }

        ProviderAPIKeyRow(
            title: "Gemini API key",
            placeholder: "Paste Gemini API key (Keychain)",
            envHint: "Reads Keychain first, then GEMINI_API_KEY / GOOGLE_API_KEY.",
            isConfigured: coordinator.hasAPIKey(for: .gemini),
            canClearStoredKey: coordinator.hasStoredKeychainKey(for: .gemini),
            sourceDescription: coordinator.apiKeySourceDescription(for: .gemini),
            draft: $geminiKeyDraft,
            isEnabled: audioConfig.isEnabled,
            onSave: {
                if coordinator.saveAPIKey(geminiKeyDraft, for: .gemini) {
                    geminiKeyDraft = ""
                }
            },
            onClear: {
                geminiKeyDraft = ""
                _ = coordinator.clearAPIKey(for: .gemini)
            }
        )
    }

    @ViewBuilder
    private var openRouterControls: some View {
        LabeledContent("Model") {
            Picker("Model", selection: Binding(
                get: { isCustomOpenRouterModelActive ? Self.customOpenRouterModelSentinel : audioConfig.openRouterModel },
                set: { selection in
                    useCustomOpenRouterModel = selection == Self.customOpenRouterModelSentinel
                    if !useCustomOpenRouterModel {
                        coordinator.updateAudioCoachConfiguration { $0.openRouterModel = selection }
                    }
                }
            )) {
                ForEach(TTSCatalog.openRouterModels) { model in
                    Text(Self.modelTitle(model)).tag(model.id)
                }
                Divider()
                Text("Custom model slug…").tag(Self.customOpenRouterModelSentinel)
            }
            .labelsHidden()
            .fixedSize()
        }
        .disabled(!audioConfig.isEnabled)
        .help(audioConfig.openRouterModel)

        if isCustomOpenRouterModelActive {
            LabeledContent("Custom model slug") {
                TextField(
                    "Custom model slug",
                    text: Binding(
                        get: { audioConfig.openRouterModel },
                        set: { value in
                            coordinator.updateAudioCoachConfiguration { $0.openRouterModel = value }
                        }
                    ),
                    prompt: Text("provider/model-name")
                )
                .labelsHidden()
                .frame(maxWidth: 280)
                .disabled(!audioConfig.isEnabled)
            }
        }

        LabeledContent("Voice") {
            TextField(
                "Voice",
                text: Binding(
                    get: { audioConfig.openRouterVoice },
                    set: { value in
                        coordinator.updateAudioCoachConfiguration { $0.openRouterVoice = value }
                    }
                ),
                prompt: Text(TTSCatalog.defaultOpenRouterVoice)
            )
            .labelsHidden()
            .frame(maxWidth: 220)
            .disabled(!audioConfig.isEnabled)
        }

        LabeledContent("Speed") {
            HStack(spacing: 12) {
                Slider(
                    value: Binding(
                        get: { audioConfig.openRouterSpeed },
                        set: { value in
                            coordinator.updateAudioCoachConfiguration { $0.openRouterSpeed = value }
                        }
                    ),
                    in: 0.50...1.75,
                    step: 0.05
                )
                .frame(width: 170)
                .tint(DirectionCTheme.volt)
                .disabled(!audioConfig.isEnabled)

                Text("\(audioConfig.openRouterSpeed.formatted(.number.precision(.fractionLength(2))))×")
                    .font(.body.monospacedDigit())
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }

        ProviderAPIKeyRow(
            title: "OpenRouter API key",
            placeholder: "Paste OpenRouter API key (Keychain)",
            envHint: "Reads Keychain first, then OPENROUTER_API_KEY.",
            isConfigured: coordinator.hasAPIKey(for: .openRouter),
            canClearStoredKey: coordinator.hasStoredKeychainKey(for: .openRouter),
            sourceDescription: coordinator.apiKeySourceDescription(for: .openRouter),
            draft: $openRouterKeyDraft,
            isEnabled: audioConfig.isEnabled,
            onSave: {
                if coordinator.saveAPIKey(openRouterKeyDraft, for: .openRouter) {
                    openRouterKeyDraft = ""
                }
            },
            onClear: {
                openRouterKeyDraft = ""
                _ = coordinator.clearAPIKey(for: .openRouter)
            }
        )
    }

    @ViewBuilder
    private var onDeviceControls: some View {
        LabeledContent("Speech rate") {
            HStack(spacing: 12) {
                Slider(
                    value: Binding(
                        get: { Double(audioConfig.speechRate) },
                        set: { value in
                            coordinator.updateAudioCoachConfiguration { $0.speechRate = Float(value) }
                        }
                    ),
                    in: 0.35...0.65,
                    step: 0.01
                )
                .frame(width: 180)
                .tint(DirectionCTheme.volt)
                .disabled(!audioConfig.isEnabled)

                Text(
                    Double(audioConfig.speechRate),
                    format: .number.precision(.fractionLength(2))
                )
                .font(.body.monospacedDigit())
                .foregroundStyle(DirectionCTheme.boneSecondary)
                .frame(width: 38, alignment: .trailing)
            }
        }
    }
}

/// AudioCoach's status summary, read once for both the words Preferences shows and their colour. The idle summaries
/// come from AppSessionCoordinator; runtime ones ("Synthesizing via …") pass through with a sentence-case "on-device".
enum VoiceStatus: Equatable {
    case off
    case ready(TTSProvider)
    /// Speaking on-device because the cloud provider has no key yet: the normal first run, not a fault.
    case onDeviceUntilKey
    case keyMissing
    case failed(String)
    case other(String)

    init(summary: String) {
        if summary == "Disabled" {
            self = .off
        } else if let provider = TTSProvider.allCases.first(where: { summary.hasPrefix("Ready · \($0.displayName)") }) {
            self = .ready(provider)
        } else if summary.hasPrefix("Fallback: On-Device ("), summary.hasSuffix(" key not set)") {
            self = .onDeviceUntilKey
        } else if summary.hasSuffix(" key not set") {
            self = .keyMissing
        } else {
            let text = summary.replacingOccurrences(of: "On-Device", with: "on-device")
            let lower = summary.lowercased()
            self = ["fallback", "unavailable", "not set"].contains { lower.contains($0) } ? .failed(text) : .other(text)
        }
    }

    /// Leads with the voice in use; key prompts name the provider chosen in `config`.
    func text(_ config: AudioCoachConfiguration) -> String {
        let named = { (chosen: String, fallback: String) in chosen.isEmpty ? fallback : chosen }
        return switch self {
        case .off: "Voice coaching is off"
        case .ready(.onDevice): "Using the on-device voice"
        case .ready(.gemini): "Using Gemini · \(named(config.geminiVoice, TTSCatalog.defaultGeminiVoice))"
        case .ready(.openRouter): "Using OpenRouter · \(named(config.openRouterVoice, TTSCatalog.defaultOpenRouterVoice))"
        case .onDeviceUntilKey: "Using the on-device voice until you add your \(config.provider.displayName) key"
        case .keyMissing: "Add your \(config.provider.displayName) key to hear the coach"
        case .failed(let text), .other(let text): text
        }
    }

    /// Coral only when coaching has no working voice or a cloud voice failed.
    var accent: Color {
        switch self {
        case .off, .onDeviceUntilKey: DirectionCTheme.boneSecondary
        case .keyMissing, .failed: DirectionCTheme.coral
        case .ready, .other: DirectionCTheme.volt
        }
    }
}

private struct ProviderAPIKeyRow: View {
    let title: String
    let placeholder: String
    let envHint: String
    let isConfigured: Bool
    let canClearStoredKey: Bool
    let sourceDescription: String
    @Binding var draft: String
    let isEnabled: Bool
    let onSave: () -> Void
    let onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Group {
                        if isConfigured {
                            Circle().fill(DirectionCTheme.volt)
                        } else {
                            Circle().strokeBorder(DirectionCTheme.boneTertiary, lineWidth: 1.2)
                        }
                    }
                    .frame(width: 7, height: 7)
                    Text(sourceDescription)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isConfigured ? DirectionCTheme.volt : DirectionCTheme.boneSecondary)
                }
            }

            HStack(spacing: 8) {
                SecureField(title, text: $draft, prompt: Text(placeholder))
                    .labelsHidden()
                    .disabled(!isEnabled)
                    .help(envHint)

                Button("Save", action: onSave)
                    .disabled(!isEnabled || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Clear", action: onClear)
                    .disabled(!isEnabled || !canClearStoredKey)
            }
        }
    }
}

// MARK: - 4. Emergency Valve Tab

private struct EmergencyValvePreferencesTab: View {
    let coordinator: AppSessionCoordinator
    private let phraseShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    @State private var didCopyPhrase = false
    @State private var confirmRegenerate = false

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(coordinator.profile.emergencyRecoveryPhrase)
                        .font(.system(size: 13.5, weight: .medium, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DirectionCTheme.controlFill, in: phraseShape)
                        .overlay { phraseShape.strokeBorder(DirectionCTheme.hairline, lineWidth: 1) }

                    HStack(spacing: 8) {
                        Button(didCopyPhrase ? "Copied" : "Copy phrase") {
                            coordinator.copyRecoveryPhraseToPasteboard()
                            didCopyPhrase = true
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                didCopyPhrase = false
                            }
                        }

                        Spacer()

                        // Replacing the phrase breaks any copy the user wrote down, so it is quiet and confirmed.
                        Button("Regenerate…") {
                            confirmRegenerate = true
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DirectionCTheme.boneSecondary)
                    }
                    .confirmationDialog("Replace your recovery phrase?", isPresented: $confirmRegenerate) {
                        Button("Replace phrase", role: .destructive) {
                            coordinator.regenerateRecoveryPhrase()
                            didCopyPhrase = false
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Your current phrase stops working right away. Copy the new one somewhere safe.")
                    }
                }
            } header: {
                Text("Recovery phrase")
            } footer: {
                Text("Type this on the lock screen to unlock every display at once. Each use is logged.")
            }

            Section("Hold to escape") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hold ⌃⌥⌘⎋ (Control, Option, Command, Escape) for 15 seconds.")
                        .fontWeight(.medium)
                    Text("Letting go of any key starts the count again. Each escape is logged below.")
                        .prefsCaption()
                }
            }

            Section("Recent sessions and overrides") {
                let recentEntries = Array(coordinator.profile.history.suffix(12).reversed())
                if recentEntries.isEmpty {
                    Text("No sessions or overrides logged yet.")
                        .prefsCaption()
                } else {
                    ForEach(recentEntries) { entry in
                        SessionHistoryRow(entry: entry, calendar: coordinator.displayCalendar)
                    }
                }
            }
        }
    }
}

struct SessionHistoryRow: View {
    let entry: SessionLogEntry
    /// `coordinator.displayCalendar`: the row's date is written in its time zone and locale, never the machine's.
    let calendar: Calendar
    @Environment(\.locale) private var environmentLocale

    private var dateText: String {
        let style = Date.FormatStyle(
            date: .omitted,
            time: .omitted,
            locale: calendar.locale ?? environmentLocale,
            calendar: calendar,
            timeZone: calendar.timeZone
        )
        .month(.abbreviated).day().hour().minute()
        return entry.date.formatted(style)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .fontWeight(.medium)
                    .foregroundStyle(entry.usedEmergencyOverride ? DirectionCTheme.coral : DirectionCTheme.bone)

                Text(subtitleText)
                    .prefsCaption()
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(dateText)
                    .prefsCaption()
                    .monospacedDigit()

                if entry.completed {
                    Text(completedText)
                        .font(.system(size: 11.5).monospacedDigit())
                } else if let reasonText {
                    Text(reasonText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(entry.usedEmergencyOverride ? DirectionCTheme.coral : DirectionCTheme.boneSecondary)
                        .lineLimit(1)
                }
            }
        }
    }

    /// "5 min · 82% form"; a session that ran on its timer measured no form, so it never claims "0% form".
    var completedText: String {
        let form = entry.formMeasured == false ? "no form check" : "\(Int((entry.averageFormScore * 100.0).rounded()))% form"
        return "\(durationWords) · \(form)"
    }

    private var titleText: String {
        if entry.usedEmergencyOverride {
            return "Emergency override"
        }
        if !entry.completed {
            let kind = AppSessionCoordinator.sessionKindDisplayName(entry.kind)
            return (entry.overrideReason ?? "").hasPrefix(LockPolicyEngine.snoozeMarkerPrefix) ? "\(kind) snoozed" : "\(kind) skipped"
        }
        if entry.usedActiveRecoverySwap {
            return "Active Recovery (swapped)"
        }
        return AppSessionCoordinator.sessionKindDisplayName(entry.kind)
    }

    /// Plain words for the engine's override markers; a user's own reason is quoted, a marker never printed.
    var reasonText: String? {
        guard let reason = entry.overrideReason, !reason.isEmpty else { return nil }
        let snooze = "\(LockPolicyEngine.snoozeDurationMinutes) min"
        switch reason {
        case KioskLockController.emergencyHoldEscapeReason: return "Held ⌃⌥⌘⎋ for 15 s"
        case KioskLockController.recoveryPhraseEscapeReason, KioskLockController.legacyRecoveryPhraseEscapeReason:
            return "Recovery phrase"
        case LockPolicyEngine.emergencyEscapeDefaultReason: return "Emergency escape"
        case LockPolicyEngine.freeSnoozeMarker: return "Free · \(snooze)"
        default:
            if reason.hasPrefix(LockPolicyEngine.debtSnoozeMarker) { return "Exercise debt added · \(snooze)" }
            if reason.hasPrefix(LockPolicyEngine.snoozeMarkerPrefix) { return snooze }
            return "“\(reason)”"
        }
    }

    /// "45 s", "5 min", "2 min 30 s": a bare m:ss reads as a second clock time.
    private var durationWords: String {
        let seconds = max(0, entry.durationSeconds)
        if seconds < 60 { return "\(seconds) s" }
        return seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds / 60) min \(seconds % 60) s"
    }

    private var subtitleText: String {
        let stage = "Stage \(entry.stageAtSession.rawValue) · \(entry.stageAtSession.displayName)"
        if entry.patternsWorked.isEmpty {
            return stage
        }
        let patterns = RestCopy.sentenceCase(entry.patternsWorked.map(\.displayName).joined(separator: ", "))
            .replacingOccurrences(of: " & ", with: " and ")
        return "\(stage) · \(patterns)"
    }
}
