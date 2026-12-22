import Foundation
import SwiftUI
import Testing
@testable import siptrack

/// The profile as `ProfileStore` keeps it, on a fake file: saving and what a save sets off,
/// the first launch's country, Settings' toggles and the limit, the stats and AI reports
/// switches, favourites, the country detection prompt, and the account's copy coming down
/// (the fix of PR 183).
@MainActor
struct ProfileStoreTests {

    @MainActor
    final class FakeProfileFile: ProfileStorage {
        var stored = UserProfile()
        private(set) var saves = 0

        func loadUserProfile() -> UserProfile { stored }

        func saveUserProfile(_ profile: UserProfile) {
            stored = profile
            saves += 1
        }
    }

    /// `file` is optional because a default argument is evaluated off the main actor.
    private func store(_ file: FakeProfileFile? = nil,
                       locale: LegalBACLimit? = nil) -> ProfileStore {
        ProfileStore(storage: file ?? FakeProfileFile(), localeCountry: { locale })
    }

    private var us: LegalBACLimit { LegalBACLimits.find("US")! }
    private var mexico: LegalBACLimit { LegalBACLimits.find("MX")! }

    // MARK: - Loading and saving

    @Test func loadingReadsTheFile() {
        let file = FakeProfileFile()
        file.stored.weightKg = 81
        file.stored.countryCode = "US"
        let profile = store(file)
        profile.load()
        #expect(profile.userProfile.weightKg == 81)
        #expect(file.saves == 0)
    }

    @Test func theFirstLaunchTakesThePhonesCountry() {
        let file = FakeProfileFile()
        file.stored.countryCode = nil
        let profile = store(file, locale: mexico)
        profile.load()
        #expect(profile.userProfile.countryCode == "MX")
        #expect(profile.userProfile.bacLimit == mexico.limit(for: profile.userProfile.driverType))
        #expect(file.stored.countryCode == "MX")
    }

    @Test func aCountryAlreadyChosenIsNeverReplacedByThePhones() {
        let file = FakeProfileFile()
        file.stored.countryCode = "US"
        let profile = store(file, locale: mexico)
        profile.load()
        #expect(profile.userProfile.countryCode == "US")
        #expect(file.saves == 0)
    }

    @Test func anUpdateSavesAndTellsTheRestOfTheApp() {
        let file = FakeProfileFile()
        let profile = store(file)
        var told: [(UserProfile, Bool)] = []
        profile.onSave = { told.append(($0, $1)) }

        var changed = UserProfile()
        changed.weightKg = 64
        profile.update(changed)
        profile.update(changed, explicitShareStats: true)

        #expect(profile.userProfile.weightKg == 64)
        #expect(file.stored.weightKg == 64)
        #expect(file.saves == 2)
        #expect(told.map(\.1) == [false, true])
        #expect(told.first?.0.weightKg == 64)
    }

    /// A sign-out empties the profile on the phone: the file itself is wiped with the rest
    /// of the account's data, so nothing is saved here.
    @Test func resettingGoesBackToTheDefaultsWithoutSaving() {
        let file = FakeProfileFile()
        let profile = store(file)
        var changed = UserProfile()
        changed.weightKg = 64
        profile.update(changed)
        profile.reset()
        #expect(profile.userProfile.weightKg == UserProfile().weightKg)
        #expect(file.saves == 1)
    }

    // MARK: - Settings' toggles

    @Test func aSettingKeepsTheLimitOnTheCountrysForTheDriverType() {
        let profile = store()
        var start = UserProfile()
        start.countryCode = "US"
        start.driverType = .general
        profile.update(start)

        profile.updateSetting { $0.driverType = .novice }
        #expect(profile.userProfile.bacLimit == us.limit(for: .novice))
        profile.updateSetting { $0.bacLimit = 0.08 }
        #expect(profile.userProfile.bacLimit == us.limit(for: .novice))
    }

    @Test func withoutACountryTheLimitIsTheOneChosen() {
        let profile = store()
        var start = UserProfile()
        start.countryCode = nil
        profile.update(start)
        profile.updateSetting { $0.bacLimit = 0.05 }
        #expect(profile.userProfile.bacLimit == 0.05)
    }

    @Test func aBoundSwitchSavesThroughUpdateSetting() {
        let file = FakeProfileFile()
        let profile = store(file)
        var start = UserProfile()
        start.countryCode = "US"
        start.driverType = .novice
        start.bacLimit = 0.08 // out of step with the country, as old code could leave it
        start.incognitoByDefault = false
        profile.update(start)

        let incognito = profile.binding(\.incognitoByDefault)
        incognito.wrappedValue = true
        #expect(file.stored.incognitoByDefault)
        #expect(incognito.wrappedValue)
        #expect(profile.userProfile.bacLimit == us.limit(for: .novice))
    }

