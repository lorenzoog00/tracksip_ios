import Foundation

/// The composition root: the one place that builds the app's long-lived stores and connects
/// them to each other, and the only one that may reach a legacy singleton to do it. Built by
/// the app delegate right after Firebase is configured (the stores read
/// `FirebaseManager.shared`), and read by `SipTrackApp`.
final class AppContainer {
    static let shared = AppContainer()

    let appState: AppState
    let friends: FriendsStore
    let activity: ActivityStore

    private init() {
        // Normally a no-op: didFinishLaunching configured Firebase already. Kept so
        // nothing can reach the stores before Firebase exists.
        FirebaseSetup.configureIfNeeded()
        let state = AppState()
        let friendsStore = FriendsStore(appState: state)
        appState = state
        friends = friendsStore
        activity = ActivityStore(friends: friendsStore)
        WatchBridge.shared.appState = state
        PushRegistration.onOpen = { [weak state] route in
            guard let state else { return }
            switch route {
            case .friends:
                state.pendingOpenFriends = true
            case .friendRequest(let username):
                // RootView switches to Social (after a cold-launch sign-in restore), which
                // opens the bell's list on the request.
                state.pendingActivity = .requests(username: username)
            case .friendAccepted(let username, let itemId):
                // The same way to Social, which opens the new friend's profile.
                state.pendingActivity = .profile(username: username, itemId: itemId)
            case .add(let username):
                // The same add sheet a shared profile link opens.
                state.pendingFriendLink = username
            case .social:
                state.selectedTab = .social
            case .appStore:
                state.pendingAppStore = true
            case .thread(let owner, let startedAt, let photoId, let commentId, let itemId):
                // The same way to Social, which opens the photo with the comment marked. A
                // push names nobody: the photo's screen takes the owner's name from the night.
                state.pendingActivity = .photo(ActivityPhotoTarget(
                    key: NightKey(owner: owner, startedAt: startedAt, photoId: photoId),
                    ownerName: "",
                    commentId: commentId,
                    itemId: itemId
                ))
            }
        }
        // Lock-screen buttons. iOS runs these in a background launch and ends it
        // when the intent returns, so each one waits for the lock screen and the
        // push server to hear about the change first.
        LiveActivityActions.openCamera = { [weak state] eventId in
            state?.cameraRequest = CameraRequest(eventId: eventId)
        }
        // Not before the phone's first unlock after a restart: the night isn't read
        // yet, and the log would land in an empty list and be lost.
        LiveActivityActions.addDrink = { [weak state] eventId, drinkTypeId in
            guard let state, state.localDataReady else { return }
            let name = state.allDrinkTypes.first { $0.id == drinkTypeId }?.name ?? "Drink"
            LiveActivityManager.shared.alertOnNextUpdate("\(name) added")
            state.addDrink(eventId: eventId, drinkTypeId: drinkTypeId)
            await LiveActivityManager.shared.flush()
            await LiveActivityActions.showActionBriefly()
        }
        LiveActivityActions.addWater = { [weak state] eventId in
            guard let state, state.localDataReady else { return }
            LiveActivityManager.shared.alertOnNextUpdate("Water added")
            state.addWater(eventId: eventId)
            await LiveActivityManager.shared.flush()
            await LiveActivityActions.showActionBriefly()
        }
    }
}
