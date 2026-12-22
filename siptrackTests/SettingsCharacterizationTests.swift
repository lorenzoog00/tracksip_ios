import Testing
import Foundation
import SwiftUI
@testable import siptrack

/// Pins what Settings and the account do today, before phase 3 reorganizes them: how the
/// account's copy of the profile is merged when it comes down, how `updateSetting` keeps
/// the drink-drive limit on the country's, what closing the guided sign-up leaves behind,
/// and the order of the delete-account steps.
///
/// Each test runs over a folder of its own (`TestApp`).
@MainActor
struct SettingsCharacterizationTests {

    // MARK: - Helpers

    /// A fresh `AppLifecycle` with no night running, its saves kept off this simulator's files.
    private func withAppState(_ body: (AppLifecycle) throws -> Void) throws {
        // `updateUserProfile` hands the switch to Haptics; give it back the saved one.
        defer { Haptics.shared.setEnabled(DataStore.shared.loadUserProfile().hapticsEnabled) }
        let state = TestApp().state
        try #require(state.localDataReady)
        state.nightStore.events = []
        try body(state)
    }

    /// A pull that brought down only the account's profile, the way `pullUserData` reads
    /// it: a blank `UserProfile` with the synced fields filled in.
    private func pull(_ cloud: UserProfile) -> FirebaseManager.PulledData {
        FirebaseManager.PulledData(events: [], entries: [], drinkTypes: [], challenges: [],
                                   profile: cloud, coachReports: [])
    }

    // MARK: - The account's copy coming down

    @Test func theAccountsCopyWinsForEverySyncedField() throws {
        try withAppState { state in
            var local = UserProfile()
            local.sex = .female
            local.weightKg = 80
            local.heightCm = 170
            local.birthYear = 1990
            local.countryCode = "DE"
            local.favoriteDrinkIds = ["tequila"]
            local.aiReportsEnabled = false
            local.incognitoByDefault = false
            local.showBACOnPhotos = true
            state.profileStore.update(local)
            state.profileStore.accountHas(edit: state.profileStore.edits)   // the account has it

            var cloud = UserProfile()
            cloud.sex = .male
            cloud.weightKg = 62
            cloud.heightCm = 181
            cloud.birthYear = 1999
            cloud.countryCode = "MX"
            cloud.favoriteDrinkIds = ["beer", "red-wine"]
            cloud.aiReportsEnabled = true
            cloud.incognitoByDefault = true
            cloud.showBACOnPhotos = false
            state.cloudSync.apply(pull(cloud))

            let merged = state.profileStore.userProfile
            #expect(merged.sex == .male)
            #expect(merged.weightKg == 62)
            #expect(merged.heightCm == 181)
            #expect(merged.birthYear == 1999)
            #expect(merged.countryCode == "MX")
            #expect(merged.favoriteDrinkIds == ["beer", "red-wine"])
            #expect(merged.aiReportsEnabled == true)
            #expect(merged.incognitoByDefault == true)
            #expect(merged.showBACOnPhotos == false)
        }
    }

    @Test func theMergeKeepsWhatOnlyThisPhoneKnows() throws {
        try withAppState { state in
            var local = UserProfile()
            local.onboardingComplete = true
            local.photoPostsNoticeSeen = true
            local.hapticsEnabled = false
            local.showCalories = false
            state.profileStore.update(local)
            state.profileStore.accountHas(edit: state.profileStore.edits)   // the account has it

            // The account's copy always carries the defaults for these.
            state.cloudSync.apply(pull(UserProfile()))

            let merged = state.profileStore.userProfile
            #expect(merged.onboardingComplete == true)
            #expect(merged.photoPostsNoticeSeen == true)
            #expect(merged.hapticsEnabled == false)
            #expect(merged.showCalories == false)
        }
    }

    @Test func theAccountCanFinishSetupButNeverUndoIt() throws {
        try withAppState { state in
            state.profileStore.update(UserProfile())
            state.profileStore.accountHas(edit: state.profileStore.edits)   // the account has it
            var cloud = UserProfile()
            cloud.onboardingComplete = true
            cloud.photoPostsNoticeSeen = true
            state.cloudSync.apply(pull(cloud))
            #expect(state.profileStore.userProfile.onboardingComplete == true)
            #expect(state.profileStore.userProfile.photoPostsNoticeSeen == true)
        }
    }

