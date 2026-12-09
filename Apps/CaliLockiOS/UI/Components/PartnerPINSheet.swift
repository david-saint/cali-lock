import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Studio Black modal sheet for setting up or verifying the Stage 4 Mastery Partner PIN.
struct PartnerPINSheet: View {
    enum Mode {
        case setup
        case verify(title: String, detail: String)
    }

    let mode: Mode
    var onVerify: (String) -> Bool
    var onSave: (String) -> Result<Void, PartnerPINError>
    var onSuccess: () -> Void
    var onCancel: () -> Void

    @State private var firstEntry = ""
    @State private var confirmEntry = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                StudioBackdrop()
                VStack(alignment: .leading, spacing: 18) {
                    Text(eyebrow)
                        .studioLabel(11, color: StudioPalette.volt)
                        .padding(.top, 8)
                    Text(headline)
                        .posterStyle(36)
                    Text(descriptionText)
                        .coachStyle(16, color: StudioPalette.boneLabel)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 12) {
                        pinField(placeholder: firstPlaceholder, text: $firstEntry)
                        if case .setup = mode {
                            pinField(placeholder: "Confirm Partner PIN", text: $confirmEntry)
                        }
                    }
                    .padding(.top, 4)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(StudioType.ui(13.5, weight: .medium))
                            .foregroundStyle(StudioPalette.coral)
                    }

                    Spacer()

                    Button(primaryActionLabel, action: submit)
                        .buttonStyle(StudioPrimaryButtonStyle(fill: StudioPalette.volt, height: 52))
                }
                .padding(.horizontal, PhoneLayout.side)
                .padding(.bottom, 18)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                        .foregroundStyle(StudioPalette.boneSecondary)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var eyebrow: String {
        switch mode {
        case .setup: "Stage 4 Mastery · Partner PIN"
        case .verify: "Partner PIN required"
        }
    }

    private var headline: String {
        switch mode {
        case .setup: "Hand your phone to a friend"
        case let .verify(title, _): title
        }
    }

    private var descriptionText: String {
        switch mode {
        case .setup:
            "Have a trusted friend enter a 4–8 digit PIN. It protects Screen Time allow-list edits, schedule changes, and Mastery debt overrides."
        case let .verify(_, detail):
            detail
        }
    }

    private var firstPlaceholder: String {
        switch mode {
        case .setup: "Enter 4–8 digit PIN"
        case .verify: "Partner PIN"
        }
    }

    private var primaryActionLabel: String {
        switch mode {
        case .setup: "Save Partner PIN"
        case .verify: "Verify PIN"
        }
    }

    private func pinField(placeholder: String, text: Binding<String>) -> some View {
        SecureField(placeholder, text: text)
            .font(StudioType.ui(18, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(StudioPalette.bone)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(StudioPalette.wristWell, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(StudioPalette.hairline, lineWidth: 1)
            )
    }

    private func submit() {
        errorMessage = nil
        switch mode {
        case .setup:
            guard PartnerPINHasher.isValidFormat(firstEntry) else {
                errorMessage = "PIN must be 4 to 8 digits (numbers only)."
                return
            }
            guard firstEntry == confirmEntry else {
                errorMessage = "PIN entries don't match."
                return
            }
            switch onSave(firstEntry) {
            case .success:
                onSuccess()
            case .failure(.invalidFormat):
                errorMessage = "PIN must be 4 to 8 digits."
            case .failure(.storageFailure):
                errorMessage = "Could not store PIN in Keychain. Try again."
            }

        case .verify:
            guard onVerify(firstEntry) else {
                errorMessage = "Incorrect Partner PIN."
                firstEntry = ""
                return
            }
            onSuccess()
        }
    }
}
