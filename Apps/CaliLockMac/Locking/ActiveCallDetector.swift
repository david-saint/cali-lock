import CaliLockCore
import CoreAudio
import CoreMediaIO
import EventKit
import Foundation
import os

// MARK: - Calendar Models

/// Sendable mirror of `EKEventAvailability` for deterministic calendar filtering and testing.
public enum CalendarEventAvailability: String, Sendable, Equatable, Hashable {
    case notSupported
    case busy
    case free
    case tentative
    case unavailable

    public init(ekAvailability: EKEventAvailability) {
        switch ekAvailability {
        case .notSupported:
            self = .notSupported
        case .busy:
            self = .busy
        case .free:
            self = .free
        case .tentative:
            self = .tentative
        case .unavailable:
            self = .unavailable
        @unknown default:
            self = .busy
        }
    }
}

/// Lightweight snapshot of a calendar event evaluated by `ActiveCallDetector`.
public struct CalendarEventSnapshot: Sendable, Equatable {
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let availability: CalendarEventAvailability
    public let isCancelled: Bool

    public init(
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        availability: CalendarEventAvailability = .busy,
        isCancelled: Bool = false
    ) {
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.availability = availability
        self.isCancelled = isCancelled
    }
}

/// Represents a currently active busy calendar meeting.
public struct ActiveCalendarMeeting: Sendable, Equatable {
    public let title: String
    public let endDate: Date

    public init(title: String, endDate: Date) {
        self.title = title
        self.endDate = endDate
    }
}

// MARK: - EventKit Bridge Actor

/// Serialized lazy bridge to `EKEventStore` avoiding eager XPC initialization
/// and non-Sendable cross-isolation warnings in Swift 6.
private actor LiveEventKitCalendarClient {
    private var eventStore: EKEventStore?

    func requestAccessIfNeeded() async -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess:
            return true
        case .notDetermined:
            let store = getOrCreateStore()
            do {
                return try await store.requestFullAccessToEvents()
            } catch {
                return false
            }
        case .denied, .restricted, .writeOnly:
            return false
        @unknown default:
            return false
        }
    }

    func activeBusyMeeting(at now: Date) -> ActiveCalendarMeeting? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return nil
        }

        let store = getOrCreateStore()
        // Span 24h back to catch long in-progress events and 1 minute ahead around `now`.
        let windowStart = now.addingTimeInterval(-24 * 60 * 60)
        let windowEnd = now.addingTimeInterval(60)
        let predicate = store.predicateForEvents(withStart: windowStart, end: windowEnd, calendars: nil)
        let events = store.events(matching: predicate)

        let snapshots = events.compactMap { event -> CalendarEventSnapshot? in
            guard let startDate = event.startDate, let endDate = event.endDate else {
                return nil
            }
            let rawTitle = event.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (rawTitle?.isEmpty == false) ? rawTitle! : "Calendar Meeting"
            return CalendarEventSnapshot(
                title: title,
                startDate: startDate,
                endDate: endDate,
                isAllDay: event.isAllDay,
                availability: CalendarEventAvailability(ekAvailability: event.availability),
                isCancelled: event.status == .canceled
            )
        }

        return ActiveCallDetector.activeBusyMeeting(from: snapshots, at: now)
    }

    private func getOrCreateStore() -> EKEventStore {
        if let eventStore {
            return eventStore
        }
        let created = EKEventStore()
        eventStore = created
        return created
    }
}

// MARK: - ActiveCallDetector

/// Queries CoreAudio active hardware input (microphone) devices, CoreMediaIO camera activity,
/// and EventKit busy calendar blocks so scheduled locks automatically defer until 2 minutes
/// after an active call or meeting concludes.
public final class ActiveCallDetector: ActiveCallDetecting, Sendable {
    public let postCallCooldownSeconds: TimeInterval

    private struct CallTrackingState: Sendable {
        var wasBusy: Bool = false
        var wasHardwareCallActive: Bool = false
        var lastObservedMeetingEndDate: Date?
        var lastCallEndedAt: Date?
    }

    private let stateLock = OSAllocatedUnfairLock<CallTrackingState>(initialState: CallTrackingState())
    private let microphoneProbe: @Sendable () -> Bool
    private let cameraProbe: @Sendable () -> Bool
    private let calendarProbe: @Sendable (Date) async -> ActiveCalendarMeeting?
    private let calendarAccessRequester: @Sendable () async -> Bool
    private let calendarAccessProbe: @Sendable () -> CalendarAccessState

    /// Standard production initializer using CoreAudio, CoreMediaIO, and EventKit.
    public convenience init(postCallCooldownSeconds: TimeInterval = LockPolicyEngine.postCallDeferralSeconds) {
        let eventKitClient = LiveEventKitCalendarClient()
        self.init(
            postCallCooldownSeconds: postCallCooldownSeconds,
            microphoneProbe: { ActiveCallDetector.isAnyCoreAudioInputDeviceRunning() },
            cameraProbe: { ActiveCallDetector.isAnyCoreMediaIOCameraRunning() },
            calendarProbe: { now in
                await eventKitClient.activeBusyMeeting(at: now)
            },
            calendarAccessRequester: {
                await eventKitClient.requestAccessIfNeeded()
            },
            calendarAccessProbe: {
                switch EKEventStore.authorizationStatus(for: .event) {
                case .fullAccess: .granted
                case .denied, .restricted, .writeOnly: .denied
                default: .notDetermined
                }
            }
        )
    }

