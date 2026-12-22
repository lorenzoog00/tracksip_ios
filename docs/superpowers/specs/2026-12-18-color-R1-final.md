# R1 Anillo: spec for the builder

Board: `pantallas/color-R1-final.png` (HTML: `2026-12-18-color-R1-final.html`). The owner picked R1 for the night screen and Social.

**The ring replaces `NightGlass` on the night screen.** It takes the glass's place and keeps the glass's two moments:
- a pulse when a drink is logged;
- a drain when the night ends.

What changes with the stage:
- the colour;
- the ring;
- the stage word.

What does not change:
- The drink buttons (the three quick drinks, All drinks, Water, Food) stay exactly as they are at every stage, Impaired to Danger included.
- No warning or card is added.

## 1. Segment math

The ring has 7 equal segments, one for each level in `IntoxicationStage.all`. It starts at 12 o'clock and fills clockwise.

```swift
/// How much of the night ring is filled, 0...1. Seven equal segments; the current one fills by how
/// far through its range the BAC is. Danger closes the ring.
static func ringFill(for bac: Double) -> Double {
    guard bac.isFinite, bac > 0, let index = all.lastIndex(where: { bac >= $0.minBAC }) else { return 0 }
    if index == all.count - 1 { return 1 }                  // Danger, 0.35+: closed
    let level = all[index]
    let within = min(1, (bac - level.minBAC) / (level.maxBAC - level.minBAC))
    return (Double(index) + within) / Double(all.count)
}
```

This is `glassFill` with one change: at Danger the ring is closed. `glassFill` only reaches full at 0.50.

Values shown on the board:

| BAC | Fill |
|---|---|
| 0.01 | 7% |
| 0.04 | 24% |
| 0.06 | 33% |
| 0.11 | 49% |
| 0.19 | 63% |
| 0.29 | 77% |
| 0.36 | 100% |

### Drawing