    /// Finding 1 of the phase 3 design: these settings are never uploaded, so the account's
    /// copy carries their defaults. Every pull (each launch and foreground) used to put
    /// them back; the merge now keeps this phone's values.
    @Test func phoneOnlySettingsSurviveTheAccountsCopy() throws {
        try withAppState { state in
            var local = UserProfile()
            local.countryCode = nil
            local.driverType = .commercial
            local.bacLimit = 0.02
            local.notifications.bacApproachWarning = false
            local.notifications.stageChangeWarning = false
            local.notifications.drinksPerHour = 4
            local.waterSuggestions = false
            local.waterReminderIntervalMinutes = 45
            local.liveActivityDrinkIds = ["vodka", "gin"]
            state.profileStore.update(local)

            state.cloudSync.apply(pull(UserProfile()))

            let merged = state.profileStore.userProfile
            #expect(merged.driverType == .commercial)
            #expect(merged.bacLimit == 0.02)
            #expect(merged.notifications.bacApproachWarning == false)
            #expect(merged.notifications.stageChangeWarning == false)
            #expect(merged.notifications.drinksPerHour == 4)
            #expect(merged.waterSuggestions == false)
            #expect(merged.waterReminderIntervalMinutes == 45)
            #expect(merged.liveActivityDrinkIds == ["vodka", "gin"])
        }
    }

    /// A limit that came from this phone's country follows the account's country, for this
    /// phone's driver type.
    @Test func aCountryLimitFollowsTheAccountsCountryForThisPhonesDriverType() throws {
        try withAppState { state in
            var local = UserProfile()
            local.countryCode = "DE"
            local.driverType = .commercial
            local.bacLimit = 0.00
            state.profileStore.update(local)
            state.profileStore.accountHas(edit: state.profileStore.edits)   // the account has it

            var cloud = UserProfile()
            cloud.countryCode = "US"
            state.cloudSync.apply(pull(cloud))

            #expect(state.profileStore.userProfile.driverType == .commercial)
            #expect(state.profileStore.userProfile.bacLimit == 0.04)
        }
    }

    /// A limit chosen by hand is never overwritten, even when the account's copy brings a country.
    @Test func aLimitChosenByHandIsNeverOverwritten() throws {
        try withAppState { state in
            var local = UserProfile()
            local.countryCode = nil
            local.driverType = .novice
            local.bacLimit = 0.05
            state.profileStore.update(local)

            var cloud = UserProfile()
            cloud.countryCode = "US"
            state.cloudSync.apply(pull(cloud))

            #expect(state.profileStore.userProfile.driverType == .novice)
            #expect(state.profileStore.userProfile.bacLimit == 0.05)
        }
    }

    // MARK: - updateSetting and the limit

    @Test func aSettingKeepsTheLimitOnTheCountrysForTheDriverType() throws {
        try withAppState { state in
            var profile = UserProfile()
            profile.countryCode = "US"
            profile.driverType = .general
            state.profileStore.update(profile)

            state.profileStore.updateSetting { $0.driverType = .novice }
            #expect(state.profileStore.userProfile.bacLimit == 0.02)
            state.profileStore.updateSetting { $0.driverType = .commercial }
            #expect(state.profileStore.userProfile.bacLimit == 0.04)
            state.profileStore.updateSetting { $0.countryCode = "DE" }
            #expect(state.profileStore.userProfile.bacLimit == 0.00)
            // With a country set, a limit typed in by hand gives way to the country's.
            state.profileStore.updateSetting { $0.bacLimit = 0.08 }
            #expect(state.profileStore.userProfile.bacLimit == 0.00)
        }
    }

    @Test func withoutACountryTheLimitIsTheOneChosen() throws {
        try withAppState { state in
            var profile = UserProfile()
            profile.countryCode = nil
            state.profileStore.update(profile)

            state.profileStore.updateSetting { $0.bacLimit = 0.05 }
            #expect(state.profileStore.userProfile.bacLimit == 0.05)
            state.profileStore.updateSetting { $0.driverType = .novice }
            #expect(state.profileStore.userProfile.bacLimit == 0.05)
            state.profileStore.updateSetting { $0.countryCode = nil }
            #expect(state.profileStore.userProfile.bacLimit == 0.05)
        }
    }