    /// Injectable initializer for deterministic unit testing without touching hardware or EventKit.
    public init(
        postCallCooldownSeconds: TimeInterval = LockPolicyEngine.postCallDeferralSeconds,
        microphoneProbe: @escaping @Sendable () -> Bool,
        cameraProbe: @escaping @Sendable () -> Bool = { false },
        calendarProbe: @escaping @Sendable (Date) async -> ActiveCalendarMeeting? = { _ in nil },
        calendarAccessRequester: @escaping @Sendable () async -> Bool = { false },
        calendarAccessProbe: @escaping @Sendable () -> CalendarAccessState = { .notDetermined }
    ) {
        self.postCallCooldownSeconds = max(0, postCallCooldownSeconds)
        self.microphoneProbe = microphoneProbe
        self.cameraProbe = cameraProbe
        self.calendarProbe = calendarProbe
        self.calendarAccessRequester = calendarAccessRequester
        self.calendarAccessProbe = calendarAccessProbe
    }

    public func requestCalendarAccessIfNeeded() async -> Bool {
        await calendarAccessRequester()
    }

    public func calendarAccessState() -> CalendarAccessState {
        calendarAccessProbe()
    }

    public func currentStatus(at now: Date) async -> ActiveCallStatus {
        let isMicActive = microphoneProbe()
        let isCameraActive = cameraProbe()
        let activeMeeting = await calendarProbe(now)

        let isHardwareActive = isMicActive || isCameraActive
        let isBusyNow = isHardwareActive || (activeMeeting != nil)

        let lastCallEndedAt = stateLock.withLock { state -> Date? in
            if isBusyNow {
                state.wasBusy = true
                if isHardwareActive {
                    state.wasHardwareCallActive = true
                } else if state.wasHardwareCallActive {
                    // Hardware call ended while a calendar meeting remains active.
                    state.wasHardwareCallActive = false
                    if let existing = state.lastCallEndedAt {
                        state.lastCallEndedAt = max(existing, now)
                    } else {
                        state.lastCallEndedAt = now
                    }
                }

                if let activeMeeting {
                    if let previousEnd = state.lastObservedMeetingEndDate {
                        state.lastObservedMeetingEndDate = max(previousEnd, activeMeeting.endDate)
                    } else {
                        state.lastObservedMeetingEndDate = activeMeeting.endDate
                    }
                } else {
                    state.lastObservedMeetingEndDate = nil
                }
                return state.lastCallEndedAt
            }

            if state.wasBusy {
                let candidateEndedAt: Date
                if !state.wasHardwareCallActive, let observedEnd = state.lastObservedMeetingEndDate {
                    candidateEndedAt = min(now, observedEnd)
                } else {
                    candidateEndedAt = now
                }

                if let existing = state.lastCallEndedAt {
                    state.lastCallEndedAt = max(existing, candidateEndedAt)
                } else {
                    state.lastCallEndedAt = candidateEndedAt
                }

                state.wasBusy = false
                state.wasHardwareCallActive = false
                state.lastObservedMeetingEndDate = nil
            }

            return state.lastCallEndedAt
        }

        return ActiveCallStatus(
            isMicrophoneActive: isMicActive,
            isCameraInUseByOtherApp: isCameraActive,
            isInCalendarMeeting: activeMeeting != nil,
            activeMeetingTitle: activeMeeting?.title,
            activeMeetingEndDate: activeMeeting?.endDate,
            lastCallEndedAt: lastCallEndedAt,
            postCallCooldownSeconds: postCallCooldownSeconds
        )
    }

    // MARK: - Pure Calendar Filtering

    /// Filters snapshots to in-progress busy meetings at `now`, ignoring all-day, `.free`, and cancelled events.
    /// When multiple busy events overlap, selects the one ending latest.
    public static func activeBusyMeeting(
        from events: [CalendarEventSnapshot],
        at now: Date
    ) -> ActiveCalendarMeeting? {
        let matching = events.filter { event in
            guard !event.isAllDay else { return false }
            guard !event.isCancelled else { return false }
            guard event.availability != .free else { return false }
            guard event.endDate > event.startDate else { return false }
            return event.startDate <= now && event.endDate > now
        }

        guard let latestEnding = matching.max(by: { $0.endDate < $1.endDate }) else {
            return nil
        }

        return ActiveCalendarMeeting(title: latestEnding.title, endDate: latestEnding.endDate)
    }

    // MARK: - CoreAudio Hardware Input Probe (Zero Mic Permission Required)

