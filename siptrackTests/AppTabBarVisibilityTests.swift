import Foundation
import Testing
@testable import siptrack

/// The screens hiding the tab bar (`AppTabBarVisibility`), on a clock of the test's own: a
/// claim goes at once with its screen still there, a moment after its screen has left, and
/// not while a night camera is up.
@MainActor
struct AppTabBarVisibilityTests {
    /// The time the store reads, and whether a night camera is on screen.
    @MainActor
    private final class World {
        var date = Date(timeIntervalSince1970: 1_000_000)
        var camera = false
    }

    /// Each sleep moves the world on by what was asked, then lets the store run.
    private struct SteppingClock: Clock {
        let world: World
        var now: ContinuousClock.Instant { .now }
        var minimumResolution: Duration { .zero }

        func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {
            let step = ContinuousClock.now.duration(to: deadline)
            let seconds = Double(step.components.seconds) + Double(step.components.attoseconds) / 1e18
            await MainActor.run { world.date.addTimeInterval(max(seconds, 0.1)) }
            await Task.yield()
        }
    }

    private func store(_ world: World) -> AppTabBarVisibility {
        AppTabBarVisibility(clock: SteppingClock(world: world), now: { world.date },
                            cameraShowing: { world.camera })
    }

    /// Lets the release run until the bar shows, or `turns` yields.
    private func settle(_ visibility: AppTabBarVisibility, turns: Int = 200) async {
        for _ in 0..<turns where visibility.hiddenByScreen {
            await Task.yield()
        }
    }

    @Test func aScreenHidesTheBarAndShowsItAtOnce() {
        let visibility = store(World())
        visibility.hide("story")
        #expect(visibility.hiddenByScreen)
        visibility.show("story")
        #expect(!visibility.hiddenByScreen)
    }

    @Test func aScreenThatLeftGivesTheBarBackAfterTheGrace() async {
        let world = World()
        let visibility = store(world)
        visibility.hide("story")
        let left = world.date
        visibility.leave("story")
        #expect(visibility.hiddenByScreen)
        await settle(visibility)
        #expect(!visibility.hiddenByScreen)
        #expect(world.date.timeIntervalSince(left) >= ScreenClaimRelease.tabBarGrace)
    }

    @Test func aNightCameraHoldsTheBarHiddenUntilItCloses() async {
        let world = World()
        let visibility = store(world)
        visibility.hide("night")
        world.camera = true
        visibility.leave("night")
        await settle(visibility, turns: 50)
        #expect(visibility.hiddenByScreen)

        world.camera = false
        let closed = world.date
        await settle(visibility)
        #expect(!visibility.hiddenByScreen)
        // Counted from the last check that saw the camera, at most one tick before it closed.
        #expect(world.date.timeIntervalSince(closed) >= ScreenClaimRelease.tabBarGrace - 0.11)
    }

    @Test func theScreenComingBackKeepsItsClaim() async {
        let world = World()
        let visibility = store(world)
        visibility.hide("story")
        visibility.leave("story")
        visibility.hide("story")
        await settle(visibility, turns: 50)
        #expect(visibility.hiddenByScreen)
    }

    @Test func leavingWithoutAClaimChangesNothing() {
        let visibility = store(World())
        visibility.leave("never")
        #expect(!visibility.hiddenByScreen)
    }

    @Test func theClaimerReachesTheStore() {
        let visibility = store(World())
        let claimer = visibility.claimer
        claimer.hide("story")
        #expect(visibility.hiddenByScreen)
        claimer.show("story")
        #expect(!visibility.hiddenByScreen)
    }
}
