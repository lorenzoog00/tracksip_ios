import SwiftUI
import PhotosUI

// MARK: - Edit profile

/// Photo, name, @username and the share link. Each saves on its own: the photo once
/// picked, the name when the field is left or Done is tapped.
struct EditProfileSettingsView: View {
    @EnvironmentObject var friends: FriendsStore

    @State private var pickerItem: PhotosPickerItem?
    @State private var showAvatarOptions = false
    @State private var showPicker = false
    @State private var errorMessage: String?
    @State private var isUpdatingAvatar = false
    /// The Name field as typed. It follows the saved name while not being edited.
    @State private var nameDraft = ""
    @State private var isSavingName = false
    /// The server's reason for refusing a name, shown under the field.
    @State private var nameError: String?
    @FocusState private var nameFocused: Bool

    /// The server's limit, in Unicode scalars: what its `[...name].length` counts.
    private static let nameLimit = 30

    private var savedName: String { friends.myProfile?.name ?? "" }

    private var trimmedNameDraft: String {
        nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var nameChanged: Bool { trimmedNameDraft != savedName }

    var body: some View {
        List {
            if let me = friends.myProfile {
                avatarSection(me)
                nameSection
                usernameSection(me)
            }
        }
        .settingsList()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Edit profile")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !nameFocused && !isSavingName { nameDraft = savedName }
        }
        .onChange(of: friends.myProfile?.name) { _, name in
            // Saved elsewhere (or loaded late): show it, unless it's being typed over.
            if !nameFocused && !isSavingName { nameDraft = name ?? "" }
        }
        .onChange(of: nameDraft) { _, typed in
            // Counted as the server counts (an emoji can be several scalars), cut on whole
            // characters so none is split.
            var capped = typed
            while capped.unicodeScalars.count > Self.nameLimit { capped.removeLast() }
            if capped != typed { nameDraft = capped }
            nameError = nil
        }
        // Leaving the field saves it, as Done does.
        .onChange(of: nameFocused) { _, focused in
            if !focused { saveName() }
        }
        .onDisappear {
            if nameChanged { saveName() }
        }
        .confirmationDialog("Profile photo", isPresented: $showAvatarOptions) {
            Button("Choose photo") { showPicker = true }
            if friends.myProfile?.photoURL != nil {
                Button("Remove photo", role: .destructive) { updateAvatar(nil) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images)
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                defer { pickerItem = nil }
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    updateAvatar(image)
                } else {
                    showSocialNotice(title: "Photo unavailable", message: "That photo couldn't be loaded. Try another one.")
                }
            }
        }
    }

    private func avatarSection(_ me: FriendProfile) -> some View {
        Section {
            VStack(spacing: 10) {
                Button { showAvatarOptions = true } label: {
                    VStack(spacing: 10) {
                        ZStack {
                            AvatarView(profile: me, size: 96)
                            if isUpdatingAvatar {
                                Circle().fill(AppColors.overlay).frame(width: 96, height: 96)
                                ProgressView().tint(.white)
                            }
                        }
                        Text("Edit photo")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppColors.accent)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isUpdatingAvatar)
                .accessibilityLabel("Profile photo")
                .accessibilityHint("Choose or remove your photo")

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(AppColors.danger)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
    }

    /// Shown above the @username in friends' lists and search; blank shows the
    /// @username alone.
    private var nameSection: some View {
        Section {
            HStack(spacing: 10) {
                TextField("Your name", text: $nameDraft)
                    .focused($nameFocused)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { saveName() }
                    .foregroundStyle(AppColors.text)
                    .accessibilityLabel("Name")
                if isSavingName {
                    ProgressView()
                        .controlSize(.small)
                        .tint(AppColors.accent)
                } else if nameChanged {
                    Button("Save") { saveName() }
                        .fontWeight(.semibold)
                        .foregroundStyle(AppColors.accent)
                        // Borderless, so a tap on the field isn't taken as Save.
                        .buttonStyle(.borderless)
                }
            }
        } header: {
            Text("Name")
        } footer: {
            if let nameError {
                Text(nameError)
                    .foregroundStyle(AppColors.danger)
            } else {
                Text("Shown above your @username. Leave it empty to show just your @username.")
            }
        }
        .settingsRows()
    }

    private func usernameSection(_ me: FriendProfile) -> some View {
        Section {
            NavigationLink {
                ChooseUsernameView(mode: .rename)
                    .endsAboveAppTabBar()
            } label: {
                SettingsRowLabel(title: "Username", detail: "@\(me.username)")
            }
            ShareLink(
                item: "Add me on Tracksip: @\(me.username) \(FriendLink.shareURL(for: me.username).absoluteString)"
            ) {
                Label("Share profile", systemImage: "square.and.arrow.up")
                    .foregroundStyle(AppColors.accent)
            }
        }
        .settingsRows()
    }

    private func saveName() {
        guard !isSavingName else { return }
        let name = trimmedNameDraft
        nameFocused = false
        guard name != savedName else {
            // Nothing new; just drop stray spaces.
            if nameDraft != name { nameDraft = name }
            return
        }
        isSavingName = true
        nameError = nil
        Task {
            do {
                let saved = try await friends.setDisplayName(name)
                // Typed over while saving: keep the newer text (Save shows again).
                if trimmedNameDraft == name { nameDraft = saved ?? "" }
            } catch {
                // The server's own copy: "Names can be up to 30 characters." and the like.
                nameError = error.localizedDescription
            }
            isSavingName = false
        }
    }

    private func updateAvatar(_ image: UIImage?) {
        isUpdatingAvatar = true
        errorMessage = nil
        Task {
            do {
                try await friends.setAvatar(image)
            } catch {
                errorMessage = error.localizedDescription
            }
            isUpdatingAvatar = false
        }
    }
}
