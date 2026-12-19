import SwiftUI
import UIKit

/// A request to open the camera for a night, from the lock-screen button. Each tap
/// is a new value (`id`), so a second tap for the same night still registers.
struct CameraRequest: Identifiable, Equatable {
    let id = UUID()
    let eventId: String
}

// MARK: - Lock-screen camera

/// The night camera hosted for UIKit, so `LockScreenCamera` can tell it is on screen.
final class NightCameraHostingController: UIHostingController<AnyView> {
    override var prefersStatusBarHidden: Bool { true }
}

/// Presents the camera for the lock-screen button straight from UIKit, on top of
/// whatever is showing. A SwiftUI cover from the root was dropped without a word
/// whenever anything else was already presented (a sheet, the
/// tail of the unlock transition), which is how the button kept doing nothing.
enum LockScreenCamera {
    private static weak var host: UIViewController?

    /// The camera this presented is in a window, or another camera already is: any night
    /// camera on screen (the hub's and the night screen's covers count), so the lock-screen
    /// button never opens a second one over it.
    static var isShowing: Bool {
        if NightCameraPresence.isShowing { return true }
        if host?.viewIfLoaded?.window != nil { return true }
        guard var top = keyWindow?.rootViewController else { return false }
        while let next = top.presentedViewController { top = next }
        return top is NightCameraHostingController && top.viewIfLoaded?.window != nil
    }

    private static var keyWindow: UIWindow? {
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
        else { return nil }
        return scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first
    }

    /// True when a presentation was started. It can still be refused, so the caller
    /// checks `isShowing` afterwards and retries. The camera posts from its own preview
    /// and closes itself, on Close or once its photo is out.
    static func present(event: NightEvent, appState: AppState) -> Bool {
        // A camera is already up (the hub's or the night screen's): that one serves.
        if NightCameraPresence.isShowing { return true }
        guard var top = keyWindow?.rootViewController else { return false }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        if top is NightCameraHostingController { return true }
        // Mid-transition presentations are refused; the caller retries.
        if top.isBeingPresented || top.isBeingDismissed || top.presentedViewController != nil { return false }

        // Weak, so the view's closures don't keep their own host alive.
        let box = HostBox()
        let camera = NightCameraView(
            event: event,
            onClose: { box.controller?.dismiss(animated: true) }
        )
        // Hosted outside RootView, so what it reads from there is handed in here.
        .environmentObject(appState)
        .environment(\.colorScheme, .dark)
        let controller = NightCameraHostingController(rootView: AnyView(camera))
        controller.modalPresentationStyle = .fullScreen
        controller.overrideUserInterfaceStyle = .dark
        box.controller = controller
        host = controller
        top.present(controller, animated: true)
        return true
    }

    private final class HostBox {
        weak var controller: UIViewController?
    }
}
