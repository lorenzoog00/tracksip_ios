import CoreGraphics
import Foundation
import XCTest

/// Launches the real app in the simulator and uses it the way a person without an account
/// would: past the welcome, through every tab of the bottom bar, the two ways to Create
/// Account and back, a friend link. Every step is saved as a numbered PNG in
/// `build/screenshots/walkthrough/`, which CI uploads with the `screenshots` artifact, so a
/// person can see the app answer taps and links without a phone. Beside the PNGs,
/// `steps.txt` says what each step found and `hierarchy/` holds the app's accessibility tree
/// at each one: the labels a new step can look for.
///
/// It stays signed out. The app talks to the production Firebase project, so nothing here
/// types into a field, submits a form or signs in, until the app can start with fake
/// services. Elements are found by the text on screen, not by accessibility identifiers.
///
/// A step that does not find what it expects is recorded as a failure and the walk goes on,
/// so one changed label still leaves a screenshot of every later step.
final class AppWalkthroughUITests: XCTestCase {

    /// `siptrack://u/<username>`. Nobody has to own the name: signed out, the app drops the
    /// link before it looks anyone up.
    private static let friendLink = "siptrack://u/walkthrough"
    private static let springboard = "com.apple.springboard"
    /// The answer that grants nothing, on any question iOS puts over the app.
    private static let refusals = ["Ask App Not to Track", "Don’t Allow", "Don't Allow"]

    private var directory = URL(fileURLWithPath: NSTemporaryDirectory())
    private var stepNumber = 0
    private var report: [String] = []

