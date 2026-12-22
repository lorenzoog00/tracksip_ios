import SwiftUI
import UIKit

extension View {
    /// RootView's toast host: puts the toast window (`ToastWindow`) on RootView's window
    /// scene, so toasts draw at the bottom, above the home indicator, over the whole app,
    /// sheets and covers included, and never over a notice (`ToastLayering`).
    func toastHost() -> some View {
        background {
            ToastWindowAnchor()
                .accessibilityHidden(true)
        }
    }

    /// Holds toasts above a bar `height` tall along the bottom of this screen, with their
    /// usual 8 pt gap, while this screen is on screen and `active`. A night camera covering
    /// the screen keeps the claim (`ToastClaimRelease`); with `releaseAtOnce` (the camera's
    /// own claim) it goes the moment the screen does.
    func raisesToasts(by height: CGFloat, active: Bool = true, releaseAtOnce: Bool = false) -> some View {
        modifier(ToastRaiser(height: active ? height : 0, releaseAtOnce: releaseAtOnce))
    }
}

/// The window toasts draw in, over the app's own window, so a toast shows over whatever is
/// presented: a sheet, a full-screen cover such as the night camera, or a controller UIKit
/// presented (the lock-screen camera). Hosted in RootView, a toast raised while a sheet or
/// cover was up drew under it and was gone by the time it closed: photo 1 turned down while
/// the camera was open for photo 2, or "Couldn't post" behind a comment sheet.
///
/// Chosen over a host in every sheet and cover with only the newest drawing, the way notices
/// work: that needs a host added to each sheet and cover, now and in future, cannot reach a
/// controller UIKit presents, and leaves the toast a shot brings up in the closing camera's
/// host, sliding away with it, until that host has gone.
///
/// The window passes every touch outside the toast's card through to the app
/// (`ToastTouches`), never becomes key, so the app's window stays the one things are
/// presented from (`PresentationAnchor`), and is hidden whenever no toast is drawn, so with
/// no toast up the app works exactly as it would without it.
@MainActor
enum ToastWindow {
    private static var window: ToastPassthroughWindow?
    private static var hiding: Task<Void, Never>?

    /// How long the window stays up after its toast goes: its way out plays first.
    private static let hideDelay: Duration = .milliseconds(800)

    /// Puts the window on `scene` (RootView's `toastHost`); once per scene.
    static func install(on scene: UIWindowScene) {
        if let window, window.windowScene === scene { return }
        window?.isHidden = true
        let fresh = ToastPassthroughWindow(windowScene: scene)
        // Over the app's window, under the status bar, alerts and the keyboard.
        fresh.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        fresh.backgroundColor = .clear
        fresh.overrideUserInterfaceStyle = .dark
        let controller = ToastHostingController(rootView: ToastLayer())
        controller.view.backgroundColor = .clear
        fresh.rootViewController = controller
        // Not `makeKeyAndVisible`: the app's window stays key. Shown for a moment even with
        // no toast up, so the layer has drawn once with none and the first toast comes in
        // with its transition rather than popping up.
        fresh.isHidden = false
        window = fresh
        setDrawing(ToastCenter.shared.current != nil)
    }

    /// A toast is drawn, or none is. Up at once for one; down a moment after the last goes.
    static func setDrawing(_ drawing: Bool) {
        hiding?.cancel()
        hiding = nil
        guard let window else { return }
        if drawing {
            if window.isHidden {
                window.isHidden = false
                window.rootViewController?.setNeedsStatusBarAppearanceUpdate()
            }
            return
        }
        window.cardFrame = nil
        hiding = Task { @MainActor in
            try? await Task.sleep(for: ToastWindow.hideDelay)
            guard !Task.isCancelled, let window = ToastWindow.window else { return }
            // Something presented from this window stays where it can be used.
            guard window.rootViewController?.presentedViewController == nil else { return }
            window.isHidden = true
        }
    }

    /// Toast `id`'s card is at `frame`, in window coordinates: the only place the window
    /// takes touches.
    static func cardMoved(to frame: CGRect, of id: UUID) {
        guard ToastCenter.shared.current?.id == id else { return }
        window?.cardFrame = frame
    }

    /// The app's own window has a sheet or a cover up that isn't on its way out.
    static var appIsPresenting: Bool {
        appIsPresenting(in: window?.windowScene)
    }

    static func appIsPresenting(in scene: UIWindowScene?) -> Bool {
        guard let scene else { return false }
        let appWindows = scene.windows.filter { !($0 is ToastPassthroughWindow) }
        let appWindow = appWindows.first { $0.isKeyWindow }
            ?? appWindows.first { $0.windowLevel == .normal }
        guard let presented = appWindow?.rootViewController?.presentedViewController else {
            return false
        }
        return !presented.isBeingDismissed
    }
}

/// Takes touches only on the toast's card (`ToastTouches`), and never becomes key.
private final class ToastPassthroughWindow: UIWindow {
    /// The toast's card, in this window's coordinates; nil with none drawn.
    var cardFrame: CGRect?

