# Bottom tab bar (1.0.17)

**Owner's ask, 2026-12-01:** "invertiremos el app, o sea lo de buscar, social, nights y settings estará abajo, y también lo de foto", with WhatsApp's and BeReal's bottom bars as the format.

**His ruling on the centre with no night running:** option A, the centre button starts a night.

## The bar

**Five slots, in this order:** Social · Nights · [centre] · Search · Settings.

- **Four are tabs,** each with an icon and a short label: "Social", "Nights", "Search", "Settings". The selected tab is white and the others are secondary grey.
- **The centre is an action, not a tab:** a 52 pt round button with no label, raised a little above the bar's line.
- **The live night:** no dot on Nights. A running night shows in the centre (the camera), the live pill and Nights' live card. A green dot there read the same as Social's "friends out" and meant something else.
- **Pushed screens that hide the bar:** the night screen and the story viewer (both full screen). Every other screen the route table pushes keeps it: Summary, Calendar, Dashboard, Challenges, Drinks, Coach, Settings and its pages, Getting started, a friend's night, a friend's profile, sign-in. Their actions sit in their content, never in a bottom row of their own. Sheets (the morning check-in and plan, threads) cover the bar.
- **The Settings icon** is my avatar, as the top-right button was, with the label "Settings". Before a profile exists it shows a person glyph.

**Look: a custom bar, not the system `TabView` bar.**
- **Why custom:** the system bar draws each item as a template image with a label. It can't carry a round centre button, a photo avatar, a live dot or the post-drink nudge ring, and a fake centre "tab" there reads as a plain tab.
- **On iOS 26:** a floating capsule of Liquid Glass (`glassEffect`), inset 16 pt from the sides, like WhatsApp's on iOS 26.
- **On iOS 18 to 25:** the same capsule in the system bar material.
- **Size and layout:** 64 pt tall over the home indicator. It sits in the safe area, and every root screen gets its height as a bottom inset (`safeAreaInset`), so nothing scrolls under it unreachable.
- **Large text:** labels follow Dynamic Type up to xxxLarge. At accessibility sizes the labels hide and the icons stay, each with its name for VoiceOver and Large Content Viewer (`accessibilityShowsLargeContentViewer`).

**It replaces:**
- `AppTabSwitcher` at the top of Social and Nights;
- the search button and the avatar in Social's toolbar;
- the floating dock (`HubPostControl`) and its caption;
- Nights' floating "View Active Night" / "Start New Night" button. The centre and the live night card cover both.

## The centre button

**A night is running:** a white disc with a black camera. It opens the night camera, with its preview and Post as today.
- The post-drink nudge ring (`PhotoNudgeRing`) moves here from the dock.
- On a night whose photos stay on the phone (incognito, no username), the camera still opens, and the camera and preview say why, as today.

**No night:** an accent-gold disc with a black moon. It opens the New Night sheet. After Start Night, the night opens on Nights, as today.

**VoiceOver:** "Take a photo" or "Start a night", as a button. Its hint follows the night: "Photos stay on your phone" when they do.

**Signed out:** the same gold moon, but a tap opens Create Account on Nights, as Nights' signed-out screen does. Tracking a night needs an account. A second tap doesn't push it twice. VoiceOver's hint is "Create an account first". While a stored session is still coming back at launch, a tap does nothing.

**A push or link while the sheet or camera is up:** a tapped reaction or comment push, or a friend link, closes the centre's sheet and camera. Social counts them as covering the feed until they have fully gone, then opens the thread or the link. The phone prompt waits for them too.

## The tabs

Each tab keeps its own navigation stack and its place when you leave it.

**Social:** the feed.
- The Live now bubbles are the first thing on screen, now that the toolbar is empty.
- The title bar goes. The status bar's safe area is the top margin.

**Nights:** today's Nights home. The live night card moves to the top, above the morning check-in, while a night is running.

**Search:** today's user search as a tab root, with My friends at its top (the way in that Social's toolbar had).
- Signed out, it shows "Find your friends" with Create Account and Sign In, on Search's own stack.
- With an account but no username, it shows Choose a username, as Social does.
- Before the profile has loaded, it shows the search: a missing profile is not "no username" yet.

**Settings:** `SettingsView` as a tab root.

**Tapping the selected tab again** pops its stack to the root. On a root that scrolls, it scrolls to the top.

## Rules that stay

- **A night never opens on Social's stack** (`RouteHost`). `pendingEventRoute` selects Nights and opens the night there.
- **The night screen hides the bar.** It has its own bottom bar with the camera, and two stacked bars would be heavy. Back brings the bar again. Other pushed screens (a summary, the calendar, a friend's night, a profile) keep it.
- **Must keep working:**
  - deep links and push taps;
  - the lock-screen camera;
  - toasts, which sit above whichever bar is on screen (`raisesToasts`, with the bar's height);
  - the launch cover;
  - the one-time photo notice;
  - sheets and covers over the bar.

## Open: selecting Nights while a night is running

**Proposed (builder):** when the Nights stack is at its root, selecting the tab opens the running night. Tapping it again goes to the root. This keeps the one tap to the night that "Your night 1h 29m" gave.

**Concern (UX):** a tab switch that pushes a screen, and the night screen hides the bar. So "Nights" turns into a full-screen night with no bar, and the history behind it needs Back. That's not what any iOS tab does, and it reads as the bar disappearing.

**Alternative:** selecting Nights shows its root as any tab does. While a night runs, that root puts the live night card first, one tap away, showing the elapsed time and the BAC. The night is still two taps from anywhere, and the centre camera stays one tap.

**Decision:** for the owner.

## Screenshots in CI

The bar with a night running and with none, at the default and the largest accessibility size, over Social and over Nights.