    @MainActor
    func testSignedOutWalkthrough() throws {
        continueAfterFailure = true
        directory = try Self.makeScreenshotDirectory()

        // The backstop for a system question the walk did not expect: refuse it.
        _ = addUIInterruptionMonitor(withDescription: "A system question") { alert in
            for label in AppWalkthroughUITests.refusals {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }

        let app = XCUIApplication()
        app.launch()

        // 1. A first launch, signed out: the welcome.
        let notNow = button("Not now", in: app)
        let arrived = firstToAppear([notNow, button("Nights", in: app)], within: 90)
        // The welcome's three lines fade in.
        settle(2)
        shot("welcome", of: app)
        if arrived == nil {
            let wall = anything(saying: "Update required", in: app).exists
            fail(wall
                ? "The app shows Update required: Firestore's minimum_version is above this build's version."
                : "Neither the welcome nor the tabs came up within 90 s of launch.")
            return
        }
        check(notNow.exists, "the welcome shows at a first launch, with Not now")

        // 2. "Not now" leaves the welcome for the tabs. iOS asks about tracking over them;
        // the walk answers "Ask App Not to Track".
        if notNow.exists { notNow.tap() }
        let refusal = systemRefusal()
        let asked = refusal.waitForExistence(timeout: 10)
        shot("not-now", of: app)
        note(asked ? "iOS asked a question over the tabs; refused it" : "iOS asked nothing after Not now")
        if asked {
            refusal.tap()
            settle(1)
        }

        // 3. The tabs open on Social.
        expect(anything(saying: "Create an account to track your nights", in: app),
               "Social, signed out, says what an account brings", within: 20)
        shot("social-signed-out", of: app)

        // 4-6. The other tabs of the bottom bar.
        openTab("Nights", in: app)
        expect(anything(saying: "Create an account to get started", in: app),
               "Nights, signed out, asks for an account")
        shot("nights-signed-out", of: app)

        openTab("Search", in: app)
        expect(anything(saying: "Create an account to search for friends", in: app),
               "Search, signed out, asks for an account")
        shot("search-signed-out", of: app)

        openTab("Settings", in: app)
        expect(anything(saying: "To post photos and see friends", in: app),
               "Settings, signed out, offers Sign in")
        shot("settings-signed-out", of: app)

        // 7-8. Social's Create Account reaches the sign-up form; Back returns to Social.
        // Nothing is typed and nothing is submitted.
        openTab("Social", in: app)
        var create = reachableButton("Create Account", in: app)
        if create == nil {
            noteButtons("Create Account", in: app)
            create = button("Create Account", under: "Create an account to track your nights", in: app)
            if create != nil {
                note("iOS calls no Create Account button reachable; took the one under Social's text")
            }
        }
        if let found = create {
            note("ok: Social has a Create Account button")
            found.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            fail("Social has no Create Account button.")
        }
        check(firstToAppear(signUpForm(in: app), within: 15) != nil,
              "Create Account opens the sign-up form")
        settle(1)
        shot("create-account-form", of: app)
        goBack(in: app)
        check(allGone(signUpForm(in: app), within: 10), "Back closes the sign-up form")
        check(tabIsOpen("Social", in: app), "Back returns to Social")
        shot("back-on-social", of: app)

        // 9-10. The bar's moon starts a night, which needs an account: signed out it
        // opens Create Account on Nights. Back returns to Nights.
        tapBarButton("Start a night", in: app)
        check(firstToAppear(signUpForm(in: app), within: 15) != nil,
              "the bar's moon, signed out, opens the sign-up form")
        settle(1)
        shot("start-night-asks-for-account", of: app)
        goBack(in: app)
        check(allGone(signUpForm(in: app), within: 10), "Back closes the sign-up form")
        check(tabIsOpen("Nights", in: app), "Back returns to Nights")
        shot("back-on-nights", of: app)

        // 11. A friend link while the app is running. Signed out, the app drops it: that
        // is how it behaves today, so the walk expects the app to stay where it was, on
        // Nights, with nothing opened over it.
        if let link = URL(string: Self.friendLink) {
            XCUIDevice.shared.system.open(link)
            note("opened \(Self.friendLink)")
        } else {
            fail("The friend link is not a URL.")
        }
        settle(2)
        let confirmOpen = XCUIApplication(bundleIdentifier: Self.springboard).buttons["Open"]
        if confirmOpen.exists {
            note("iOS asked before opening the link; answered Open")
            confirmOpen.tap()
        }
        let inFront = app.wait(for: .runningForeground, timeout: 15)
        settle(2)
        shot("friend-link-dropped-signed-out", of: app)
        check(inFront, "the app is in front after the friend link")
        if notNow.exists {
            fail("The friend link restarted the app at the welcome.")
        } else {
            check(tabIsOpen("Nights", in: app), "the friend link left the signed-out app on Nights")
            check(allGone(signUpForm(in: app), within: 1), "the friend link opened no form")
            // A sheet over Nights would cover its button. Not a failure on its own: the
            // screenshot is what shows it.
            note(reachableButton("Create Account", in: app, within: 3) != nil
                ? "Nights' Create Account is still reachable: nothing covers the tab"
                : "iOS does not call Nights' Create Account reachable: look at the screenshot")
        }

        note("the walk reached its last step")
    }

    // MARK: - Finding things on screen

    @MainActor
    private func button(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// The button with this label that a finger can reach, once there is one. The tabs
    /// that are not open keep their buttons in the accessibility tree, so the first match
    /// can be a button that is not on screen: Nights, Social and Search each have a
    /// Create Account.
    @MainActor
    private func reachableButton(_ label: String, in app: XCUIApplication,
                                 within timeout: TimeInterval = 10) -> XCUIElement? {
        let matches = app.buttons.matching(NSPredicate(format: "label == %@", label))
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for candidate in matches.allElementsBoundByIndex where candidate.exists && candidate.isHittable {
                return candidate
            }
            settle(0.5)
        } while Date() < deadline
        return nil
    }

    /// Where each button with this label is and whether iOS calls it reachable, for
    /// `steps.txt`.
    @MainActor
    private func noteButtons(_ label: String, in app: XCUIApplication) {
        let matches = app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
        var index = 0
        for match in matches where match.exists {
            let reach = match.isHittable ? "reachable" : "not reachable"
            note("\(label) button \(index): frame \(match.frame), \(reach)")
            index += 1
        }
    }

    /// The button with this label that sits closest under a text: what is left when iOS
    /// calls none of the buttons reachable.
    @MainActor
    private func button(_ label: String, under fragment: String, in app: XCUIApplication) -> XCUIElement? {
        let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", fragment)).firstMatch
        guard text.exists else { return nil }
        let textBottom = text.frame.maxY
        let matches = app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
        var closest: XCUIElement?
        var closestGap = CGFloat.greatestFiniteMagnitude
        for match in matches where match.exists {
            let gap = match.frame.minY - textBottom
            if gap >= 0 && gap < closestGap {
                closest = match
                closestGap = gap
            }
        }
        return closest
    }

    /// Whether the bottom bar marks this tab as the open one. A text of the tab would not
    /// say: the texts of the tabs that are not open stay in the accessibility tree.
    @MainActor
    private func tabIsOpen(_ label: String, in app: XCUIApplication) -> Bool {
        guard let tab = barButton(label, in: app) else { return false }
        return tab.isSelected
    }

    @MainActor
    private func allGone(_ elements: [XCUIElement], within timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            var present = false
            for element in elements where element.exists {
                present = true
            }
            if !present { return true }
            settle(0.5)
        } while Date() < deadline
        return false
    }

