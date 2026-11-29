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
        case .sensorsAndAudio: "Sensors & Audio"
        case .emergencyValve: "Emergency Valve"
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

            Divider()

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
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct PreferencesToolbarStrip: View {
    @Binding var selectedTab: PreferencesTab

    var body: some View {
        HStack(spacing: 6) {
            ForEach(PreferencesTab.allCases, id: \.self) { tab in
                let isSelected = (tab == selectedTab)
                Button {
                    selectedTab = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 16, weight: isSelected ? .medium : .regular))
                            .foregroundStyle(isSelected ? DirectionCTheme.adaptiveAccent : .secondary)

                        Text(tab.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                    }
                    .frame(minWidth: 108)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        isSelected ? AnyShapeStyle(.quaternary.opacity(0.65)) : AnyShapeStyle(Color.clear),
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                    .overlay(alignment: .bottom) {
                        if isSelected {
                            Rectangle()
                                .fill(DirectionCTheme.adaptiveAccent)
                                .frame(width: 32, height: 2)
                                .clipShape(.rect(cornerRadius: 1))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - 1. Schedule Tab

private struct SchedulePreferencesTab: View {
    let coordinator: AppSessionCoordinator
    @State private var isRequestingCalendar = false

    var body: some View {
        Form {
            Section {
                DatePicker(
                    "Weekday start",
                    selection: minuteBinding(
                        get: { coordinator.profile.activeHours.weekdayStartMinute },
                        set: { value in
                            var updated = coordinator.profile.activeHours
                            updated.weekdayStartMinute = value
                            coordinator.updateActiveHours(updated)
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )

                DatePicker(
                    "Weekday end",
                    selection: minuteBinding(
                        get: { coordinator.profile.activeHours.weekdayEndMinute },
                        set: { value in
                            var updated = coordinator.profile.activeHours
                            updated.weekdayEndMinute = value
                            coordinator.updateActiveHours(updated)
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
            } header: {
                Text("Weekday Active Hours")
            } footer: {
                Text("Scheduled locks and 2-minute heads-up warnings fire only within your active window (default 09:00–21:00).")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }

            Section("Weekend Schedule") {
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

                DatePicker(
                    "Weekend start",
                    selection: minuteBinding(
                        get: { coordinator.profile.activeHours.weekendStartMinute },
                        set: { value in
                            var updated = coordinator.profile.activeHours
                            updated.weekendStartMinute = value
                            coordinator.updateActiveHours(updated)
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
                .disabled(!coordinator.profile.activeHours.enableWeekendLocks)

                DatePicker(
                    "Weekend end",
                    selection: minuteBinding(
                        get: { coordinator.profile.activeHours.weekendEndMinute },
                        set: { value in
                            var updated = coordinator.profile.activeHours
                            updated.weekendEndMinute = value
                            coordinator.updateActiveHours(updated)
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
                .disabled(!coordinator.profile.activeHours.enableWeekendLocks)
            }

            Section {
                Toggle(
                    "Defer during active microphone or camera calls",
                    isOn: Binding(
                        get: { coordinator.preferences.deferDuringActiveCalls },
                        set: { coordinator.setDeferDuringActiveCalls($0) }
                    )
                )

                Toggle(
                    "Defer during busy Calendar meetings",
                    isOn: Binding(
                        get: { coordinator.preferences.deferDuringCalendarMeetings },
                        set: { coordinator.setDeferDuringCalendarMeetings($0) }
                    )
                )

                LabeledContent("Live call & calendar status") {
                    Text(callDeferralStatusLabel)
                        .foregroundStyle(callStatusAccent)
                        .multilineTextAlignment(.trailing)
                }

                HStack {
                    Text("EventKit calendar deferral waits until 2 minutes after meetings end.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(isRequestingCalendar ? "Requesting…" : "Request Calendar Access") {
                        isRequestingCalendar = true
                        Task {
                            await coordinator.requestCalendarAccess()
                            isRequestingCalendar = false
                        }
                    }
                    .disabled(isRequestingCalendar)
                }
            } header: {
                Text("Call & Calendar Deferral")
            }
        }
        .formStyle(.grouped)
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
            return "Active call detected — deferring locks"
        }
        if let end = status.deferralEndDate(from: Date()) {
            return "Post-call cooldown until \(AppSessionCoordinator.formatClockTime(end))"
        }
        return "Clear — ready for scheduled windows"
    }

    private var callStatusAccent: Color {
        coordinator.activeCallStatus.shouldDeferLock(at: Date())
            ? DirectionCTheme.adaptiveCaution
            : DirectionCTheme.adaptiveAccent
    }

    private func minuteBinding(
        get: @escaping () -> Int,
        set: @escaping (Int) -> Void
    ) -> Binding<Date> {
        Binding<Date>(
            get: {
                let cal = Calendar.current
                let startOfDay = cal.startOfDay(for: Date())
                let clamped = min(max(get(), 0), 1439)
                return cal.date(byAdding: .minute, value: clamped, to: startOfDay) ?? startOfDay
            },
            set: { newDate in
                let cal = Calendar.current
                let comps = cal.dateComponents([.hour, .minute], from: newDate)
                let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                set(min(max(minutes, 0), 1439))
            }
        )
    }
}

// MARK: - 2. Equipment Tab

private struct EquipmentPreferencesTab: View {
    let coordinator: AppSessionCoordinator

    var body: some View {
        Form {
            Section("Tendon Adaptation Gate") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(tendonPrepHeadline)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(
                                coordinator.isTier4GearUnlocked ? DirectionCTheme.adaptiveAccent : .primary
                            )
                        Spacer()
                        Text("Week \(coordinator.weeksTendonPrepElapsed) of \(ProgressionEngine.minTendonPrepWeeksForTier4)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(DirectionCTheme.adaptiveTrack)
                            Capsule()
                                .fill(
                                    coordinator.isTier4GearUnlocked
                                        ? DirectionCTheme.adaptiveAccent
                                        : DirectionCTheme.adaptiveCaution
                                )
                                .frame(width: max(4, geo.size.width * coordinator.tendonPrepProgressFraction))
                        }
                    }
                    .frame(height: 5)

                    Text(tendonPrepFootnote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Section {
                Toggle(
                    isOn: Binding(
                        get: { coordinator.profile.equipment.hasPullUpBar },
                        set: { enabled in
                            coordinator.updateEquipment { $0.hasPullUpBar = enabled }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pull-Up Bar")
                        Text(optionalGearCaption(for: "Negative Pull-Ups & Strict Pull-Ups"))
                            .font(.caption)
                            .foregroundStyle(coordinator.isTier4GearUnlocked ? .secondary : DirectionCTheme.adaptiveCaution)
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
                        Text(optionalGearCaption(for: "Parallette Dips & L-Sit Holds"))
                            .font(.caption)
                            .foregroundStyle(coordinator.isTier4GearUnlocked ? .secondary : DirectionCTheme.adaptiveCaution)
                    }
                }
            } header: {
                Text("Optional Gear (Tier 4)")
            }

            Section("Space & Noise Preferences") {
                Toggle(
                    isOn: Binding(
                        get: { coordinator.profile.equipment.hasFloorMat },
                        set: { enabled in
                            coordinator.updateEquipment { $0.hasFloorMat = enabled }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Floor Mat")
                        Text("Includes floor core and posterior-chain exercises (Dead Bug, Bird-Dog, Glute Bridge, Forearm Plank).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(
                    isOn: Binding(
                        get: { coordinator.preferStandingQuiet },
                        set: { coordinator.setPreferStandingQuiet($0) }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Prefer Standing Quiet")
                        Text("Starts workouts in apartment-quiet standing mode by default. You can still switch to Floor during any lock.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var tendonPrepHeadline: String {
        if coordinator.isTier4GearUnlocked {
            return "6-week tendon adaptation complete"
        }
        return "\(coordinator.tendonPrepDaysRemaining) day(s) until Tier 4 & optional gear unlock"
    }

    private var tendonPrepFootnote: String {
        if coordinator.isTier4GearUnlocked {
            return "Pull-Up Bar and Parallettes progressions are eligible whenever enabled below."
        }
        return "Connective tissues adapt slower than muscle. CaliLock gates pull-up bar and parallette progressions for 6 weeks (42 days) to prevent tendonitis."
    }

    private func optionalGearCaption(for unlocks: String) -> String {
        if coordinator.isTier4GearUnlocked {
            return "Unlocked — enables \(unlocks)."
        }
        return "Locked for tendon prep (\(coordinator.tendonPrepDaysRemaining) day(s) remaining) — will unlock \(unlocks)."
    }
}

// MARK: - 3. Sensors & Audio Tab

private struct SensorsAndAudioPreferencesTab: View {
    private static let customVoiceSentinel = "__custom_gemini_voice__"
    private static let customOpenRouterModelSentinel = "__custom_openrouter_model__"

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
            Section {
                Toggle(
                    "Enable voice coaching",
                    isOn: Binding(
                        get: { audioConfig.isEnabled },
                        set: { enabled in
                            coordinator.updateAudioCoachConfiguration { $0.isEnabled = enabled }
                        }
                    )
                )

                Picker(
                    "Voice provider",
                    selection: Binding(
                        get: { audioConfig.provider },
                        set: { provider in
                            coordinator.updateAudioCoachConfiguration { $0.provider = provider }
                        }
                    )
                ) {
                    ForEach(TTSProvider.allCases, id: \.self) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .pickerStyle(.segmented)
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

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("Status")
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(coordinator.ttsStatusSummary)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(ttsStatusAccent)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                    }

                    HStack(spacing: 8) {
                        if let feedback = coordinator.ttsCredentialFeedback, !feedback.isEmpty {
                            Text(feedback)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer()
                        Button("Clear Audio Cache") {
                            coordinator.clearTTSCache()
                        }
                        Button("Test Voice Cue") {
                            coordinator.testAudioCoachVoice()
                        }
                        .disabled(!audioConfig.isEnabled)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("Audio Coach")
            }

            Section("Camera & Apple Watch") {
                Toggle(
                    "Prefer Continuity Camera (iPhone)",
                    isOn: Binding(
                        get: { coordinator.preferences.preferContinuityCamera },
                        set: { coordinator.setPreferContinuityCamera($0) }
                    )
                )

                Toggle(
                    "Show skeletal overlay & joint-angle protractor",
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

                Stepper(
                    value: Binding(
                        get: { Int(coordinator.profile.restingHeartRateBPM.rounded()) },
                        set: { coordinator.setRestingHeartRateBPM(Double($0)) }
                    ),
                    in: 40...110
                ) {
                    LabeledContent("Resting heart rate baseline") {
                        Text("\(Int(coordinator.profile.restingHeartRateBPM.rounded())) BPM")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                LabeledContent("Apple Watch LAN receiver") {
                    Text(coordinator.watchConnectionState.statusLabel)
                        .foregroundStyle(
                            coordinator.watchConnectionState.isConnected ? DirectionCTheme.adaptiveAccent : .secondary
                        )
                }
            }

            Section("Startup & Background Agent") {
                Toggle(
                    "Install LaunchAgent (KeepAlive at login)",
                    isOn: Binding(
                        get: { coordinator.launchAgentStatus.isInstalled },
                        set: { coordinator.setLaunchAtLogin($0) }
                    )
                )

                LabeledContent("Agent status") {
                    Text(launchAgentStatusDescription)
                        .foregroundStyle(
                            coordinator.launchAgentStatus.isInstalled ? DirectionCTheme.adaptiveAccent : .secondary
                        )
                }

                LabeledContent("Plist path") {
                    Text(coordinator.launchAgentStatus.plistPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let error = coordinator.launchAgentStatus.lastError, !error.isEmpty {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(DirectionCTheme.adaptiveCaution)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            coordinator.refreshLaunchAgentStatus()
            coordinator.refreshTTSCredentialStatus()
            useCustomGeminiVoice = !TTSCatalog.isPresetGeminiVoice(audioConfig.geminiVoice)
            useCustomOpenRouterModel = !TTSCatalog.isPresetOpenRouterModel(audioConfig.openRouterModel)
        }
    }

    // MARK: - Provider-Specific Controls

    @ViewBuilder
    private var geminiControls: some View {
        Picker(
            "Model",
            selection: Binding(
                get: {
                    let current = audioConfig.geminiModel
                    return TTSCatalog.geminiModels.contains(where: { $0.id == current })
                        ? current
                        : TTSCatalog.defaultGeminiModel
                },
                set: { model in
                    coordinator.updateAudioCoachConfiguration { $0.geminiModel = model }
                }
            )
        ) {
            ForEach(TTSCatalog.geminiModels) { option in
                Text(option.displayTitle).tag(option.id)
            }
        }
        .disabled(!audioConfig.isEnabled)

        Picker(
            "Studio voice",
            selection: Binding(
                get: {
                    isCustomGeminiVoiceActive ? Self.customVoiceSentinel : audioConfig.geminiVoice
                },
                set: { selection in
                    if selection == Self.customVoiceSentinel {
                        useCustomGeminiVoice = true
                    } else {
                        useCustomGeminiVoice = false
                        coordinator.updateAudioCoachConfiguration { $0.geminiVoice = selection }
                    }
                }
            )
        ) {
            ForEach(TTSCatalog.geminiVoices) { voice in
                Text(voice.displayTitle).tag(voice.id)
            }
            Divider()
            Text("Custom Voice Design ID…").tag(Self.customVoiceSentinel)
        }
        .disabled(!audioConfig.isEnabled)

        if isCustomGeminiVoiceActive {
            LabeledContent("Custom voice ID") {
                TextField(
                    "",
                    text: Binding(
                        get: { audioConfig.geminiVoice },
                        set: { value in
                            coordinator.updateAudioCoachConfiguration { $0.geminiVoice = value }
                        }
                    ),
                    prompt: Text("voice_...")
                )
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 280)
                .disabled(!audioConfig.isEnabled)
            }
        }

        LabeledContent("Coaching style") {
            TextField(
                "",
                text: Binding(
                    get: { audioConfig.geminiStyle },
                    set: { value in
                        coordinator.updateAudioCoachConfiguration { $0.geminiStyle = value }
                    }
                ),
                prompt: Text(TTSCatalog.defaultGeminiStyle)
            )
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .multilineTextAlignment(.leading)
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
        Picker(
            "Model",
            selection: Binding(
                get: {
                    isCustomOpenRouterModelActive ? Self.customOpenRouterModelSentinel : audioConfig.openRouterModel
                },
                set: { selection in
                    if selection == Self.customOpenRouterModelSentinel {
                        useCustomOpenRouterModel = true
                    } else {
                        useCustomOpenRouterModel = false
                        coordinator.updateAudioCoachConfiguration { $0.openRouterModel = selection }
                    }
                }
            )
        ) {
            ForEach(TTSCatalog.openRouterModels) { model in
                Text(model.displayTitle).tag(model.id)
            }
            Divider()
            Text("Custom model slug…").tag(Self.customOpenRouterModelSentinel)
        }
        .disabled(!audioConfig.isEnabled)

        if isCustomOpenRouterModelActive {
            LabeledContent("Custom model slug") {
                TextField(
                    "",
                    text: Binding(
                        get: { audioConfig.openRouterModel },
                        set: { value in
                            coordinator.updateAudioCoachConfiguration { $0.openRouterModel = value }
                        }
                    ),
                    prompt: Text("provider/model-name")
                )
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 280)
                .disabled(!audioConfig.isEnabled)
            }
        }

        LabeledContent("Voice") {
            TextField(
                "",
                text: Binding(
                    get: { audioConfig.openRouterVoice },
                    set: { value in
                        coordinator.updateAudioCoachConfiguration { $0.openRouterVoice = value }
                    }
                ),
                prompt: Text(TTSCatalog.defaultOpenRouterVoice)
            )
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .multilineTextAlignment(.leading)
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
                .disabled(!audioConfig.isEnabled)

                Text("\(audioConfig.openRouterSpeed.formatted(.number.precision(.fractionLength(2))))×")
                    .font(.body.monospacedDigit())
                    .foregroundStyle(.secondary)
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
                .disabled(!audioConfig.isEnabled)

                Text(
                    Double(audioConfig.speechRate),
                    format: .number.precision(.fractionLength(2))
                )
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
            }
        }
    }

    private var ttsStatusAccent: Color {
        let lower = coordinator.ttsStatusSummary.lowercased()
        if lower.contains("disabled") {
            return .secondary
        }
        if lower.contains("fallback") || lower.contains("not set") || lower.contains("unavailable") {
            return DirectionCTheme.adaptiveCaution
        }
        return DirectionCTheme.adaptiveAccent
    }

    private var launchAgentStatusDescription: String {
        let status = coordinator.launchAgentStatus
        if status.isInstalled && status.isLoaded {
            return "Installed & active"
        }
        if status.isInstalled {
            return "Installed (loads at next login)"
        }
        return "Not installed"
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle()
                        .fill(isConfigured ? DirectionCTheme.adaptiveAccent : DirectionCTheme.adaptiveCaution)
                        .frame(width: 7, height: 7)
                    Text(sourceDescription)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isConfigured ? DirectionCTheme.adaptiveAccent : DirectionCTheme.adaptiveCaution)
                }
            }

            HStack(spacing: 8) {
                SecureField("", text: $draft, prompt: Text(placeholder))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .disabled(!isEnabled)

                Button("Save", action: onSave)
                    .disabled(!isEnabled || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Clear", action: onClear)
                    .disabled(!isEnabled || !canClearStoredKey)
            }

            Text(envHint)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 4. Emergency Valve Tab

private struct EmergencyValvePreferencesTab: View {
    let coordinator: AppSessionCoordinator
    @State private var didCopyPhrase = false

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
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))

                    HStack(spacing: 10) {
                        Button(didCopyPhrase ? "Copied" : "Copy Phrase") {
                            coordinator.copyRecoveryPhraseToPasteboard()
                            didCopyPhrase = true
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                didCopyPhrase = false
                            }
                        }

                        Button("Regenerate") {
                            coordinator.regenerateRecoveryPhrase()
                            didCopyPhrase = false
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("32-Character Recovery Phrase")
            } footer: {
                Text("Entering this exact 32-character key in the lock overlay footer releases all displays immediately and logs an emergency override.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }

            Section("15-Second Continuous Hardware Hold") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hold Control + Option + Command + Escape (⌃⌥⌘⎋) continuously for 15 seconds.")
                        .font(.subheadline.weight(.medium))
                    Text("Releasing any modifier or Escape resets the hold timer back to zero. Completing the full 15-second hold unlocks every screen cleanly and records an override entry below.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Section("Recent Session & Override Log") {
                let recentEntries = Array(coordinator.profile.history.suffix(12).reversed())
                if recentEntries.isEmpty {
                    Text("No sessions or overrides logged yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(recentEntries) { entry in
                        SessionHistoryRow(entry: entry)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct SessionHistoryRow: View {
    let entry: SessionLogEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(titleColor)

                Text(subtitleText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                if entry.completed {
                    let formPct = Int((entry.averageFormScore * 100.0).rounded())
                    Text("\(AppSessionCoordinator.formatDuration(entry.durationSeconds)) · \(formPct)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(DirectionCTheme.adaptiveAccent)
                } else if let reason = entry.overrideReason, !reason.isEmpty {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(DirectionCTheme.adaptiveCaution)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var titleText: String {
        if entry.usedEmergencyOverride {
            return "Emergency Override"
        }
        if !entry.completed {
            return "Snooze / Deferral"
        }
        if entry.usedActiveRecoverySwap {
            return "Active Recovery (Swapped)"
        }
        return AppSessionCoordinator.sessionKindDisplayName(entry.kind)
    }

    private var titleColor: Color {
        if entry.usedEmergencyOverride || !entry.completed {
            return DirectionCTheme.adaptiveCaution
        }
        return .primary
    }

    private var subtitleText: String {
        let stage = "Stage \(entry.stageAtSession.rawValue) · \(entry.stageAtSession.displayName)"
        if entry.patternsWorked.isEmpty {
            return stage
        }
        let patterns = entry.patternsWorked.map(\.displayName).joined(separator: ", ")
        return "\(stage) · \(patterns)"
    }
}
