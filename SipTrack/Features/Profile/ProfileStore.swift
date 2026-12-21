import Observation
import SwiftUI

/// Where the profile is kept on this phone.
@MainActor
protocol ProfileStorage: AnyObject {
    func loadUserProfile() -> UserProfile
    func saveUserProfile(_ profile: UserProfile)
}

extension DataStore: ProfileStorage {}

/// The person's profile: body, country and limit, Settings' toggles, favourite drinks, the
/// country detection prompt, and the account's copy coming down. Moved out of `AppState`,
/// which still forwards `userProfile` for the screens that read it there.
@MainActor
@Observable
final class ProfileStore {
    /// Set through `update` or `updateSetting`, which save it. Assigned directly only by
    /// code that saves itself or must not save (a sign-out's reset).
    var userProfile = UserProfile()

    /// What a saved change sets off beyond this phone's file: the haptics switch, the push
    /// to the account and the water reminder. `explicitShareStats`: only the stats switch
    /// passes true, so its "on" reaches the account. Connected by `AppState`.
    @ObservationIgnored var onSave: (_ profile: UserProfile, _ explicitShareStats: Bool) -> Void = { _, _ in }
    /// After "Show my stats to friends" is saved: on publishes the stats friends read, off
    /// deletes them. Connected by `AppState`, which publishes them.
    @ObservationIgnored var onShareStatsChanged: (_ on: Bool) -> Void = { _ in }
    /// After the AI reports switch is saved: on generates the reports due, off cancels the
    /// morning notifications. Connected by `AppState`.
    @ObservationIgnored var onAIReportsChanged: (_ on: Bool) -> Void = { _ in }

    @ObservationIgnored private let storage: any ProfileStorage
    /// The country the phone's region says, for a profile that has none yet.
    @ObservationIgnored private let localeCountry: () -> LegalBACLimit?

    init(storage: any ProfileStorage,
         localeCountry: @escaping () -> LegalBACLimit? = { LegalBACLimits.detectFromLocale() }) {
        self.storage = storage
        self.localeCountry = localeCountry
    }

    // MARK: - Loading and saving

    /// Reads the profile from the phone. The first launch, before anyone chose a country,
    /// takes the phone's region and its limit.
    func load() {
        userProfile = storage.loadUserProfile()
        if userProfile.countryCode == nil, let detected = localeCountry() {
            userProfile.countryCode = detected.countryCode
            userProfile.bacLimit = detected.limit(for: userProfile.driverType)
            storage.saveUserProfile(userProfile)
        }
    }

    func update(_ profile: UserProfile, explicitShareStats: Bool = false) {
        userProfile = profile
        storage.saveUserProfile(profile)
        // Told after the write, not before it: a push re-reads the profile from disk, so
        // one made before the write could send the old value.
        onSave(profile, explicitShareStats)
    }

    /// Back to the defaults, unsaved: a sign-out wipes the file with the rest of the
    /// account's data.
    func reset() {
        userProfile = UserProfile()
    }

    // MARK: - Settings' toggles

    /// One Settings change, saved at once. Keeps `bacLimit` on the country's limit, as the
    /// old Save Changes did, so code that reads it directly stays right.
    func updateSetting(_ change: (inout UserProfile) -> Void) {
        var profile = userProfile
        change(&profile)
        if let country = LegalBACLimits.find(profile.countryCode) {
            profile.bacLimit = country.limit(for: profile.driverType)
        }
        update(profile)
    }

    /// A control bound to one profile setting, saved through `updateSetting` as it changes.
    func binding<Value>(_ keyPath: WritableKeyPath<UserProfile, Value>) -> Binding<Value> {
        Binding(
            get: { self.userProfile[keyPath: keyPath] },
            set: { value in self.updateSetting { $0[keyPath: keyPath] = value } }
        )
    }

    /// Off hides everything about calories (Settings).
    var showsCalories: Bool { userProfile.showCalories }

    /// A report's text as it is shown: without its calories once they are turned off.
    func shownReport(_ text: String) -> String {
        showsCalories ? text : CalorieText.removed(from: text)
    }

    /// "Show my stats to friends", saved to the profile, which pushes it to the account so a
    /// reinstall or another phone follows it. Signed out there are no stats to share, so
    /// nothing changes.
    func setShareStatsWithFriends(_ on: Bool, signedIn: Bool) {
        guard signedIn, on != userProfile.shareStatsWithFriends else { return }
        var profile = userProfile
        profile.shareStatsWithFriends = on
        // The one save allowed to send share_stats_with_friends: true (`pushProfile` leaves
        // an "on" out otherwise, so a stale one can't overwrite the account's off).
        update(profile, explicitShareStats: true)
        onShareStatsChanged(on)
    }

    /// The whole profile, not `updateSetting`: the limit is left as it is.
    func setAIReportsEnabled(_ enabled: Bool) {
        guard userProfile.aiReportsEnabled != enabled else { return }
        var profile = userProfile
        profile.aiReportsEnabled = enabled
        update(profile)
        onAIReportsChanged(enabled)
    }

    func isFavorite(_ drinkId: String) -> Bool {
        userProfile.favoriteDrinkIds.contains(drinkId)
    }

    func toggleFavorite(id: String) {
        var profile = userProfile
        if profile.favoriteDrinkIds.contains(id) {
            profile.favoriteDrinkIds.removeAll { $0 == id }
        } else {
            profile.favoriteDrinkIds.append(id)
        }
        update(profile)
    }

    // MARK: - Country detection
    //
    // Detection runs on every cold start (post-onboarding). The location is taken once,
    // reverse-geocoded, then discarded. The sheet only surfaces when the detected country
    // differs from BOTH the stored country and the last country the user explicitly
    // dismissed, so travellers get prompted each time they cross a border, but repeat
    // sessions in the same place don't nag.

    func shouldAttemptCountryDetection(signedIn: Bool) -> Bool {
        userProfile.onboardingComplete && signedIn && !userProfile.countryDetectionDisabled
    }

    /// Whether to present the sheet for this detection result: not for the country
    /// already stored, nor for the one last dismissed.
    func shouldPromptForDetectedCountry(_ code: String) -> Bool {
        let p = userProfile
        if p.countryDetectionDisabled { return false }
        if code == p.countryCode { return false }
        if let dismissed = p.countryDetectionLastDismissedCode, code == dismissed { return false }
        return true
    }

    func applyDetectedCountry(_ country: LegalBACLimit) {
        var p = userProfile
        p.countryCode = country.countryCode
        p.bacLimit = country.limit(for: p.driverType)
        p.countryDetectionLastDismissedCode = nil
        update(p)
    }

    /// "Keep mine" / "Got it": this country is not asked about again; a different one is.
    func dismissDetectedCountry(_ code: String) {
        var p = userProfile
        p.countryDetectionLastDismissedCode = code
        update(p)
    }

    func disableCountryDetection() {
        var p = userProfile
        p.countryDetectionDisabled = true
        update(p)
    }

    // MARK: - The account's copy

    /// The account's copy wins for every synced field, with three exceptions. Setup and the
    /// photo notice only ever go false → true, since a pull can race "Done" or "Got it"
    /// before the write reaches the account. And the settings that never leave the phone
    /// keep this phone's values (PR 183).
    func mergeAccountCopy(_ cloud: UserProfile) {
        var merged = cloud
        if userProfile.onboardingComplete { merged.onboardingComplete = true }
        if userProfile.photoPostsNoticeSeen { merged.photoPostsNoticeSeen = true }
        merged.keepPhoneOnlySettings(from: userProfile)
        update(merged)
    }
}