    @Test func caloriesShowAsTheSwitchSays() {
        let profile = store()
        profile.updateSetting { $0.showCalories = false }
        #expect(!profile.showsCalories)
        profile.updateSetting { $0.showCalories = true }
        #expect(profile.showsCalories)
    }

    /// The stats switch is the one save that sends its "on" to the account, and the app is
    /// told after the save so it can publish or delete the stats.
    @Test func theStatsSwitchSavesExplicitlyThenTellsTheApp() {
        let file = FakeProfileFile()
        let profile = store(file)
        var saves: [Bool] = []
        var told: [Bool] = []
        profile.onSave = { _, explicit in saves.append(explicit) }
        profile.onShareStatsChanged = { told.append($0) }

        profile.setShareStatsWithFriends(false, signedIn: true)
        #expect(file.stored.shareStatsWithFriends == false)
        profile.setShareStatsWithFriends(false, signedIn: true)
        profile.setShareStatsWithFriends(true, signedIn: true)

        #expect(saves == [true, true])
        #expect(told == [false, true])
    }

    @Test func signedOutTheStatsSwitchChangesNothing() {
        let file = FakeProfileFile()
        let profile = store(file)
        var told: [Bool] = []
        profile.onShareStatsChanged = { told.append($0) }
        profile.setShareStatsWithFriends(false, signedIn: false)
        #expect(profile.userProfile.shareStatsWithFriends)
        #expect(file.saves == 0)
        #expect(told.isEmpty)
    }

    @Test func theAIReportsSwitchSavesThenTellsTheAppOnlyWhenItChanges() {
        let file = FakeProfileFile()
        let profile = store(file)
        var told: [Bool] = []
        profile.onAIReportsChanged = { told.append($0) }

        profile.setAIReportsEnabled(true)
        profile.setAIReportsEnabled(true)
        profile.setAIReportsEnabled(false)

        #expect(file.stored.aiReportsEnabled == false)
        #expect(file.saves == 2)
        #expect(told == [true, false])
    }

    @Test func aFavouriteTogglesAndIsSaved() {
        let file = FakeProfileFile()
        let profile = store(file)
        profile.toggleFavorite(id: "beer")
        #expect(profile.isFavorite("beer"))
        #expect(file.stored.favoriteDrinkIds == ["beer"])
        profile.toggleFavorite(id: "beer")
        #expect(!profile.isFavorite("beer"))
        #expect(file.stored.favoriteDrinkIds.isEmpty)
    }

    // MARK: - Country detection

    @Test func countryDetectionRunsOnlyForASetUpSignedInAccountThatAllowsIt() {
        let profile = store()
        var p = UserProfile()
        p.onboardingComplete = true
        profile.update(p)
        #expect(profile.shouldAttemptCountryDetection(signedIn: true))
        #expect(!profile.shouldAttemptCountryDetection(signedIn: false))
        profile.disableCountryDetection()
        #expect(!profile.shouldAttemptCountryDetection(signedIn: true))

        let fresh = store()
        fresh.update(UserProfile())
        #expect(!fresh.shouldAttemptCountryDetection(signedIn: true))
    }

    @Test func theCountryPromptSkipsTheCountryWeHaveAndTheOneDismissed() {
        let profile = store()
        var p = UserProfile()
        p.countryCode = "US"
        profile.update(p)
        #expect(!profile.shouldPromptForDetectedCountry("US"))
        #expect(profile.shouldPromptForDetectedCountry("MX"))

        profile.dismissDetectedCountry("MX")
        #expect(!profile.shouldPromptForDetectedCountry("MX"))
        #expect(profile.shouldPromptForDetectedCountry("DE"))

        profile.applyDetectedCountry(mexico)
        #expect(profile.userProfile.countryCode == "MX")
        #expect(profile.userProfile.bacLimit == mexico.limit(for: profile.userProfile.driverType))
        #expect(profile.userProfile.countryDetectionLastDismissedCode == nil)

        profile.disableCountryDetection()
        #expect(!profile.shouldPromptForDetectedCountry("DE"))
    }

    // MARK: - The account's copy coming down

