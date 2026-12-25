import AVFoundation
import Contacts
import CoreLocation
import Foundation
import Photos
import Testing
import UserNotifications
@testable import siptrack

/// What the rebuilt Settings pages decide on their own: the Lock Screen's drinks, how each
/// permission's status reads, and the numbers on Notifications saving only what moved.
@MainActor
struct SettingsLogicTests {

    // MARK: - Lock Screen drinks

    @Test func aTapAddsADrinkAtTheEndWhileThereIsRoom() {
        #expect(LockScreenDrinks.toggled("beer", in: []) == ["beer"])
        #expect(LockScreenDrinks.toggled("gin", in: ["beer", "vodka"]) == ["beer", "vodka", "gin"])
        #expect(LockScreenDrinks.toggled("rum", in: ["beer", "vodka", "gin"]) == ["beer", "vodka", "gin"])
    }

    @Test func aTapOnAChosenDrinkTakesItOutAndKeepsTheOrder() {
        #expect(LockScreenDrinks.toggled("vodka", in: ["beer", "vodka", "gin"]) == ["beer", "gin"])
    }

    // MARK: - Permissions

    @Test func everyPermissionReadsAsNotAskedAllowedLimitedOrDenied() {
        #expect(PermissionStatus(AVAuthorizationStatus.notDetermined) == .notAsked)
        #expect(PermissionStatus(AVAuthorizationStatus.authorized) == .allowed)
        #expect(PermissionStatus(AVAuthorizationStatus.restricted) == .denied)
        #expect(PermissionStatus(PHAuthorizationStatus.limited) == .limited)
        #expect(PermissionStatus(PHAuthorizationStatus.denied) == .denied)
        #expect(PermissionStatus(CNAuthorizationStatus.limited) == .limited)
        #expect(PermissionStatus(CNAuthorizationStatus.authorized) == .allowed)
        #expect(PermissionStatus(UNAuthorizationStatus.provisional) == .allowed)
        #expect(PermissionStatus(UNAuthorizationStatus.denied) == .denied)
        #expect(PermissionStatus(CLAuthorizationStatus.authorizedWhenInUse) == .allowed)
        #expect(PermissionStatus(CLAuthorizationStatus.notDetermined) == .notAsked)
    }

    @Test func thePermissionsPageListsTheFiveTheAppAsksFor() {
        #expect(DevicePermission.allCases == [.camera, .photos, .contacts, .notifications, .location])
        for permission in DevicePermission.allCases {
            #expect(!PermissionCopy.row(permission).purpose.isEmpty)
        }
    }

    // MARK: - Account and Your body

    @Test func aNameIsCutAtThirtyScalarsOnWholeCharacters() {
        #expect(DisplayNameRules.capped("Regina") == "Regina")
        #expect(DisplayNameRules.capped(String(repeating: "a", count: 31)) == String(repeating: "a", count: 30))
        // A family emoji is seven scalars: 28 letters leave room for none of it.
        let family = "👨‍👩‍👧‍👦"
        #expect(DisplayNameRules.capped(String(repeating: "a", count: 28) + family) == String(repeating: "a", count: 28))
        #expect(DisplayNameRules.capped(String(repeating: "a", count: 23) + family).unicodeScalars.count == 30)
    }

    @Test func aRefusedBodyNumberSaysTheRangeItTakes() {
        #expect(BodyFieldRules.refusal(.weight, currentYear: 2026) == "Weight must be between 30 and 300 kg.")
        #expect(BodyFieldRules.refusal(.height, currentYear: 2026) == "Height must be between 100 and 250 cm.")
        #expect(BodyFieldRules.refusal(.birthYear, currentYear: 2026) == "Birth year must be between 1901 and 2025.")
        #expect(BodyFieldRules.wholeText(72.6) == "72")
    }

    // MARK: - Push reminders

    /// Asked and refused, the interval never shows; asked and granted, it shows with the save.
    @Test func theIntervalShowsOnlyOnceRemindersAreSaved() {
        let asking = PushReminderRows(isSaved: false, isAsking: true)
        #expect(asking.switchIsOn)
        #expect(!asking.showsInterval)

        let refused = PushReminderRows(isSaved: false, isAsking: false)
        #expect(!refused.switchIsOn)
        #expect(!refused.showsInterval)

        let granted = PushReminderRows(isSaved: true, isAsking: false)
        #expect(granted.switchIsOn)
        #expect(granted.showsInterval)
    }

    // MARK: - Notification numbers

    /// A fresh `AppLifecycle` over a folder of its own (`TestApp`).
    private func withAppState(_ body: (AppLifecycle) throws -> Void) throws {
        // `updateUserProfile` hands the switch to Haptics; give it back the saved one.
        defer { Haptics.shared.setEnabled(DataStore.shared.loadUserProfile().hapticsEnabled) }
        let state = TestApp().state
        try #require(state.localDataReady)
        try body(state)
    }

    @Test func leavingThePageSavesOnlyTheNumberThatMoved() throws {
        try withAppState { state in
            var profile = UserProfile()
            profile.notifications.drinksPerHour = 2
            profile.notifications.caloriesPerNight = 800
            profile.waterReminderIntervalMinutes = nil
            state.profileStore.update(profile)

            let numbers = NotificationNumbers(settle: .seconds(60))
            numbers.load(from: state.profileStore)
            #expect(numbers.waterInterval == 25)
            numbers.set(.drinksPerHour, to: 4)
            numbers.set(.waterInterval, to: 40)
            // Changed on the other tab meanwhile: not written back by this page.
            state.profileStore.updateSetting { $0.notifications.caloriesPerNight = 900 }
            numbers.flush()

            #expect(state.profileStore.userProfile.notifications.drinksPerHour == 4)
            #expect(state.profileStore.userProfile.notifications.caloriesPerNight == 900)
            // Push reminders are off, so the interval is not kept.
            #expect(state.profileStore.userProfile.waterReminderIntervalMinutes == nil)
        }
    }
}
