import Foundation

/// iPhone-specific experience preferences persisted in App Group defaults.
public struct IOSUserPreferences: Codable, Equatable, Sendable {
    public var voiceCoachingEnabled: Bool
    public var announceRepCounts: Bool
    public var announceCountdowns: Bool
    public var hapticsEnabled: Bool
    public var showLiveCameraPreview: Bool
    public var showSkeletonOverlay: Bool
    public var preferStandingByDefault: Bool

    public static let `default` = IOSUserPreferences()

    public init(
        voiceCoachingEnabled: Bool = true,
        announceRepCounts: Bool = true,
        announceCountdowns: Bool = true,
        hapticsEnabled: Bool = true,
        showLiveCameraPreview: Bool = true,
        showSkeletonOverlay: Bool = true,
        preferStandingByDefault: Bool = false
    ) {
        self.voiceCoachingEnabled = voiceCoachingEnabled
        self.announceRepCounts = announceRepCounts
        self.announceCountdowns = announceCountdowns
        self.hapticsEnabled = hapticsEnabled
        self.showLiveCameraPreview = showLiveCameraPreview
        self.showSkeletonOverlay = showSkeletonOverlay
        self.preferStandingByDefault = preferStandingByDefault
    }
}
