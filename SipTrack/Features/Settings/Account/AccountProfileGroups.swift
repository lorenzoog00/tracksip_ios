import PhotosUI
import SwiftUI

/// Photo, name, @username and the share link, at the top of Account. Each saves on its
/// own: the photo once picked, the name when the field is left or Done is tapped.
struct AccountProfileGroups: View {
    let profile: FriendProfile
    @EnvironmentObject private var friends: FriendsStore
    @Environment(SettingsEnvironment.self) private var settings

    @State private var pickerItem: PhotosPickerItem?
    @State private var showAvatarOptions = false
    @State private var showPicker = false
    @State private var avatarError: String?
    @State private var isUpdatingAvatar = false
    /// The Name field as typed. It follows the saved name while not being edited.
    @State private var nameDraft: String
    @State private var isSavingName = false
    /// The server's reason for refusing a name, shown under the field.
    @State private var nameError: String?
    @FocusState private var nameFocused: Bool

    init(profile: FriendProfile) {
        self.profile = profile
        // From the first frame, or Save would show for a moment on a name nobody changed.
        _nameDraft = State(initialValue: profile.name ?? "")
    }

    private var savedName: String { friends.myProfile?.name ?? profile.name ?? "" }

    private var trimmedNameDraft: String {
        nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var nameChanged: Bool { trimmedNameDraft != savedName }

    var body: some View {
        // One view, not a Group: a Group would give each section its own copy of the
        // handlers below.
        VStack(alignment: .leading, spacing: 0) {
            photoSection
            nameSection
            SettingsSection {
                SettingsLinkRow(String(localized: "Username"), value: "@\(profile.username)") {
                    ChooseUsernameView(mode: .rename)
                }
                ShareLink(
                    item: String(localized: "Add me on Tracksip: @\(profile.username) \(FriendLink.shareURL(for: profile.username).absoluteString)")
                ) {
                    SettingsRowLabel(String(localized: "Share profile"), accessory: .symbol("square.and.arrow.up"))
                }
                .buttonStyle(.dsListRow)
            }
        }
        .onAppear {
            if !nameFocused && !isSavingName { nameDraft = savedName }
        }
        .onChange(of: friends.myProfile?.name) { _, name in
            // Saved elsewhere (or loaded late): show it, unless it's being typed over.
            if !nameFocused && !isSavingName { nameDraft = name ?? "" }
        }
        .onChange(of: nameDraft) { _, typed in
            let capped = DisplayNameRules.capped(typed)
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
                    settings.showFailure(String(localized: "Photo unavailable"), message: String(localized: "That photo couldn't be loaded. Try another one."))
                }
            }
        }
    }

    // MARK: Photo

    private var photoSection: some View {
        SettingsSection(String(localized: "Profile")) {
            Button { showAvatarOptions = true } label: {
                DSListRow(String(localized: "Profile photo"), subtitle: Text("Choose or remove your photo"), leading: {
                    DSAvatar(name: profile.name ?? profile.username, colorHex: profile.avatarColor,
                             photoURL: profile.photoURL, size: .large)
                        .overlay {
                            if isUpdatingAvatar {
                                Circle().fill(DSColor.background.opacity(DSOpacity.pressed))
                                ProgressView().tint(DSColor.textPrimary)
                            }
                        }
                        .animation(DSMotion.fade, value: isUpdatingAvatar)
                }, trailing: {
                    SettingsPill(title: String(localized: "Edit"))
                })
            }
            .buttonStyle(.dsListRow)
            .disabled(isUpdatingAvatar)
            .accessibilityLabel("Profile photo")
            .accessibilityHint("Choose or remove your photo")
        } footer: {
            SettingsFooterText(error: avatarError)
        }
    }

    // MARK: Name

    /// Shown above the @username in friends' lists and search; blank shows the @username
    /// alone.
    private var nameSection: some View {
        SettingsSection(String(localized: "Name")) {
            HStack(spacing: DSSpacing.s) {
                TextField("Your name", text: $nameDraft)
                    .focused($nameFocused)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { saveName() }
                    .dsText(.body)
                    .foregroundStyle(DSColor.textPrimary)
                    .accessibilityLabel("Name")
                if isSavingName {
                    ProgressView()
                        .controlSize(.small)
                        .tint(DSColor.textSecondary)
                } else if nameChanged {
                    Button("Save") { saveName() }
                        .buttonStyle(.dsPill(.primary))
                }
            }
            .animation(DSMotion.fade, value: [nameChanged, isSavingName])
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.xs)
            .frame(minHeight: DSSize.rowCompact)
        } footer: {
            SettingsFooterText(text: String(localized: "Shown above your @username. Leave it empty to show just your @username."),
                               error: nameError)
        }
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
        avatarError = nil
        Task {
            do {
                try await friends.setAvatar(image)
            } catch {
                avatarError = error.localizedDescription
            }
            isUpdatingAvatar = false
        }
    }
}

/// The name as the server takes it.
enum DisplayNameRules {
    /// The server's limit, in Unicode scalars: what its `[...name].length` counts.
    static let limit = 30

    /// The name cut to the limit as the server counts it (an emoji can be several scalars),
    /// on whole characters so none is split.
    static func capped(_ name: String) -> String {
        var capped = name
        while capped.unicodeScalars.count > limit { capped.removeLast() }
        return capped
    }
}
