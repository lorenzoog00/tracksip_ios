import SwiftUI

extension AppState {
    /// One Settings change, saved at once. Keeps `bacLimit` on the country's limit, as
    /// the old Save Changes did, so code that reads it directly stays right.
    func updateSetting(_ change: (inout UserProfile) -> Void) {
        var profile = userProfile
        change(&profile)
        if let country = LegalBACLimits.find(profile.countryCode) {
            profile.bacLimit = country.limit(for: profile.driverType)
        }
        updateUserProfile(profile)
    }

    /// A switch bound to one profile setting, saved as it flips.
    func settingBinding(_ keyPath: WritableKeyPath<UserProfile, Bool>) -> Binding<Bool> {
        Binding(
            get: { self.userProfile[keyPath: keyPath] },
            set: { value in self.updateSetting { $0[keyPath: keyPath] = value } }
        )
    }
}
