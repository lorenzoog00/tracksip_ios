import Foundation

extension UserProfile {
    /// Settings kept on this phone only: `FirebaseManager.profilePayload` has no field for
    /// them, so the account's copy that a pull brings down always carries their defaults.
    /// The merge keeps this phone's values instead, or every launch and return to the app
    /// would switch them back. The limit then follows the country, as `updateSetting` keeps it.
    mutating func keepPhoneOnlySettings(from phone: UserProfile) {
        hapticsEnabled = phone.hapticsEnabled
        showCalories = phone.showCalories
        driverType = phone.driverType
        bacLimit = phone.bacLimit
        notifications = phone.notifications
        waterSuggestions = phone.waterSuggestions
        waterReminderIntervalMinutes = phone.waterReminderIntervalMinutes
        liveActivityDrinkIds = phone.liveActivityDrinkIds
        if let country = LegalBACLimits.find(countryCode) {
            bacLimit = country.limit(for: driverType)
        }
    }
}
