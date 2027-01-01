---
name: new-screen
description: The recipe for a new or rebuilt Tracksip screen on the design system - Mobbin references first, then scripts/new-screen.py writes a thin screen, a content view of plain values and its screenshot test, with the DS catalogue, the Route, the before/after pictures and the architecture-lock rules. Use when asked for a "new screen", to "rebuild a screen", "rehacer una pantalla", "pantalla nueva", or to move a view from SipTrack/Views/ to SipTrack/Features/.
---

# New screen

Every screen is three short files built from the design system (`SipTrack/DesignSystem/`):

- `<Name>Screen` reads its feature's store (never `AppState`), turns it into plain values, owns navigation and sheets.
- `<Name>Content` draws a `Model` of plain values. It reads no store, so a test and a preview draw it by hand.
- `<Name>ScreenshotTests` draws the content at the default text size and at AX3.

## 1. Mobbin first

Before any code, search Mobbin (`search_screens` or `search_flows`, platform `ios`) and pick 3-5 screens that solve the same problem. Cite each by its `mobbin_url` in the pull request, with one line on the pattern taken ("hero number and its chart in one card"). Take layout and hierarchy only: never another app's branding, colours, illustrations or copy. The app is dark, uses one typeface (no serif), "live" is green, amber is only the alcohol level and "new".

## 2. Generate

```
python3 scripts/new-screen.py NightNotes [--section Night] [--title "Notes"]
```

It writes `SipTrack/Features/<Section>/NightNotesScreen.swift`, `NightNotesContent.swift` and `siptrackTests/NightNotesScreenshotTests.swift`, never overwrites, and the files compile and pass the lock as written. Nothing goes in `project.pbxproj`: those folders are synchronized.

For a rebuild, run it after the *before* commit of step 5, so that commit holds only the old view's test. The template's screen reads nothing yet: give it its feature's store (`@Environment(XStore.self)`), not `AppState`; a screen that reads no state stays the `ScrollView`, the title and `Content(model: .x)`.

## 3. Shape the Model

Replace the template's `Model` (a headline and items) with what the screen shows, as `String`, `Int`, `Date`, `Bool`, small structs and enums: "0.094%", not a `Double` to format in the view. Formatting and decisions go in a `static func` on the content or a small `enum` beside it, tested in the screenshot test file without a picture. Give `Model` a `static var sample` (everything, long names) and one per state (empty, signed out, error) for the preview and the test. Text the app ships (a guide, a legal page) is a `static let` in its own file, `extension XContent.Model { static let guide = … }`, so the view stays short.

A `DSListRow` title is one line: keep it short and put the rest in `subtitle` ("Why food matters" / "First-pass metabolism"). State only a view needs, such as which row is open, is `@State` in the content, with its first value as an `init` argument so the test can draw it open.

A form keeps what is typed in a `Draft` struct beside the content: the fields as `String`s, `isValid`, and `applied(to:)` that returns the saved value. The screen owns `@State var draft` and passes `$draft`; the test passes `.constant(draft)` and checks `isValid` and `applied` without a picture. A field is a row: `DSListRow("ABV (%)", trailing: { TextField(…).multilineTextAlignment(.trailing) })`, and so are a `Stepper` and a `DatePicker(…).labelsHidden()`. One choice of a few is a group of rows with `accessory: .symbol("checkmark")` on the chosen one.

The preview costs about ten lines and the screenshot test already draws every state: leave it out when the screen would otherwise come out longer than the view it replaces.

`Actions` holds one closure per thing a tap asks for (`open`, `delete`); the content calls them, the screen decides what they do. A link that only pushes can be a `NavigationLink(value: Route.x)` inside the content.

## 4. Its Route

Only for a screen pushed by value. One opened by a `NavigationLink { }` or a sheet keeps that; its callers just name the new screen.

1. Add a case to `Route` (`SipTrack/Navigation/Route.swift`), with a doc comment when it carries a value.
2. Add it to the exhaustive switch in `RouteHost.opensOnNights` (same file): `true` only for a night or the calendar.
3. Open the screen in `RouteDestinationView` (`SipTrack/Views/RootView.swift`): `case .nightNotes: NightNotesScreen()`. That view already ends it above the tab bar.
4. Link to it: `NavigationLink(value: Route.nightNotes) { … }`, or a closure in `Actions` that the screen turns into a push.

