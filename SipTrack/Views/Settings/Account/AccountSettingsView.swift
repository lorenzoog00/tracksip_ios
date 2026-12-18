import SwiftUI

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
        // Settings can open from Nights, where Social's refresh hasn't run: a number
        // added or removed on another phone shows here too.
        .task { await firebase.refreshPhoneNumber() }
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
                    .endsAboveAppTabBar()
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
            // A notice too: a delete that failed part-way can have taken the social
            // profile, and on Social this page goes with it once the call returns.
            NoticeCenter.shared.show(Notice(
                icon: "exclamationmark.triangle.fill",
                tone: .danger,
                title: "Couldn't delete your account",
                message: message,
                actions: [NoticeAction("OK")]
            ))
        }
    }
}