    /// Any element whose label holds `fragment`: a text, or a row that reads several as one.
    @MainActor
    private func anything(saying fragment: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", fragment))
            .firstMatch
    }

    /// What tells the sign-up form apart: its title, its Name field (sign-in has none) or
    /// its password field.
    @MainActor
    private func signUpForm(in app: XCUIApplication) -> [XCUIElement] {
        let name = NSPredicate(format: "placeholderValue == %@ OR label == %@", "Name", "Name")
        return [
            app.textFields.matching(name).firstMatch,
            app.navigationBars.matching(NSPredicate(format: "identifier == %@", "Create Account")).firstMatch,
            app.secureTextFields.firstMatch
        ]
    }

    /// The button with this label that sits lowest on screen: the bottom bar's, whatever
    /// else on the page has the same name (Nights has a Settings button in its header).
    @MainActor
    private func barButton(_ label: String, in app: XCUIApplication) -> XCUIElement? {
        let matches = app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
        var lowest: XCUIElement?
        var lowestY = -CGFloat.greatestFiniteMagnitude
        for match in matches where match.exists {
            let y = match.frame.midY
            if y > lowestY {
                lowest = match
                lowestY = y
            }
        }
        return lowest
    }

    /// The button iOS offers to refuse whatever it is asking, over the app.
    @MainActor
    private func systemRefusal() -> XCUIElement {
        XCUIApplication(bundleIdentifier: Self.springboard).buttons
            .matching(NSPredicate(format: "label IN %@", argumentArray: [Self.refusals]))
            .firstMatch
    }