A screen that replaces an old view keeps the old view's `Route` and swaps only the line in `RouteDestinationView`; then delete the old view in the same pull request. If an open pull request still writes the old name, leave `typealias OldView = NewScreen` beside the screen, with that pull request's number, instead of editing its files.

## 5. Screenshots, before and after

Name the test file `siptrackTests/<Screen>ScreenshotTests.swift`, holding a suite of the same name, as the generator does. CI's `screenshots` label runs only the suites whose file ends in `ScreenshotTests.swift` or mentions `build/screenshots`. A test that only calls `ScreenshotRig` under any other name is skipped, and no folder appears in the artifact.

A rebuilt screen gets two CI runs on its pull request:

1. **Before**: commit only a test that draws the *old* view into `"<folder>/before"`, with the page names the new one will use, and push that commit alone (`git push origin <sha>:<branch>`). Wait for that run: a later push cancels it.
2. **After**: the rebuild, with the generated test drawing into `"<folder>/after"`.

An old view with its own `ScrollView` measures as tall as the rig allows; draw its first screen instead:

```swift
try await ScreenshotRig.shoot([("typical", AnyView(OldView()))], into: "learn/before") { view, text, scene in
    try await ScreenshotRig.draw(view.environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                                 height: ScreenshotRig.phoneHeight, in: scene)
}
```

Download the `screenshots` artifact and look at every `after` PNG beside its `before`: a green run only says an image was written. Check clipping at AX3 and nothing cut at the edges. A brand-new screen has only `after`.

```swift
@Test func rendersEveryState() async throws {
    try await ScreenshotRig.shoot([
        ("typical", AnyView(NightNotesContent(model: .sample))),
        ("empty", AnyView(NightNotesContent(model: .empty))),
    ], into: "night-notes/after")
}
```

`ScreenshotRig` (`siptrackTests/ScreenshotRig.swift`) does the window, sizes, slicing of tall pages and saving. Pass `settle: .seconds(2)` for a page that animates in; pass a `render:` closure for a page that needs a navigation stack (see `NightsScreenshotTests`).

## Design-system catalogue

Tokens (`DesignSystem/Tokens/`), the only place numbers and colours are written:

| Token | Use it for |
|---|---|
| `DSSpacing.xxs/xs/s/m/l/xl` (4/8/12/16/24/32) | every padding and gap |
| `DSRadius.control` / `.card` / `.inner` | buttons and fields / cards and groups / a shape inside a control |
| `DSSize.*` | fixed measures (`touchTarget`, `row`, `avatar`, `ring`, `sparkline`…); a new one goes here |
| `DSColor.background/surface/surfaceRaised/separator` | the layers |
| `DSColor.textPrimary/textSecondary/textTertiary` | text, in that order of weight |
| `DSColor.accent` (amber) / `.success` / `.danger` / `.water` | alcohol level and "new" / live / destructive / water |
| `.dsText(.display/.largeTitle/.title/.headline/.body/.footnote/.caption, weight:, color:)` | every text: `.dsText(.footnote, color: DSColor.textSecondary)` |
| `DSOpacity.pressed/disabled` | a control's states |

Components (`DesignSystem/Components/`):

