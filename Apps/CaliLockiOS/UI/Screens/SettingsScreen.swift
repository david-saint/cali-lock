import CaliLockCore
import CaliLockStudio
import SwiftUI
#if os(iOS) && canImport(FamilyControls)
import FamilyControls
#endif

/// Screen Time access, the always-allowed list, active hours and unlock sync.
struct SettingsScreen: View {
    let model: CaliLockAppModel
    @State private var showingPicker = false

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

                section("Screen Time") {
                    row(title: "Lock apps on this iPhone", detail: authorizationDetail) {
                        if model.screenTime.authorization == .notDetermined || model.screenTime.authorization == .denied {
                            Button("Allow") { Task { await model.requestScreenTimeAccess() } }
                                .buttonStyle(StudioPrimaryButtonStyle(fill: StudioPalette.volt, height: 36))
                                .frame(width: 92)
                        } else {
                            statusTag(model.screenTime.authorization == .approved ? "On" : "Demo",
                                      tint: model.screenTime.authorization == .approved ? StudioPalette.volt : StudioPalette.boneTertiary)
                        }
                    }
                    Hairline()
                    row(title: "Always allowed", detail: "Phone stays allowed. Tap Edit to allow Messages, Maps, or other essentials.") {
                        Button("Edit") { showingPicker = true }
                            .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 36))
                            .frame(width: 80)
                            .disabled(model.screenTime.authorization != .approved)
                            .opacity(model.screenTime.authorization == .approved ? 1 : 0.4)
                    }
                }

                section("Schedule") {
                    row(title: "Active hours", detail: activeHours) { EmptyView() }
                    Hairline()
                    row(title: "Reset every", detail: "\(model.machine.profile.effectiveSnackIntervalMinutes) minutes at \(model.machine.profile.currentStage.displayName)") { EmptyView() }
                }

                section("Unlock sync") {
                    row(title: "Mac and iPhone", detail: "Finish on either and both open, through your private iCloud.") {
                        statusTag(
                            model.demo.isEnabled ? "Demo" : (model.isCloudKitSyncActive ? "iCloud" : "Local"),
                            tint: StudioPalette.boneTertiary
                        )
                    }
                }
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, PhoneLayout.tabBarClearance)
        }
        .scrollIndicators(.hidden)
        #if os(iOS) && canImport(FamilyControls)
        .sheet(isPresented: $showingPicker) {
            AllowListPicker()
        }
        #endif
    }

    private var authorizationDetail: String {
        switch model.screenTime.authorization {
        case .approved: "Screen Time access granted"
        case .denied: "Access was declined — allow it to lock apps"
        case .notDetermined: "Needs Screen Time access"
        case .unavailable: "Unavailable in the simulator — demo shield"
        }
    }

    private var activeHours: String {
        let hours = model.machine.profile.activeHours
        func fmt(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }
        return "\(fmt(hours.weekdayStartMinute))–\(fmt(hours.weekdayEndMinute)) weekdays"
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).studioLabel(11.5)
                .padding(.bottom, 4)
            content()
        }
        .padding(.top, 40)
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
