import Foundation

extension UserProfile {
    /// Settings kept on this phone only: `FirebaseManager.profilePayload` has no field for
    /// them, so the account's copy that a pull brings down always carries their defaults.
    /// The merge keeps this phone's values instead, or every launch and return to the app
    /// would switch them back.
    ///
    /// A limit chosen by hand (the phone had no country, so the limit picker was showing)
    /// is kept as it is. One that came from the phone's country follows the account's
    /// country for this phone's driver type, as `updateSetting` keeps it.
    mutating func keepPhoneOnlySettings(from phone: UserProfile) {
        hapticsEnabled = phone.hapticsEnabled
        showCalories = phone.showCalories
        driverType = phone.driverType
        bacLimit = phone.bacLimit
        notifications = phone.notifications
        waterSuggestions = phone.waterSuggestions
        waterReminderIntervalMinutes = phone.waterReminderIntervalMinutes
        liveActivityDrinkIds = phone.liveActivityDrinkIds
        if LegalBACLimits.find(phone.countryCode) != nil, let country = LegalBACLimits.find(countryCode) {
            bacLimit = country.limit(for: driverType)
        }
    }
}