| Component | Use it for |
|---|---|
| `.dsScreenColumn(top: DSSpacing.xs)` | the content's column inside the screen's `ScrollView` |
| `.dsCard()` | one block that stands alone: a notice, a number with its chart; it is as wide as its content, so put `.frame(maxWidth: .infinity, alignment: .leading)` before it to fill the column |
| `DSListGroup { … }` + `DSListRow(_ title, subtitle: Text?, size: .regular/.compact, titleWeight:, subtitleLineLimit:, accessory: .none/.chevron/.symbol(_), leading: {…}, trailing: {…})` | every list; pass `leading:` and `trailing:` inside the parentheses, never as trailing closures (a lone one lands in `leading:`); `.semibold` for a person |
| `DSIconTile(systemName:, style: .standard/.inverted, tint:)`, `DSListValue("72 kg")` | a row's leading icon / trailing value |
| `Button { } label: { DSListRow(…) }.buttonStyle(.dsListRow)` | a row that opens something |
| `DSParagraphRow(icon:, title:, text:, danger:)` | a paragraph in a group: icon, heading, the text in full |
| `.dsInset()` | the inside margins of a row or a button written by hand |
| `Text(…).dsGroupNote()` | the small note under a group |
| `.dsSheetHeader(…)` | a sheet's title with Cancel |
| `DSSectionLabel("Friends")`, `DSSectionLabel(_, actionTitle: "See all") { … }` | the label over a group or block; carries its own spacing |
| `DSStatHero(label:, value:, detail: Text?, tone: .alcohol/.water/.neutral)` | the one number a screen is about |
| `DSStatGrid { DSStatCell(value:, label:, detail:, tone:) }` | a table of numbers, two to a row |
| `DSRing(progress:) { center }` | a share of something round its number |
| `DSSparkline(values:, marks:, from:, to:, tone:)` | a small curve, no axes |
| `DSEmptyState(systemImage:, title:, message:) { actions }` | nothing yet, and what to do |
| `.buttonStyle(.dsPrimary/.dsSecondary/.dsDestructive)` | full-width buttons; one primary per screen |
| `.buttonStyle(.dsPill)`, `.dsPill(.primary/.destructive)` | small buttons in a row or beside a title |
| `DSIconButton(systemName:, label:, size: .regular/.small, fill: .surface/.raised) { }` | close, back, share |
| `DSSegmentedControl(selection:, segments: [(value:, title:)], fitsContent:)` | switching what is under it |
| `DSSearchField(text:, prompt:)` | search |
| `DSAvatar(name:, colorHex:, photoURL:, size: .regular/.large/.profile)` | a person |
| `DSShortcutLabel(_, systemImage:, tint:, hasNews:)` | a circle shortcut, its icon in a `DSColor.Section` colour, inside a link with `DSPlainButtonStyle()` |
| `.dsTouchTarget(width:, height:)` | a control that draws smaller than 44 pt |

If the screen needs something two screens already write by hand (a row, a header, a layout), add it to `Components/` with a page in `DesignSystemGalleryTests`, and switch the other screen to it in the same pull request.

## Worked example: People you might know

`SipTrack/Features/Friends/SuggestionsListScreen.swift`, the whole screen:

```swift
struct SuggestionsListScreen: View {
    @Environment(FindFriendsStore.self) private var find

    var body: some View {
        FriendsHost { snapshot, handlers in
            ScrollView {
                SuggestionsListContent(snapshot: snapshot, find: find, handlers: handlers)
            }
            .background(DSColor.background)
        }
        .navigationTitle("People you might know")
        .navigationBarTitleDisplayMode(.inline)
    }
}
```

and its content: an empty state or one list group, in the screen column.

```swift
VStack(alignment: .leading, spacing: 0) {
    if suggested.isEmpty {
        DSEmptyState(title: "No one to suggest yet",
                     message: "When your friends add friends, people you might know show up here.")
    } else {
        DSListGroup {
            ForEach(suggested) { suggestion in
                PersonRow(suggestion.profile, detail: suggestion.subtitle, reason: suggestion.reason,
                          handlers: handlers)
            }
        }
    }
}
.dsScreenColumn()
```

## The lock, and what never to do

`python3 scripts/architecture-lock.py` runs on every pull request. In `Features/` and `DesignSystem/` (not `Tokens/`) it refuses, line by line:

- a literal font size (`.system(size:)`), `Color(hex:)`, a number as a padding or a corner radius: use the tokens;
- `.shared`: pass services in (environment, init) and let the Router present; a tap's haptic is `@Environment(\.playHaptic) private var playHaptic` and `playHaptic(.selection)`, which keeps the user's setting, not `Haptics.shared`;
- `Task.sleep` in a file that imports SwiftUI: a store may wait, a view may not.

It also counts files, and those counts may only go down: a file of `Features/` that names `AppState`, a file outside `Services/` and `Firebase/` that imports Firebase, a file of `Core/` or `Models/` that imports SwiftUI or UIKit. A screen that moves from `Views/` to `Features/` still reading `AppState` raises the first: move what it reads into its store first. When one rises, the script lists the files and marks the new ones with `+`.

Everywhere else the counts may only go down, `SipTrack/State/AppState.swift` may not grow, and `swift_lines`, the lines of Swift under `SipTrack/`, may not either: delete the view a screen replaces. Check only, never `--update`: a count that falls passes, and the baseline (`scripts/architecture-lock.json`) is lowered on `dev`, never in a screen's branch. When you merge `origin/dev`, take dev's copy of that file.

Also never: touch the backend (`functions/`, `firestore.rules`, `storage.rules`) from a screen pull request; add a paywall or say "AI Coach" (the app is free, it is "Coach"); add accessibility identifiers for the UI walk (it finds text); copy a Mobbin app's look or words.

Done: CI green, the `after` PNGs looked at beside `before`, the Mobbin links in the pull request.