    @Test func aSwitchSavesAsItFlipsThroughUpdateSetting() throws {
        try withAppState { state in
            var profile = UserProfile()
            profile.countryCode = "US"
            profile.driverType = .novice
            profile.bacLimit = 0.08 // out of step with the country, as old code could leave it
            profile.incognitoByDefault = false
            state.profileStore.update(profile)

            let incognito = state.profileStore.binding(\.incognitoByDefault)
            #expect(incognito.wrappedValue == false)
            incognito.wrappedValue = true
            #expect(state.profileStore.userProfile.incognitoByDefault == true)
            #expect(incognito.wrappedValue == true)
            // The flip went through updateSetting, which put the limit back on the country's.
            #expect(state.profileStore.userProfile.bacLimit == 0.02)
        }
    }

    // MARK: - Closing the guided sign-up

    /// What `OnboardingView.finish()` saves, and what a pull that raced it does: nothing.
    /// The answers have not reached the account, so its older copy does not replace them.
    @Test func closingTheGuidedSignUpLeavesTheAccountSetUp() throws {
        try withAppState { state in
            state.profileStore.update(UserProfile())

            let acceptedAt = Date(timeIntervalSince1970: 1_800_000_000)
            var finished = state.profileStore.userProfile
            finished.sex = .female
            finished.weightKg = 58
            finished.disclaimerAcceptedAt = acceptedAt
            finished.aiReportsEnabled = true
            finished.onboardingComplete = true
            state.profileStore.update(finished)

            #expect(screen(state) == .tabs)

            // The account's copy, read before the close reached it.
            state.cloudSync.apply(pull(UserProfile()))

            #expect(state.profileStore.userProfile.onboardingComplete == true)
            #expect(screen(state) == .tabs)
            #expect(state.profileStore.userProfile.weightKg == 58)
            #expect(state.profileStore.userProfile.sex == .female)
            #expect(state.profileStore.userProfile.disclaimerAcceptedAt == acceptedAt)
            #expect(state.profileStore.userProfile.aiReportsEnabled == true)
        }
    }

    private func screen(_ state: AppLifecycle) -> RootScreen {
        RootScreen.pick(localDataReady: state.localDataReady, sessionKnown: true, signedIn: true,
                        welcomeDismissed: true, onboardingComplete: state.profileStore.userProfile.onboardingComplete,
                        restoringProfile: false)
    }

    // MARK: - Deleting the account

    /// The steps of `FirebaseManager.deleteAccount`, in the order they run today. Read
    /// from the source, since each one is a call to Firebase or Apple: the password check,
    /// re-authenticating, a fresh token, revoking Apple, the server, clearing this phone's
    /// account data, signing out.
    @Test func deletingTheAccountRunsItsStepsInOrder() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(contentsOf: repository.appendingPathComponent("Firebase/FirebaseManager.swift"),
                                encoding: .utf8)
        let start = try #require(source.range(of: "func deleteAccount(password: String? = nil)"))
        let end = try #require(source.range(of: "private func reauthenticate(", range: start.upperBound..<source.endIndex))
        let body = source[start.upperBound..<end.lowerBound]

        let steps = [
            "requiresPasswordReauth(",
            "reauthenticate(user: user, password: password)",
            "getIDToken(forcingRefresh: true)",
            "revokeToken(withAuthorizationCode:",
            "callFunction(\"deleteAccount\"",
            "ContactMatchCache.clear(uid:",
            "Invite.clear(uid:",
            "PhonePrompt.clear(uid:",
            "deleteNightMedia()",
            "signOut(unregisterPush: false)",
        ]
        var previous: Substring.Index?
        for step in steps {
            let found = try #require(body.range(of: step), "\(step) is no longer in deleteAccount")
            if let previous {
                #expect(found.lowerBound > previous, "\(step) moved out of order")
            }
            #expect(body.range(of: step, range: found.upperBound..<body.endIndex) == nil, "\(step) runs twice")
            previous = found.lowerBound
        }
    }
}
