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
            #expect(!PermissionCopy.purpose(permission).isEmpty)
        }
    }

    // MARK: - Notification numbers

    /// A fresh `AppState` with its saves kept off this simulator's files.
    private func withAppState(_ body: (AppState) throws -> Void) throws {
        let store = DataStore.shared
        let held = store.holdsWrites
        store.holdsWrites = true
        defer {
            store.holdsWrites = held
            // `updateUserProfile` hands the switch to Haptics; give it back the saved one.
            Haptics.shared.setEnabled(store.loadUserProfile().hapticsEnabled)
        }
        let state = AppState()
        try #require(state.localDataReady)
        try body(state)
    }

    @Test func leavingThePageSavesOnlyTheNumberThatMoved() throws {
        try withAppState { state in
            var profile = UserProfile()
            profile.notifications.drinksPerHour = 2
            profile.notifications.caloriesPerNight = 800
            profile.waterReminderIntervalMinutes = nil
            state.updateUserProfile(profile)

            let numbers = NotificationNumbers(settle: .seconds(60))
            numbers.load(from: state)
            #expect(numbers.waterInterval == 25)
            numbers.set(.drinksPerHour, to: 4)
            numbers.set(.waterInterval, to: 40)
            // Changed on the other tab meanwhile: not written back by this page.
            state.updateSetting { $0.notifications.caloriesPerNight = 900 }
            numbers.flush()

            #expect(state.userProfile.notifications.drinksPerHour == 4)
            #expect(state.userProfile.notifications.caloriesPerNight == 900)
            // Push reminders are off, so the interval is not kept.
            #expect(state.userProfile.waterReminderIntervalMinutes == nil)
        }
    }
}
