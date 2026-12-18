import AVFoundation
import Contacts
import CoreLocation
import Foundation
import Observation
import Photos
import UserNotifications

/// The phone's permissions Tracksip asks for, in the order the Permissions page lists them.
nonisolated enum DevicePermission: CaseIterable, Hashable, Sendable {
    case camera, photos, contacts, notifications, location
}

/// Where a permission stands, as iOS says it.
nonisolated enum PermissionStatus: Equatable, Sendable {
    /// Never asked: asking shows iOS's question.
    case notAsked
    case allowed
    /// Some photos or contacts, not all.
    case limited
    /// Refused, or not allowed on this phone. Only iPhone Settings can change it.
    case denied

    init(_ status: AVAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notAsked
        case .authorized: self = .allowed
        default: self = .denied
        }
    }

    init(_ status: PHAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notAsked
        case .authorized: self = .allowed
        case .limited: self = .limited
        default: self = .denied
        }
    }

    init(_ status: CNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notAsked
        case .authorized: self = .allowed
        case .limited: self = .limited
        default: self = .denied
        }
    }

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notAsked
        case .authorized, .provisional, .ephemeral: self = .allowed
        default: self = .denied
        }
    }

    init(_ status: CLAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notAsked
        case .authorizedWhenInUse, .authorizedAlways: self = .allowed
        default: self = .denied
        }
    }
}

/// Reads each permission from iOS, and asks for one that never was. Location is read and
/// asked through `LocationCountryDetector`, which owns the app's one location manager, so
/// the page passes it in.
@MainActor
@Observable
final class DevicePermissions {
    private(set) var statuses: [DevicePermission: PermissionStatus] = [:]

    /// Reads them all again: on opening the page, and on coming back from iPhone Settings.
    func refresh(location: CLAuthorizationStatus) async {
        let notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        statuses = [
            .camera: PermissionStatus(AVCaptureDevice.authorizationStatus(for: .video)),
            // Tracksip only adds photos to the library (`NSPhotoLibraryAddUsageDescription`).
            .photos: PermissionStatus(PHPhotoLibrary.authorizationStatus(for: .addOnly)),
            .contacts: PermissionStatus(CNContactStore.authorizationStatus(for: .contacts)),
            .notifications: PermissionStatus(notifications),
            .location: PermissionStatus(location),
        ]
    }

    /// Shows iOS's question for a permission never asked. Notifications and location go
    /// through the app's own askers, passed in, so they do what the rest of the app does
    /// once allowed.
    func ask(_ permission: DevicePermission, notifications: () async -> Bool, location: () -> Void) async {
        switch permission {
        case .camera:
            _ = await AVCaptureDevice.requestAccess(for: .video)
        case .photos:
            _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        case .contacts:
            _ = try? await CNContactStore().requestAccess(for: .contacts)
        case .notifications:
            _ = await notifications()
        case .location:
            location()
        }
    }
}