    /// PR 183: these settings never leave the phone, so the account's copy carries their
    /// defaults. Downloading the profile keeps this phone's values.
    @Test func phoneOnlySettingsSurviveAProfileDownload() {
        let profile = store()
        var local = UserProfile()
        local.countryCode = nil
        local.driverType = .commercial
        local.bacLimit = 0.02
        local.hapticsEnabled = false
        local.showCalories = false
        local.notifications.bacApproachWarning = false
        local.notifications.drinksPerHour = 4
        local.waterSuggestions = false
        local.waterReminderIntervalMinutes = 45
        local.liveActivityDrinkIds = ["vodka", "gin"]
        profile.update(local)
        profile.accountHas(edit: profile.edits)

        profile.mergeAccountCopy(UserProfile())

        let merged = profile.userProfile
        #expect(merged.driverType == .commercial)
        #expect(merged.bacLimit == 0.02)
        #expect(merged.hapticsEnabled == false)
        #expect(merged.showCalories == false)
        #expect(merged.notifications.bacApproachWarning == false)
        #expect(merged.notifications.drinksPerHour == 4)
        #expect(merged.waterSuggestions == false)
        #expect(merged.waterReminderIntervalMinutes == 45)
        #expect(merged.liveActivityDrinkIds == ["vodka", "gin"])
    }

    @Test func theAccountsCopyWinsForSyncedFields() {
        let profile = store()
        var local = UserProfile()
        local.weightKg = 80
        local.favoriteDrinkIds = ["tequila"]
        profile.update(local)
        profile.accountHas(edit: profile.edits)

        var cloud = UserProfile()
        cloud.weightKg = 62
        cloud.favoriteDrinkIds = ["beer"]
        profile.mergeAccountCopy(cloud)

        #expect(profile.userProfile.weightKg == 62)
        #expect(profile.userProfile.favoriteDrinkIds == ["beer"])
    }

    @Test func theAccountsCopyNeverUndoesSetupOrTheNoticeSeen() {
        let profile = store()
        var local = UserProfile()
        local.onboardingComplete = true
        local.photoPostsNoticeSeen = true
        profile.update(local)
        profile.accountHas(edit: profile.edits)

        profile.mergeAccountCopy(UserProfile())
        #expect(profile.userProfile.onboardingComplete)
        #expect(profile.userProfile.photoPostsNoticeSeen)
    }

    @Test func aDownloadIsSavedButNotSentBack() {
        let file = FakeProfileFile()
        let profile = store(file)
        var told = 0
        profile.onSave = { _, _ in told += 1 }
        var cloud = UserProfile()
        cloud.weightKg = 70
        profile.mergeAccountCopy(cloud)
        #expect(file.stored.weightKg == 70)
        #expect(told == 0)
    }

    /// The weight changed here but its write has not reached the account: a pull, which may
    /// hold the account's older copy, keeps it. Once the account has it, the account wins again.
    @Test func anEditTheAccountLacksIsNotUndoneByAPull() {
        let file = FakeProfileFile()
        let profile = store(file)
        var mine = UserProfile()
        mine.weightKg = 75
        profile.update(mine)
        let edit = profile.edits
        var older = UserProfile()
        older.weightKg = 60

        profile.mergeAccountCopy(older)
        #expect(profile.userProfile.weightKg == 75)
        #expect(file.stored.accountLacksEdits)        // survives a relaunch

        profile.accountHas(edit: edit)
        #expect(!profile.userProfile.accountLacksEdits)
        profile.mergeAccountCopy(older)
        #expect(profile.userProfile.weightKg == 60)
    }

    /// Two quick edits: the account confirming the first does not clear the mark the second set.
    @Test func onlyTheLatestEditClearsTheMark() {
        let profile = store()
        profile.edit { $0.weightKg = 70 }
        let first = profile.edits
        profile.edit { $0.weightKg = 72 }
        profile.accountHas(edit: first)
        #expect(profile.userProfile.accountLacksEdits)
    }

    /// An account that only holds an age (before `birth_year`) does not move this phone's
    /// birth year a year each year; the exact one is sent up.
    @Test func aBirthYearKnownOnlyAsAnAgeKeepsThisPhones() {
        let profile = store()
        profile.edit { $0.birthYear = 1990 }
        profile.accountHas(edit: profile.edits)
        var told = 0
        profile.onSave = { _, _ in told += 1 }
        var cloud = UserProfile()
        cloud.birthYear = 1991                        // 36 in 2026, read back in 2027

        profile.mergeAccountCopy(cloud, exactBirthYear: false)
        #expect(profile.userProfile.birthYear == 1990)
        #expect(told == 1)

        profile.accountHas(edit: profile.edits)
        cloud.birthYear = 1988                        // set exactly on another phone
        profile.mergeAccountCopy(cloud)
        #expect(profile.userProfile.birthYear == 1988)
    }
}