    override var canBecomeKey: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let presenting = rootViewController?.presentedViewController != nil
        let appPresenting = ToastWindow.appIsPresenting(in: windowScene)
        guard ToastTouches.taken(at: point, card: cardFrame, presenting: presenting,
                                 appPresenting: appPresenting) else { return nil }
        return super.hitTest(point, with: event)
    }
}

/// The toast window's controller. A window shown over the app's can take the status bar
/// over, so this one answers with what the app's own window would: hidden under the night
/// camera, shown and light everywhere else.
private final class ToastHostingController: UIHostingController<ToastLayer> {
    override var prefersStatusBarHidden: Bool {
        guard var owner = appStatusBarOwner else { return false }
        while let child = owner.childForStatusBarHidden { owner = child }
        return owner.prefersStatusBarHidden
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        guard var owner = appStatusBarOwner else { return .lightContent }
        while let child = owner.childForStatusBarStyle { owner = child }
        return owner.preferredStatusBarStyle
    }

    /// The controller in the app's window that decides the status bar: the topmost one
    /// presented full screen (a sheet leaves it to the one under it), or the root. One on its
    /// way out no longer counts, so the status bar comes back as the camera closes.
    private var appStatusBarOwner: UIViewController? {
        guard let scene = view.window?.windowScene else { return nil }
        let appWindows = scene.windows.filter { !($0 is ToastPassthroughWindow) }
        let appWindow = appWindows.first { $0.isKeyWindow }
            ?? appWindows.first { $0.windowLevel == .normal }
        guard let root = appWindow?.rootViewController else { return nil }
        var owner = root
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
            let fullScreen = presented.modalPresentationStyle == .fullScreen
                || presented.modalPresentationStyle == .overFullScreen
            if fullScreen || presented.modalPresentationCapturesStatusBarAppearance {
                owner = presented
            }
        }
        return owner
    }
}

/// An empty view in RootView that finds RootView's window scene and puts the toast window
/// on it.
private struct ToastWindowAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> ToastWindowAnchorView {
        let view = ToastWindowAnchorView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: ToastWindowAnchorView, context: Context) {}
}

private final class ToastWindowAnchorView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let scene = window?.windowScene else { return }
        ToastWindow.install(on: scene)
    }
}

/// What the toast window draws: the toast on screen at the bottom, above the home indicator
/// and above the bar of the screen under it, if that screen has one.
private struct ToastLayer: View {
    @ObservedObject private var center = ToastCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        toastStack
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .environment(\.colorScheme, .dark)
    }

    private var toastStack: some View {
        let raised = center.bottomInset > 0
        return ZStack {
            if let toast = center.current {
                // Over a sheet or a cover: no button to land a stray tap on.
                ToastCard(toast: center.overPresentation ? toast.withoutAction() : toast,
                          run: { center.run($0, of: toast.id) },
                          focusChanged: { center.setFocused($0, on: toast.id) },
                          moved: { ToastWindow.cardMoved(to: $0, of: toast.id) })
                    // A new id per toast: the newest comes in as the one it replaces goes.
                    .id(toast.id)
                    .transition(transition(raised: raised))
            }
        }
        .padding(.bottom, center.bottomInset)
        .animation(appearAnimation, value: center.current?.id)
        // A bar coming or going under a toast that is up (the night screen coming back,
        // Nights and Social switching) moves it there rather than making it jump.
        .animation(moveAnimation, value: center.bottomInset)
    }

    private var appearAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.86)
    }

    private var moveAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.9)
    }

    /// From the bottom edge; above a bar it rises a little and fades in instead, so it never
    /// slides across the bar's buttons.
    private func transition(raised: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        if raised { return AnyTransition.offset(y: DSSpacing.s).combined(with: .opacity) }
        return AnyTransition.move(edge: .bottom).combined(with: .opacity)
    }
}

/// Claims a bottom inset for toasts while the screen is on screen (`raisesToasts`).
private struct ToastRaiser: ViewModifier {
    let height: CGFloat
    /// The claim goes with the screen (the camera's own): nothing it leaves needs it.
    var releaseAtOnce = false
    @State private var key = UUID().uuidString

    func body(content: Content) -> some View {
        content
            .onAppear {
                ToastCenter.shared.raise(key, by: height)
            }
            .onChange(of: height) { _, now in
                ToastCenter.shared.raise(key, by: now)
            }
            // Not lowered at once: the night camera's full-screen cover going over this
            // screen counts as leaving it, and the toast its shot brings up must start
            // above the bar, not jump up from over it once the cover has gone. The camera's
            // own claim is the exception: the screen under it doesn't have its controls.
            .onDisappear {
                if releaseAtOnce {
                    ToastCenter.shared.lower(key)
                } else {
                    ToastCenter.shared.release(key)
                }
            }
    }
}