- Each segment is one arc: `Circle().trim(from:to:)`, rotated -90°, with a round line cap.
- Segment `i` spans from `i/7 + g` to `(i+1)/7 - g`.
  - `g` (as a fraction of the circle) = (2.4° + the cap's angle) / 360.
  - The cap's angle = `(lineWidth / 2) / radius` converted to degrees.
  - This keeps a visible gap of about 5° even with round caps.
- **Track:** every segment is drawn in white at 11% opacity.
- **Filled part:** drawn over the track in the **current level's colour**. The whole filled part is one colour; segments do not each keep their own colour. The levels ahead are never coloured in, so nothing looks like something to "unlock".
- **Filled length of segment `i`:** `clamp(fill * 7 - i, 0, 1)` of that segment's span.

### Sizes

| Where | Diameter | Stroke | Number |
|---|---|---|---|
| Night screen | same as the glass today: `min(250, max(190, screenHeight * 0.32))` | 16 pt | ring × 0.31 |
| Social photo stamp | 78 pt | 7 pt | 21 pt |
| AX3 | 262 pt | 20 pt | ring × 0.31 (84 pt) |

- **Night screen:** "BAC" sits under the number at 13 pt semibold.
- **Social photo stamp:** the ring sits on a black 55% disc.
- **AX3:** the ring does not grow past this. The number scales with Dynamic Type up to the size the ring can hold, and the lines under the ring wrap.

### Number

- SF Pro Rounded, `.monospacedDigit()`, `.contentTransition(.numericText(value:))`.
- Format: **floor to 2 decimals**, as `floor(bac * 100 + 1e-9) / 100` with `%.2f`. Flooring means the number never shows the next level's lower bound before the level changes: 0.049 shows 0.04 and reads Buzzed.
- In the app's table, 0.05 is **Tipsy** (`stage(for:)` uses `>=`). So the Social example from the brief, "0.05 · Buzzed", reads "0.04 · Buzzed" on the board.

### Driving mode

`limit` is now a white tick across the ring at `ringFill(for: limit)`, 3 pt wide, reaching 7 pt past the stroke on both sides. It replaces the glass's limit line. The "DO NOT DRIVE" banner stays as it is.

### Under the ring

- The level word in a pill of the level's colour.
- "N drinks · 2h 04m out".
- The glass's info button (LearnScreen) stays at the top right of the hero.

## 2. Colours

R1's palette, extended to seven levels. The table is `IntoxicationStage.all`.

| Level | BAC | New | Was | Text on it |
|---|---|---|---|---|
| Sober | 0.00 – 0.02 | `#92E35F` leaf green (was `#5EE0C8` teal, see below) | `#2ED573` | black 82% |
| Buzzed | 0.02 – 0.05 | `#FFD60A` | `#7BED9F` | black 82% |
| Tipsy | 0.05 – 0.08 | `#FFA502` | `#ECCC68` | black 82% |
| Impaired | 0.08 – 0.15 | `#FF6348` | `#FFA502` | black 82% |
| Drunk | 0.15 – 0.25 | `#FF4757` | `#FF6348` | black 82% |
| Very Drunk | 0.25 – 0.35 | `#E0245E` | `#FF4757` | black 82% |
| Danger | 0.35 + | `#B71540` | same | **white** |
| Live | — | `#30D158` | same | always green on black; never takes the level's colour |

Why the colours changed:
- **Sober and Buzzed were both greens.** Sober `#2ED573` was nearly Live `#30D158`. Sober becomes teal and Buzzed becomes R1's yellow.
- **Update, 2026-12-22: Sober is a leaf green `#92E35F`.** The owner asked for a true green, not aqua. It is lighter and more yellow than Live (hue 97° vs 135°, ΔE00 9.4, the old `#2ED573` was 7.3), and stays far from Buzzed (ΔE00 26).
- **The other levels move up one step,** reusing the hexes the app already had: `#FFA502`, `#FF6348`, `#FF4757`.
- **Very Drunk gets one new colour,** a crimson `#E0245E`, so that it can be told apart from Drunk and Danger.
- **Round 3's R1 colours differ:** it used Impaired `#FF4D6D` and Tipsy `#FF9F0A`. With seven levels those are replaced by the table above.

The hex strings change in place, so the architecture lock's `Color(hex:` count does not move.

### Where the level's colour goes

- The filled ring.
- The glow behind the hero: a radial gradient at 32% (50% at Danger).
- The chart line.
- The stage pill.
- The centre camera button in `AppTabBar` (its icon goes white on Danger).
- The avatar rings in Social's "Out tonight" strip and on post headers.
- The mini ring on the photo stamp.

## 3. Motion

`levelAnimation` already exists: `.spring(response: 0.9, dampingFraction: 0.65)`, or `.easeInOut(duration: 0.3)` under Reduce Motion.

| Moment | What moves | Timing | Reduce Motion |
|---|---|---|---|
| A drink is logged (`pours` changes) | The ring pulses: scale 1 → 1.06 → 1 | `.spring(response: 0.35, dampingFraction: 0.55)` | No scale |
| | A halo of the level's colour (stroke + 22 pt, blur 10) | Opacity 0 → 0.45 → 0 over 0.9 s, easeOut | No halo |
| | The tip moves when the BAC moves | `levelAnimation` | Fill changes over 0.3 s easeInOut |
| | The number rolls | `.snappy` + numericText | Same |
| The level changes | The colour crossfades on the ring, glow, pill and camera button. No haptic: crossing a level is not an achievement. | `.easeInOut(duration: 0.6)` on the level's colour | Same: an opacity crossfade does not move |
| | The pill's word changes | `.contentTransition(.opacity)` | Same |
| The night ends (`NightOverView`) | The ring leaves `frameOnScreen` for the centre | `NightOverTiming.glassMove` 0.1 – 0.7 s | `NightOverView` already skips to the end |
| | The number fades | `number` 0.5 – 0.75 s | |
| | The ring drains counter-clockwise, back to 12 o'clock: `ringFill × (1 − drain(t))` | `drain` 0.65 – 1.4 s | |
| | The ring fades, then the sky comes in | `glass` 1.35 – 1.65 s, then `sky` | |

When a drink is logged:
- The pulse tells the user the tap registered, even while the BAC has not moved yet.
- A gulped drink can move the BAC at once; the tip then moves at the same time as the pulse.

The ring stays still while another tab covers the screen (`isOnScreen`), as the water does today.

## 4. Views that change

**`SipTrack/Core/IntoxicationStage.swift`**
- New hexes.
- Add `ringFill(for:)`.
- Remove `glassFill` once nothing calls it.

**New `NightRing` view, replacing `NightGlass` in `ActiveEventView` (line ~222)**
- Same inputs: `bac`, `profile`, `limit`, `pours`, `size`, `isOnScreen`.
- Keeps `static var frameOnScreen` for `NightOverView`.
- Keeps the accessibility label: "Blood alcohol 0.04 percent, Buzzed".
- If it goes in `SipTrack/Features/`, the lock allows no number literals for padding and radius there: use `DSSpacing` and `DSRadius`, and `DSColor` where a token exists.

**`NightGlass.swift`**
- `GlassShape`, `NightWave` and `levelScale` go away.
- `NightDial` lives in the same file and stays: move it to its own file first.

**`NightOverView.glass(t:clock:area:)`**
- Draws the ring instead of `GlassShape` and `NightWave`.
- The fill is `ringFill(for: summary.glassBAC) * (1 - NightOverTiming.drain(t))`.

**`AppTabBar` (line ~1011)**
- The centre button takes the level's colour, with a white icon on Danger.

**Social**
- **`PhotoPostCard`** (line ~1456, the stamp): the mini ring with the BAC inside. Next to it: "0.04 · Buzzed", with the word in the level's colour, and "Drink 4 · 2h 04m".
- **`LiveNowRow` and the post header:** the avatar ring takes the level's colour.

**Every other `IntoxicationStage.stage(for:).color` user** (Calendar, Summary, StoryCards, FriendNightView) gets the new colours for free. Check that Calendar's Sober teal still reads on its background.

## 5. Not changed

- The drink buttons, at every level.
- No new warnings.
- The DO NOT DRIVE banner and `TargetBACBanner` are untouched.

## 6. Open question for the owner

The glass shows a line under it: "X to sober" and the level's blurb, for example "Slurred speech… Do not drive." The R1 board does not show it, because "Sober by" sits in the facts row. Keep that line under "N drinks · out", or let it go?

## Mobbin

- [WHOOP · Recovery](https://mobbin.com/screens/ac63ec03-31a3-4496-a433-1bb84062cad2): a ring in the level's colour with the number inside.
- [Apple Fitness · Summary](https://mobbin.com/screens/5b8d5290-6c52-436f-bac3-9d0a531db829): a thick ring on a dark track.
- Apple Fitness · Day rings (`apple-fitness-efde5767.jpg`): small rings, used for Social's mini ring.
- [Oura · Readiness](https://mobbin.com/screens/bfe532d9-62fe-4246-9775-9c8934195bcb): an arc with marks at each step of the scale.
- [QUITTR · Challenge ring](https://mobbin.com/screens/ac302f22-19fd-40a6-b2f1-1a131d21ff28): equal rounded segments with gaps.
- [Flo · Progress](https://mobbin.com/screens/3878bc48-a6d7-427a-ae5a-492504ca84c1): a rounded number inside a ring that grows clockwise from 12 o'clock.
- [BeReal · Profile](https://mobbin.com/screens/fc5ba5e7-3000-4a70-9bb4-5b39f6f62aa8): a badge at the bottom left of the photo.
- [Snapchat · Map](https://mobbin.com/screens/fcf39c09-41bc-4a0d-9630-44bcb448a0b4): a friend's state next to their face.
