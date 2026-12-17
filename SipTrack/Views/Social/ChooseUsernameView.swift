import SwiftUI
import PhotosUI

/// Claims a username (and optionally a photo) so the user can join the Friends tab.
/// In `.rename` mode it is pushed from the profile screen and dismisses on success.
struct ChooseUsernameView: View {
    enum Mode { case create, rename }

    var mode: Mode = .create
    /// Room kept under the form, so it scrolls clear of Social's floating camera.
    var bottomRoom: CGFloat = 0
    /// Create mode in the guided sign-up: the username is claimed (and the photo tried),
    /// so the flow moves on. Social needs none: its profile listener does that.
    var onClaimed: (() -> Void)? = nil
    /// Create mode in the guided sign-up: "Skip for now" appears once a claim has failed,
    /// so a bad connection never holds sign-up. Social asks again later.
    var onSkip: (() -> Void)? = nil

    @EnvironmentObject var friends: FriendsStore
    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var errorMessage: String?
    @State private var isSubmitting = false
    /// A claim has failed at least once (see `onSkip`).
    @State private var claimFailed = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickedImage: UIImage?
    @FocusState private var focused: Bool

    private static let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789._")

    private var isValid: Bool {
        (3...20).contains(username.count) && username.allSatisfy { Self.allowed.contains($0) }
    }

    /// Live hint under the field, mirroring the server rules.
    private var hint: String {
        if username.isEmpty { return "3-20 characters: lowercase letters, numbers, . and _" }
        if username.count < 3 { return "Too short. Use at least 3 characters." }
        if username.count > 20 { return "Too long. Use at most 20 characters." }
        if !username.allSatisfy({ Self.allowed.contains($0) }) {
            return "Only lowercase letters, numbers, . and _ are allowed."
        }
        return "Looks good."
    }

    private var hintColor: Color {
        username.isEmpty || isValid ? DSColor.textSecondary : DSColor.danger
    }

    var body: some View {
        ZStack {
            DSColor.background.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.l) {
                    OnboardingHeading(title: mode == .create ? "Choose a username" : "Change username",
                                      message: "This is how friends find you.")

                    if mode == .create {
                        photoPicker
                            .frame(maxWidth: .infinity)
                    }

                    VStack(alignment: .leading, spacing: DSSpacing.xs) {
                        HStack(spacing: DSSpacing.xxs) {
                            Text("@")
                                .foregroundStyle(DSColor.textSecondary)
                            TextField("username", text: $username)
                                .focused($focused)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.done)
                                .onSubmit { submit() }
                        }
                        .onboardingField(invalid: errorMessage != nil)

                        Text(hint)
                            .dsText(.footnote)
                            .foregroundStyle(hintColor)
                            .fixedSize(horizontal: false, vertical: true)

                        if let errorMessage {
                            OnboardingFieldError(errorMessage)
                        }
                    }

                    VStack(spacing: DSSpacing.xs) {
                        Button(action: submit) {
                            if isSubmitting {
                                ProgressView().tint(DSColor.onPrimary)
                            } else {
                                Text(mode == .create ? "Continue" : "Save")
                            }
                        }
                        .buttonStyle(.dsPrimary)
                        .disabled(!isValid || isSubmitting)

                        if let onSkip, claimFailed, !isSubmitting {
                            OnboardingTextButton("Skip for now", action: onSkip)
                        }
                    }
                }
                .padding(.horizontal, DSSpacing.l)
                .padding(.top, DSSpacing.m)
                .padding(.bottom, bottomRoom)
            }
        }
        .navigationTitle(mode == .rename ? "Username" : "")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: username) { _, newValue in
            // Usernames are lowercase on the server; fold what the keyboard gives us.
            let folded = newValue.lowercased()
            if folded != newValue { username = folded }
            errorMessage = nil
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    pickedImage = image
                } else {
                    showSocialNotice(title: "Photo unavailable", message: "That photo couldn't be loaded. Try another one.")
                }
                pickerItem = nil
            }
        }
    }

    private var photoPicker: some View {
        PhotosPicker(selection: $pickerItem, matching: .images) {
            VStack(spacing: DSSpacing.xs) {
                ZStack {
                    Circle().fill(DSColor.surface)
                    if let pickedImage {
                        Image(uiImage: pickedImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "camera.fill")
                            .dsText(.title)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                }
                .frame(width: 96, height: 96)
                .clipShape(Circle())

                Text(pickedImage == nil ? "Add a photo (optional)" : "Change photo")
                    .dsText(.footnote, weight: .semibold)
                    .foregroundStyle(DSColor.textPrimary)
            }
        }
    }

    private func submit() {
        guard isValid, !isSubmitting else { return }
        focused = false
        isSubmitting = true
        errorMessage = nil
        let name = username
        let image = pickedImage
        Task {
            do {
                try await friends.claimUsername(name)
                if mode == .create, let image {
                    // The username is already claimed; a failed photo must not undo that.
                    do {
                        try await friends.setAvatar(image)
                    } catch {
                        showSocialNotice(
                            title: "Photo not uploaded",
                            message: "Username saved, but the photo couldn't be uploaded. Add it from your profile."
                        )
                    }
                }
                isSubmitting = false
                if mode == .rename { dismiss() }
                // In create mode the profile listener flips SocialRootView to the feed;
                // the guided sign-up moves on.
                if mode == .create { onClaimed?() }
            } catch {
                isSubmitting = false
                claimFailed = true
                errorMessage = error.localizedDescription
            }
        }
    }
}