    @MainActor
    private func firstToAppear(_ candidates: [XCUIElement], within timeout: TimeInterval) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for candidate in candidates where candidate.exists {
                return candidate
            }
            settle(0.5)
        } while Date() < deadline
        return nil
    }

    // MARK: - Using the app

    /// Taps a tab of the bottom bar, as a finger would: the bar reads one touch for taps
    /// and slides alike, so the tap goes to the middle of the tab.
    @MainActor
    private func openTab(_ label: String, in app: XCUIApplication) {
        tapBarButton(label, in: app)
        // On a slow simulator a tap can go missing (CI, 2026-12-16). A second one is what
        // a person would do, and steps.txt says it was needed.
        if !tabIsOpen(label, in: app) {
            note("\(label) did not open at the first tap; tapping again")
            tapBarButton(label, in: app)
        }
        check(tabIsOpen(label, in: app), "the bottom bar shows \(label) as the open tab")
    }

    @MainActor
    private func tapBarButton(_ label: String, in app: XCUIApplication) {
        let deadline = Date().addingTimeInterval(15)
        var found = barButton(label, in: app)
        while found == nil && Date() < deadline {
            settle(0.5)
            found = barButton(label, in: app)
        }
        guard let target = found else {
            fail("The bottom bar has no \(label) button.")
            return
        }
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        note("tapped \(label) in the bottom bar")
        settle(1)
    }

    /// The navigation bar's Back button: the first button of a navigation bar that a
    /// finger can reach. A swipe from the left edge if there is none.
    @MainActor
    private func goBack(in app: XCUIApplication) {
        let buttons = app.navigationBars.buttons
        let deadline = Date().addingTimeInterval(5)
        var back: XCUIElement?
        repeat {
            for candidate in buttons.allElementsBoundByIndex where candidate.exists && candidate.isHittable {
                back = candidate
                break
            }
            if back == nil { settle(0.5) }
        } while back == nil && Date() < deadline
        if back == nil {
            let first = buttons.firstMatch
            if first.exists {
                note("iOS calls no navigation bar button reachable; took the first one")
                back = first
            }
        }
        if let found = back {
            note("tapped the navigation bar's \(found.label) button")
            found.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            fail("The navigation bar has no Back button; swiped back from the left edge instead.")
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5))
            let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
            edge.press(forDuration: 0.1, thenDragTo: middle)
        }
        settle(1)
    }

    @MainActor
    private func settle(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    // MARK: - Recording

    /// Saves the screen as the next numbered step, with the app's accessibility tree.
    @MainActor
    private func shot(_ name: String, of app: XCUIApplication) {
        stepNumber += 1
        let base = (stepNumber < 10 ? "0" : "") + "\(stepNumber)-\(name)"
        let screenshot = XCUIScreen.main.screenshot()
        do {
            try screenshot.pngRepresentation.write(to: directory.appendingPathComponent(base + ".png"),
                                                   options: .atomic)
            note("saved \(base).png")
        } catch {
            fail("\(base).png was not saved: \(error.localizedDescription)")
        }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = base
        attachment.lifetime = .keepAlways
        add(attachment)

        let tree = directory
            .appendingPathComponent("hierarchy", isDirectory: true)
            .appendingPathComponent(base + ".txt")
        try? app.debugDescription.write(to: tree, atomically: true, encoding: .utf8)
    }

    @MainActor
    @discardableResult
    private func expect(_ element: XCUIElement, _ what: String, within timeout: TimeInterval = 15) -> Bool {
        if element.waitForExistence(timeout: timeout) {
            note("ok: \(what)")
            return true
        }
        fail("Not found: \(what).")
        return false
    }

    @MainActor
    private func check(_ condition: Bool, _ what: String) {
        if condition {
            note("ok: \(what)")
        } else {
            fail("Not so: \(what).")
        }
    }

    @MainActor
    private func fail(_ message: String) {
        note("FAILED: \(message)")
        XCTFail(message)
    }

    /// One line in `steps.txt`, rewritten each time so a walk cut short still leaves it.
    @MainActor
    private func note(_ line: String) {
        report.append(line)
        print("WALKTHROUGH \(line)")
        let text = report.joined(separator: "\n") + "\n"
        try? text.write(to: directory.appendingPathComponent("steps.txt"), atomically: true, encoding: .utf8)
    }

    /// `build/screenshots/walkthrough/` at the root of the checkout, emptied first. The
    /// simulator runs on the Mac that built the tests, so this file's own path leads there.
    private static func makeScreenshotDirectory() throws -> URL {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("build", isDirectory: true)
            .appendingPathComponent("screenshots", isDirectory: true)
            .appendingPathComponent("walkthrough", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("hierarchy", isDirectory: true),
            withIntermediateDirectories: true
        )
        return directory
    }
}
