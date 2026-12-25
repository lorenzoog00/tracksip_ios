import SwiftUI
import PhotosUI

/// Claims a username (and optionally a photo) so the user can join the Friends tab.
/// In `.rename` mode it is pushed from the profile screen and dismisses on success.
struct ChooseUsernameView: View {
    enum Mode { case create, rename }

    var mode: Mode = .create
    /// Create mode in the guided sign-up: the username is claimed (and the photo tried),
    /// so the flow moves on. Social needs none: its profile listener does that.
    var onClaimed: (() -> Void)? = nil
    /// Create mode in the guided sign-up: "Skip for now" appears once a claim has failed,
    /// so a bad connection never holds sign-up. Social asks again later.
    var onSkip: (() -> Void)? = nil

    @EnvironmentObject var friends: FriendsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.showNotice) private var showNotice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var username = ""
    @State private var errorMessage: String?
    @State private var isSubmitting = false
    /// A claim has failed at least once (see `onSkip`).
    @State private var claimFailed = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickedImage: UIImage?
    @FocusState private var focused: Bool

    private var isValid: Bool { FriendLink.isValid(username) }
    /// The error's line comes or goes, and the button under it makes room.
    private var errorChange: Animation { reduceMotion ? DSMotion.fade : DSMotion.settle }

    var body: some View {
        let hint = UsernameHint.line(for: username)
        OnboardingScrollingLayout {
            OnboardingHeading(title: mode == .create ? String(localized: "Choose a username") : String(localized: "Change username"),
                              message: String(localized: "This is how friends find you."))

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
                OnboardingFieldNote(hint.text, color: hint.isProblem ? DSColor.danger : DSColor.textSecondary)
                if let errorMessage {
                    OnboardingFieldError(errorMessage)
                }
            }

            VStack(spacing: DSSpacing.xs) {
                OnboardingPrimaryButton(mode == .create ? String(localized: "Continue") : String(localized: "Save"), isLoading: isSubmitting,
                                        action: submit)
                    .disabled(!isValid || isSubmitting)
                if let onSkip, claimFailed, !isSubmitting {
                    OnboardingTextButton(String(localized: "Skip for now"), action: onSkip)
                }
            }
        }
        .navigationTitle(mode == .rename ? "Username" : "")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: username) { _, newValue in
            // Usernames are lowercase on the server; fold what the keyboard gives us.
            let folded = newValue.lowercased()
            if folded != newValue { username = folded }
            if errorMessage != nil { withAnimation(errorChange) { errorMessage = nil } }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    pickedImage = image
                } else {
                    showNotice(.failure(String(localized: "Photo unavailable"), message: String(localized: "That photo couldn't be loaded. Try another one.")))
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
        withAnimation(errorChange) {
            isSubmitting = true
            errorMessage = nil
        }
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
                        showNotice(.failure(
                            String(localized: "Photo not uploaded"),
                            message: String(localized: "Username saved, but the photo couldn't be uploaded. Add it from your profile.")
                        ))
                    }
                }
                isSubmitting = false
                if mode == .rename { dismiss() }
                // In create mode the profile listener flips SocialRootScreen to the feed;
                // the guided sign-up moves on.
                if mode == .create { onClaimed?() }
            } catch {
                withAnimation(errorChange) {
                    isSubmitting = false
                    claimFailed = true
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
