import SwiftUI

// MARK: - Account

/// The profile card's page: the profile first (photo, name, @username, share), then the
/// phone number, how the user is signed in, and last Sign out and Delete account. Only the
/// profile and the phone number live on the server's social side; the rest is the Firebase
/// account.
struct AccountScreen: View {
    @EnvironmentObject private var friends: FriendsStore
    @EnvironmentObject private var firebase: FirebaseManager

    var body: some View {
        AccountContent(isSignedIn: firebase.isSignedIn, profile: friends.myProfile,
                       phoneNumber: firebase.phoneNumber, email: firebase.userEmail)
            // Settings can open from Nights, where Social's refresh hasn't run: a number
            // added or removed on another phone shows here too.
            .task { await firebase.refreshPhoneNumber() }
    }
}

/// The page drawn from what it shows, so a picture of it needs no account. Its groups
/// still act through the stores in the environment.
struct AccountContent: View {
    let isSignedIn: Bool
    let profile: FriendProfile?
    let phoneNumber: String?
    let email: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsScrollPage(String(localized: "Account")) {
            if isSignedIn {
                if let profile {
                    AccountProfileGroups(profile: profile)
                }
                AccountPhoneGroup(phoneNumber: phoneNumber)
                AccountSignInGroup(email: email)
                AccountActionsGroup()
            } else {
                SettingsSection(String(localized: "Sign-in")) {
                    SettingsLinkRow(String(localized: "Sign in to sync"), subtitle: String(localized: "Back up your data across devices")) {
                        AuthView(startOnSignUp: false)
                    }
                }
            }
        }
        // On the page: a number removed takes two rows, and the groups below close the gap.
        .animation(reduceMotion ? nil : DSMotion.travel, value: phoneNumber)
        // The name field's keyboard goes as the page scrolls, as it did before.
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: - Phone number

/// The number friends find you by. Adding asks in a sheet; removing asks first.
private struct AccountPhoneGroup: View {
    let phoneNumber: String?
    @EnvironmentObject private var friends: FriendsStore
    @EnvironmentObject private var firebase: FirebaseManager

    @State private var showAddPhone = false
    @State private var confirmRemovePhone = false
    @State private var isRemovingPhone = false
    @State private var phoneError: String?

    var body: some View {
        SettingsSection(String(localized: "Phone number")) {
            if let phoneNumber {
                DSListRow(PhoneNumbers.formatted(phoneNumber), size: .compact, trailing: {
                    if isRemovingPhone {
                        ProgressView().tint(DSColor.textSecondary)
                    } else {
                        Label("Verified", systemImage: "checkmark")
                            .dsText(.footnote, weight: .semibold)
                            .foregroundStyle(DSColor.success)
                    }
                })
                .accessibilityElement(children: .combine)
                SettingsActionRow(title: String(localized: "Change number"), isBusy: false) { askForNumber() }
                    .disabled(isRemovingPhone)
                SettingsActionRow(title: String(localized: "Remove number"), isDestructive: true, isBusy: isRemovingPhone) {
                    phoneError = nil
                    confirmRemovePhone = true
                }
            } else {
                Button { askForNumber() } label: {
                    SettingsRowLabel(String(localized: "Add your number"), icon: "phone.fill")
                }
                .buttonStyle(.dsListRow)
            }
        } footer: {
            SettingsFooterText(text: String(localized: "Friends who have your number saved can find you. Nobody sees it."), error: phoneError)
        }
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
    }

    private func askForNumber() {
        phoneError = nil
        showAddPhone = true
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
}

// MARK: - Sign-in

private struct AccountSignInGroup: View {
    let email: String?

    var body: some View {
        SettingsSection(String(localized: "Sign-in")) {
            if let email {
                DSListRow(String(localized: "Email"), size: .compact, trailing: {
                    Text(email)
                        .dsText(.body)
                        .foregroundStyle(DSColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                })
                .accessibilityElement(children: .combine)
            }
            DSListRow(String(localized: "Cloud sync"), size: .compact, trailing: {
                HStack(spacing: DSSpacing.xs) {
                    Circle()
                        .fill(DSColor.success)
                        .frame(width: DSSpacing.xs, height: DSSpacing.xs)
                        .accessibilityHidden(true)
                    DSListValue(String(localized: "On"))
                }
            })
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Sign out and delete

/// Sign out, then Delete account in red and apart, confirmed by a notice; an email account
/// confirms its password in a second one.
private struct AccountActionsGroup: View {
    @Environment(SessionStore.self) private var session
    @Environment(SettingsEnvironment.self) private var settings

    /// Sign Out is disabled while the push token is being removed (at most ~2 s).
    @State private var isSigningOut = false
    @State private var deletingAccount = false
    @State private var deleteError: String?

    var body: some View {
        SettingsSection {
            SettingsActionRow(title: isSigningOut ? String(localized: "Signing out…") : String(localized: "Sign out"), isBusy: isSigningOut) {
                signOut()
            }
        }
        SettingsSection {
            SettingsActionRow(title: deletingAccount ? String(localized: "Deleting…") : String(localized: "Delete account"), isDestructive: true,
                              isBusy: deletingAccount) {
                confirmDelete()
            }
        } footer: {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                if let deleteError {
                    Text(deleteError)
                        .foregroundStyle(DSColor.danger)
                }
                Text("Deleting removes your nights, photos and friends for good.")
            }
        }
    }

    private func signOut() {
        guard !isSigningOut else { return }
        isSigningOut = true
        Task {
            await session.signOut()
            isSigningOut = false
        }
    }

    private func confirmDelete() {
        settings.showNotice(Notice(
            icon: "person.crop.circle.badge.xmark",
            tone: .danger,
            title: String(localized: "Delete account?"),
            message: String(localized: "This is permanent. Your cloud account, events, drinks, and profile will be erased."),
            actions: [
                // The notice is gone before this runs, so the Google re-authentication
                // sheet has a clear screen to open onto.
                NoticeAction(String(localized: "Delete forever"), kind: .destructive) {
                    Task { await performDeleteAccount() }
                },
                NoticeAction(String(localized: "Cancel"), kind: .quiet)
            ]
        ))
    }

    private func askForPassword() {
        settings.showNotice(Notice(
            icon: "lock.fill",
            tone: .danger,
            title: String(localized: "Confirm your password"),
            message: String(localized: "For your security, enter your password to delete your account."),
            field: NoticeField(placeholder: String(localized: "Password")),
            actions: [
                NoticeAction(String(localized: "Delete forever"), kind: .destructive, input: { password in
                    Task { await performDeleteAccount(password: password) }
                }),
                NoticeAction(String(localized: "Cancel"), kind: .quiet)
            ]
        ))
    }

    private func performDeleteAccount(password: String? = nil) async {
        deletingAccount = true
        deleteError = nil
        defer { deletingAccount = false }
        switch await session.deleteAccount(password: password) {
        case .deleted:
            session.shouldShowAuth = true
        case .cancelled:
            break
        case .needsPassword:
            // Email/password accounts have to prove it's them before the backend will
            // accept the delete. The notice owns the field, and a fresh one starts empty.
            askForPassword()
        case .failed(let message):
            deleteError = message
            // A notice too: a delete that failed part-way can have taken the social
            // profile, and on Social this page goes with it once the call returns.
            settings.showFailure(String(localized: "Couldn't delete your account"), message: message)
        }
    }
}