    /// Inspects CoreAudio hardware devices to determine whether any device with input channels > 0
    /// is currently running somewhere on the system. Requires zero microphone capture permission.
    public static func isAnyCoreAudioInputDeviceRunning() -> Bool {
        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddress,
            0,
            nil,
            &dataSize
        )
        guard sizeStatus == noErr, dataSize > 0 else {
            return false
        }

        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        guard deviceCount > 0 else {
            return false
        }

        var deviceIDs = Array<AudioDeviceID>(repeating: 0, count: deviceCount)
        let fetchStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddress,
            0,
            nil,
            &dataSize,
            &deviceIDs
        )
        guard fetchStatus == noErr else {
            return false
        }

        for deviceID in deviceIDs {
            guard coreAudioInputChannelCount(for: deviceID) > 0 else {
                continue
            }
            if isCoreAudioDeviceRunningInput(deviceID) {
                return true
            }
        }
        return false
    }

    private static func coreAudioInputChannelCount(for deviceID: AudioDeviceID) -> Int {
        var streamAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            deviceID,
            &streamAddress,
            0,
            nil,
            &dataSize
        )
        guard sizeStatus == noErr, dataSize >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return 0
        }

        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawBuffer.deallocate() }

        let fetchStatus = AudioObjectGetPropertyData(
            deviceID,
            &streamAddress,
            0,
            nil,
            &dataSize,
            rawBuffer
        )
        guard fetchStatus == noErr else {
            return 0
        }

        let bufferListPointer = rawBuffer.assumingMemoryBound(to: AudioBufferList.self)
        let audioBuffers = UnsafeMutableAudioBufferListPointer(bufferListPointer)
        return audioBuffers.reduce(0) { partial, buffer in
            partial + Int(buffer.mNumberChannels)
        }
    }

    private static func isCoreAudioDeviceRunningInput(_ deviceID: AudioDeviceID) -> Bool {
        var isRunning: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)

        var inputScopeAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &inputScopeAddress, 0, nil, &dataSize, &isRunning) == noErr {
            return isRunning != 0
        }

        // Some HAL drivers expose `kAudioDevicePropertyDeviceIsRunningSomewhere` only on global scope.
        // Fall back to global scope for dedicated input devices (output channels == 0) to avoid false positives from music playback.
        guard coreAudioOutputChannelCount(for: deviceID) == 0 else {
            return false
        }

        isRunning = 0
        dataSize = UInt32(MemoryLayout<UInt32>.size)
        var globalScopeAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let globalStatus = AudioObjectGetPropertyData(
            deviceID,
            &globalScopeAddress,
            0,
            nil,
            &dataSize,
            &isRunning
        )
        return globalStatus == noErr && isRunning != 0
    }

    private static func coreAudioOutputChannelCount(for deviceID: AudioDeviceID) -> Int {
        var streamAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceID, &streamAddress, 0, nil, &dataSize)
        guard sizeStatus == noErr, dataSize >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return 0
        }

        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawBuffer.deallocate() }

        let fetchStatus = AudioObjectGetPropertyData(deviceID, &streamAddress, 0, nil, &dataSize, rawBuffer)
        guard fetchStatus == noErr else {
            return 0
        }

        let bufferListPointer = rawBuffer.assumingMemoryBound(to: AudioBufferList.self)
        let audioBuffers = UnsafeMutableAudioBufferListPointer(bufferListPointer)
        return audioBuffers.reduce(0) { partial, buffer in
            partial + Int(buffer.mNumberChannels)
        }
    }

    // MARK: - CoreMediaIO Camera In-Use Probe

    /// Inspects CoreMediaIO video capture devices to detect whether any camera is actively running
    /// in another process on the system. Requires zero camera capture permission.
    public static func isAnyCoreMediaIOCameraRunning() -> Bool {
        var devicesAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )

        var dataSize: UInt32 = 0
        var dataUsed: UInt32 = 0
        let sizeStatus = CMIOObjectGetPropertyDataSize(
            CMIOObjectID(kCMIOObjectSystemObject),
            &devicesAddress,
            0,
            nil,
            &dataSize
        )
        guard sizeStatus == OSStatus(kCMIOHardwareNoError), dataSize > 0 else {
            return false
        }

        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        guard count > 0 else {
            return false
        }

        var devices = Array<CMIODeviceID>(repeating: 0, count: count)
        let fetchStatus = CMIOObjectGetPropertyData(
            CMIOObjectID(kCMIOObjectSystemObject),
            &devicesAddress,
            0,
            nil,
            dataSize,
            &dataUsed,
            &devices
        )
        guard fetchStatus == OSStatus(kCMIOHardwareNoError) else {
            return false
        }

        for deviceID in devices {
            var runningAddress = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
            )
            var isRunning: UInt32 = 0
            var used: UInt32 = 0
            let status = CMIOObjectGetPropertyData(
                deviceID,
                &runningAddress,
                0,
                nil,
                UInt32(MemoryLayout<UInt32>.size),
                &used,
                &isRunning
            )
            if status == OSStatus(kCMIOHardwareNoError), isRunning != 0 {
                return true
            }
        }
        return false
    }
}
