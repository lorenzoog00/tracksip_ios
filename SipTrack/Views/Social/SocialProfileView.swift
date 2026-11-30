import SwiftUI
import PhotosUI

/// My social profile: photo, name, username, the incognito default, the stats switch
/// and the friends list.
struct SocialProfileView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var firebase: FirebaseManager

    @State private var showAddPhone = false
    @State private var confirmRemovePhone = false
    @State private var isRemovingPhone = false
    @State private var phoneError: String?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showAvatarOptions = false
    @State private var showPicker = false
    @State private var errorMessage: String?
    @State private var isUpdatingAvatar = false
    /// `notification_prefs/{uid}`; on until loaded, and the switches stay disabled
    /// until then so a stale "on" is never written over a saved "off".
    @State private var notifyReactions = true
    @State private var notifyComments = true
    @State private var notifyReplies = true
    @State private var notifyFriendNights = true
    @State private var notificationPrefsLoaded = false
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

    private var incognitoBinding: Binding<Bool> {
        Binding(
            get: { appState.userProfile.incognitoByDefault },
            set: { newValue in
                var profile = appState.userProfile
                profile.incognitoByDefault = newValue
                appState.updateUserProfile(profile)
            }
        )
    }

    private var showBACBinding: Binding<Bool> {
        Binding(
            get: { appState.userProfile.showBACOnPhotos },
            set: { newValue in
                var profile = appState.userProfile
                profile.showBACOnPhotos = newValue
                appState.updateUserProfile(profile)
            }
        )
    }

    /// Off deletes the stats doc friends read; on publishes it. Synced with the account.
    private var shareStatsBinding: Binding<Bool> {
        Binding(
            get: { appState.shareStatsWithFriends },
            set: { appState.setShareStatsWithFriends($0) }
        )
    }

    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 20) {
                    if let me = friends.myProfile {
                        Button { showAvatarOptions = true } label: {
                            ZStack {
                                AvatarView(profile: me, size: 96)
                                if isUpdatingAvatar {
                                    Circle().fill(AppColors.overlay).frame(width: 96, height: 96)
                                    ProgressView().tint(.white)
                                }
                            }
                        }
                        .disabled(isUpdatingAvatar)

                        nameField

                        NavigationLink {
                            ChooseUsernameView(mode: .rename)
                        } label: {
                            HStack(spacing: 6) {
                                Text("@\(me.username)")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(AppColors.text)
                                Image(systemName: "pencil")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(AppColors.textSecondary)
                            }
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 14))
                            .foregroundStyle(AppColors.danger)
                    }

                    if let me = friends.myProfile {
                        ShareLink(
                            item: "Add me on TrackSip: @\(me.username) \(FriendLink.shareURL(for: me.username).absoluteString)"
                        ) {
                            Label("Share profile", systemImage: "square.and.arrow.up")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(AppColors.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }

                    VStack(spacing: 0) {
                        Toggle(isOn: incognitoBinding) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Incognito by default")
                                    .foregroundStyle(AppColors.text)
                                Text("New nights are hidden from friends unless you turn it off.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppColors.textSecondary)
                            }
                        }
                        .tint(AppColors.accent)
                        .padding(16)

                        Divider().overlay(AppColors.border)

                        Toggle(isOn: showBACBinding) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Show BAC on my photos")
                                    .foregroundStyle(AppColors.text)
                                Text("Friends see your BAC on photos you post. Applies to new photos.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppColors.textSecondary)
                            }
                        }
                        .tint(AppColors.accent)
                        .padding(16)

                        Divider().overlay(AppColors.border)

                        Toggle(isOn: shareStatsBinding) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Show my stats to friends")
                                    .foregroundStyle(AppColors.text)
                                Text("Nights logged, 90-day averages and your favorite drink. Incognito nights never count.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppColors.textSecondary)
                            }
                        }
                        .tint(AppColors.accent)
                        .padding(16)

                        Divider().overlay(AppColors.border)

                        NavigationLink {
                            MyFriendsView()
                        } label: {
                            HStack {
                                Text("My friends")
                                    .foregroundStyle(AppColors.text)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(AppColors.textTertiary)
                            }
                            .padding(16)
                        }
                    }
                    .font(.system(size: 16))
                    .background(AppColors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    phoneSection

                    notificationsSection
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .task { await loadNotificationPrefs() }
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
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Profile photo", isPresented: $showAvatarOptions) {
            Button("Choose photo") { showPicker = true }
            if friends.myProfile?.photoURL != nil {
                Button("Remove photo", role: .destructive) { updateAvatar(nil) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images)
        .sheet(isPresented: $showAddPhone) {
            AddPhoneView { added in
                showAddPhone = false
                // Answered here, so the feed doesn't ask again right after.
                if let uid = firebase.currentUserId() {
                    PhonePrompt.markDismissed(uid: uid)
                }
                if added { friends.clearContactCache() }
            }
        }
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

    // MARK: - Name

    /// Shown above the @username in friends' lists and search; blank shows the
    /// @username alone. Saved on Done or with Save, which shows only once the
    /// name differs from the saved one.
    private var nameField: some View {
        VStack(spacing: 6) {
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
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppColors.accent)
                }
            }
            .font(.system(size: 18, weight: .semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(AppColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            if let nameError {
                Text(nameError)
                    .font(.system(size: 13))
                    .foregroundStyle(AppColors.danger)
                    .multilineTextAlignment(.center)
            }
        }
        .onAppear {
            if !nameFocused && !isSavingName { nameDraft = savedName }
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

    // MARK: - Phone number

    /// Only ever shown here, on the owner's own profile.
    private var phoneSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Phone number")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppColors.textSecondary)
                .textCase(.uppercase)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                if let number = firebase.phoneNumber {
                    HStack {
                        Text(PhoneNumbers.formatted(number))
                            .foregroundStyle(AppColors.text)
                        Spacer()
                        if isRemovingPhone {
                            ProgressView().tint(AppColors.accent)
                        }
                    }
                    .padding(16)

                    Divider().overlay(AppColors.border)

                    HStack(spacing: 0) {
                        Button {
                            phoneError = nil
                            showAddPhone = true
                        } label: {
                            Text("Change")
                                .foregroundStyle(AppColors.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .contentShape(Rectangle())
                        }

                        Divider().overlay(AppColors.border)

                        Button {
                            phoneError = nil
                            confirmRemovePhone = true
                        } label: {
                            Text("Remove")
                                .foregroundStyle(AppColors.danger)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .contentShape(Rectangle())
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .disabled(isRemovingPhone)
                } else {
                    Button {
                        phoneError = nil
                        showAddPhone = true
                    } label: {
                        HStack {
                            Text("Add your number")
                                .foregroundStyle(AppColors.text)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppColors.textTertiary)
                        }
                        .padding(16)
                        .contentShape(Rectangle())
                    }
                }
            }
            .font(.system(size: 16))
            .background(AppColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .confirmationDialog("Remove your number?", isPresented: $confirmRemovePhone, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { removePhone() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Friends won't find you from their contacts.")
            }

            if let phoneError {
                Text(phoneError)
                    .font(.system(size: 12))
                    .foregroundStyle(AppColors.danger)
                    .padding(.leading, 4)
            } else {
                Text("Never shown to anyone. It lets friends find you from their contacts.")
                    .font(.system(size: 12))
                    .foregroundStyle(AppColors.textSecondary)
                    .padding(.leading, 4)
            }
        }
    }

    private func removePhone() {
        guard !isRemovingPhone else { return }
        isRemovingPhone = true
        phoneError = nil
        Task {
            do {
                try await firebase.removePhoneNumber()
                friends.clearContactCache()
            } catch {
                phoneError = FirebaseManager.phoneErrorText(error)
            }
            isRemovingPhone = false
        }
    }

    // MARK: - Notifications

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notifications")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppColors.textSecondary)
                .textCase(.uppercase)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                notificationToggle("Friends starting a night", isOn: prefBinding("friend_nights", $notifyFriendNights))
                Divider().overlay(AppColors.border)
                notificationToggle("Reactions on your night", isOn: prefBinding("reactions", $notifyReactions))
                Divider().overlay(AppColors.border)
                notificationToggle("Comments on your night", isOn: prefBinding("comments", $notifyComments))
                Divider().overlay(AppColors.border)
                notificationToggle("Replies and mentions", isOn: prefBinding("replies", $notifyReplies))
            }
            .font(.system(size: 16))
            .background(AppColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .disabled(!notificationPrefsLoaded)
        }
    }

    private func notificationToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .foregroundStyle(AppColors.text)
        }
        .tint(AppColors.accent)
        .padding(16)
    }

    /// Optimistic: flips at once, saves one key with merge, and flips back with a
    /// notice if the save fails (unless the user has flipped it again since).
    private func prefBinding(_ key: String, _ value: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue },
            set: { newValue in
                value.wrappedValue = newValue
                Task {
                    do {
                        try await FirebaseManager.shared.setNotificationPref(key, on: newValue)
                    } catch {
                        if value.wrappedValue == newValue { value.wrappedValue = !newValue }
                        showSocialNotice(title: "Couldn't save", message: error.localizedDescription)
                    }
                }
            }
        )
    }

    private func loadNotificationPrefs() async {
        guard let prefs = try? await FirebaseManager.shared.notificationPrefs() else { return }
        notifyReactions = prefs.reactions
        notifyComments = prefs.comments
        notifyReplies = prefs.replies
        notifyFriendNights = prefs.friendNights
        notificationPrefsLoaded = true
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
            } label: {
                SettingsRowLabel(title: "Username", detail: "@\(me.username)")
            }
            ShareLink(
                item: "Add me on TrackSip: @\(me.username) \(FriendLink.shareURL(for: me.username).absoluteString)"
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

// MARK: - Account

/// The phone number, how the user is signed in, sign out and delete. Only the phone
/// number lives on the server's social side; the rest is the Firebase account.
struct AccountSettingsView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var friends: FriendsStore
    @EnvironmentObject var firebase: FirebaseManager

    @State private var showAddPhone = false
    @State private var confirmRemovePhone = false
    @State private var isRemovingPhone = false
    @State private var phoneError: String?
    @State private var showDeleteAccountConfirm = false
    @State private var deletingAccount = false
    /// Sign Out is disabled while the push token is being removed (at most ~2 s).
    @State private var isSigningOut = false
    @State private var deleteError: String? = nil
    @State private var showDeletePasswordPrompt = false

    var body: some View {
        List {
            if firebase.isSignedIn {
                phoneSection
                signInSection
                accountActionsSection
            } else {
                signedOutSection
            }
        }
        .settingsList()
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove your number?", isPresented: $confirmRemovePhone, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { removePhone() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Friends won't find you from their contacts.")
        }
        .sheet(isPresented: $showAddPhone) {
            AddPhoneView { added in
                showAddPhone = false
                // Answered here, so the feed doesn't ask again right after.
                if let uid = firebase.currentUserId() {
                    PhonePrompt.markDismissed(uid: uid)
                }
                if added { friends.clearContactCache() }
            }
        }
        .onChange(of: showDeleteAccountConfirm) { _, asked in
            guard asked else { return }
            showDeleteAccountConfirm = false
            NoticeCenter.shared.show(Notice(
                icon: "person.crop.circle.badge.xmark",
                tone: .danger,
                title: "Delete account?",
                message: "This is permanent. Your cloud account, events, drinks, and profile will be erased.",
                actions: [
                    // The notice is gone before this runs, so the Google
                    // re-authentication sheet has a clear screen to open onto.
                    NoticeAction("Delete forever", kind: .destructive) {
                        Task { await performDeleteAccount() }
                    },
                    NoticeAction("Cancel", kind: .quiet)
                ]
            ))
        }
        .onChange(of: showDeletePasswordPrompt) { _, asked in
            guard asked else { return }
            showDeletePasswordPrompt = false
            NoticeCenter.shared.show(Notice(
                icon: "lock.fill",
                tone: .danger,
                title: "Confirm your password",
                message: "For your security, enter your password to delete your account.",
                field: NoticeField(placeholder: "Password"),
                actions: [
                    NoticeAction("Delete forever", kind: .destructive, input: { password in
                        Task { await performDeleteAccount(password: password) }
                    }),
                    NoticeAction("Cancel", kind: .quiet)
                ]
            ))
        }
    }

    // MARK: Phone number

    private var phoneSection: some View {
        Section {
            if let number = firebase.phoneNumber {
                HStack(spacing: 12) {
                    Text(PhoneNumbers.formatted(number))
                        .foregroundStyle(AppColors.text)
                    Spacer(minLength: 8)
                    if isRemovingPhone {
                        ProgressView().tint(AppColors.accent)
                    } else {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                            Text("Verified")
                        }
                        .font(.footnote)
                        .foregroundStyle(SettingsStyle.switchTint)
                    }
                }
                .accessibilityElement(children: .combine)
                Button {
                    phoneError = nil
                    showAddPhone = true
                } label: {
                    Text("Change number")
                        .foregroundStyle(AppColors.accent)
                }
                .disabled(isRemovingPhone)
                Button {
                    phoneError = nil
                    confirmRemovePhone = true
                } label: {
                    Text("Remove number")
                        .foregroundStyle(AppColors.danger)
                }
                .disabled(isRemovingPhone)
            } else {
                Button {
                    phoneError = nil
                    showAddPhone = true
                } label: {
                    HStack {
                        SettingsRowLabel(title: "Add your number")
                        SettingsChevron()
                    }
                }
            }
        } header: {
            Text("Phone number")
        } footer: {
            if let phoneError {
                Text(phoneError)
                    .foregroundStyle(AppColors.danger)
            } else {
                Text("Friends who have your number saved can find you. Nobody sees it.")
            }
        }
        .settingsRows()
    }

    private func removePhone() {
        guard !isRemovingPhone else { return }
        isRemovingPhone = true
        phoneError = nil
        Task {
            do {
                try await firebase.removePhoneNumber()
                friends.clearContactCache()
            } catch {
                phoneError = FirebaseManager.phoneErrorText(error)
            }
            isRemovingPhone = false
        }
    }

    // MARK: Sign-in

    private var signInSection: some View {
        Section {
            if let email = firebase.userEmail {
                LabeledContent("Email") {
                    Text(email)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            LabeledContent("Cloud sync") {
                HStack(spacing: 6) {
                    Circle()
                        .fill(SettingsStyle.switchTint)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text("On")
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
        } header: {
            Text("Sign-in")
        }
        .settingsRows()
    }

    private var signedOutSection: some View {
        Section {
            NavigationLink {
                AuthView(startOnSignUp: false)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in to sync")
                        .foregroundStyle(AppColors.text)
                    Text("Back up your data across devices")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
        } header: {
            Text("Sign-in")
        }
        .settingsRows()
    }

    // MARK: Sign out and delete

    private var accountActionsSection: some View {
        Section {
            Button {
                guard !isSigningOut else { return }
                isSigningOut = true
                Task {
                    await firebase.signOut()
                    isSigningOut = false
                }
            } label: {
                Text(isSigningOut ? "Signing out…" : "Sign out")
                    .fontWeight(.medium)
                    .foregroundStyle(AppColors.text)
                    .frame(maxWidth: .infinity)
            }
            .disabled(isSigningOut)
            Button(role: .destructive) {
                showDeleteAccountConfirm = true
            } label: {
                HStack(spacing: 8) {
                    if deletingAccount {
                        ProgressView().tint(AppColors.danger)
                    }
                    Text(deletingAccount ? "Deleting…" : "Delete account")
                        .fontWeight(.medium)
                }
                .foregroundStyle(AppColors.danger)
                .frame(maxWidth: .infinity)
            }
            .disabled(deletingAccount)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let deleteError {
                    Text(deleteError)
                        .foregroundStyle(AppColors.danger)
                }
                Text("Deleting removes your nights, photos and friends for good.")
            }
        }
        .settingsRows()
    }

    private func performDeleteAccount(password: String? = nil) async {
        deletingAccount = true
        deleteError = nil
        defer { deletingAccount = false }
        switch await firebase.deleteAccount(password: password) {
        case .deleted:
            appState.shouldShowAuth = true
        case .cancelled:
            break
        case .needsPassword:
            // Email/password accounts have to prove it's them before the
            // backend will accept the delete. The notice owns the field now,
            // and a fresh one starts empty.
            showDeletePasswordPrompt = true
        case .failed(let message):
            deleteError = message
        }
    }
}

// MARK: - Privacy

/// What friends see, and the ad consent choices where the law asks for them.
struct PrivacySettingsView: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject private var consent = ConsentManager.shared

    /// Off deletes the stats doc friends read; on publishes it. Synced with the account.
    private var shareStatsBinding: Binding<Bool> {
        Binding(
            get: { appState.shareStatsWithFriends },
            set: { appState.setShareStatsWithFriends($0) }
        )
    }

    var body: some View {
        List {
            Section {
                SettingsSwitch(
                    title: "Incognito by default",
                    subtitle: "New nights are hidden from friends unless you turn it off.",
                    isOn: appState.settingBinding(\.incognitoByDefault)
                )
                SettingsSwitch(
                    title: "Show BAC on my photos",
                    subtitle: "Friends see your BAC on photos you post. Applies to new photos.",
                    isOn: appState.settingBinding(\.showBACOnPhotos)
                )
                SettingsSwitch(
                    title: "Show my stats to friends",
                    subtitle: "Nights logged, 90-day averages and your favorite drink. Incognito nights never count.",
                    isOn: shareStatsBinding
                )
            } header: {
                Text("Friends")
            }
            .settingsRows()

            if consent.requiresPrivacyOptions {
                Section {
                    Button {
                        Task { await consent.presentPrivacyOptions() }
                    } label: {
                        SettingsExternalRow(title: "Ad privacy choices")
                    }
                } header: {
                    Text("Ads")
                } footer: {
                    if let error = consent.privacyError {
                        Text(error)
                            .foregroundStyle(AppColors.danger)
                    }
                }
                .settingsRows()
            }
        }
        .settingsList()
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }
}
