# Social: three proposals for the owner to choose from

Date: 2026-12-17 · Status: the owner chose A, without location, with the final English stamp below. No app code.

The owner wants the Social tab to feel like "BeReal, but for a night out drinking". The three
directions below are three different ideas: A is about **now**, B about **the place** you share,
C about **the morning after**. Each shows five screens:
1. the feed;
2. a photo open;
3. posting a photo;
4. the direction's own moment;
5. **the posted photo**: what friends see.

The fifth screen answers the owner's ask: "the image we show should show how much you've had and the photos,
but in a fun way". Each direction draws it differently:
- A: a bar tab.
- B: a Polaroid with stickers.
- C: a film strip.

It always reads as "my night", never "who drank most".

- Mockups: [`2026-12-17-social-propuestas.html`](2026-12-17-social-propuestas.html) (open with `?d=A`, `?d=B` or `?d=C` for one direction).
- Images for the owner: `pantallas/social-propuesta-A.png`, `-B.png`, `-C.png` (2400 px wide, 5 screens each).

## Final stamp (2026-12-17): English, minimal, "Drink 4 · Out 2:04 · 0.05 BAC"

The owner approved stamp 3 with the drink number and the current drink, then asked for English, no ordinals and less: "drink 4, out 2:04 hours, 0.05 BAC, something like that. Minimalist from Mobbin, no vibecoding."

- Image: `pantallas/social-A-sello-final.png` (2400 px wide). Mockup: [`2026-12-17-social-A-sello.html?v=final`](2026-12-17-social-A-sello.html).
- **Stamp layout, after Strava's feed post.** The post's title sits on the background, then one short row of stats, with no box and no dividers:
  - dark: https://mobbin.com/screens/07591af6-e60a-4967-b462-da7c5516d2f7
  - light: https://mobbin.com/screens/f9216faa-47b8-4b6c-9e69-6464b21c3d74
- **Under the untouched photo:**
  - **Title:** the current drink's icon in grey, then its name in 17 pt semibold ("Margarita").
  - **Subtitle, only on the posted photo screen:** "Drinking now · Sat 14 Dec, 23:48" in 13 pt grey. The feed leaves it out, because the post header already says "Live · 4m ago".
  - **Stats row:** `Drink 4` · `Out 2:04` · `0.05 BAC`, in 15 pt. Labels are regular grey and values are semibold white. Amber is used only on the BAC number.
  - There is no panel, no divider and no ordinal.
- **No wordmark on the photos.** The owner said: "I don't want Tracksip showing all the time either, better at the top like Instagram, not on every photo." "Tracksip" shows once, in heavy SF type at the top left of the Social feed. It shares the row with the "Your night · 1h 12m" pill and the bell, both on the right. The basis is Instagram's home header, with the logo once at the top and the actions on the right (https://mobbin.com/screens/8519b67c-e92b-4503-80b2-d1920f12782e). Instagram now centres its logo; the owner's brief puts it at the left.
- **Close-ups in the image:**
  - with BAC;
  - with "Show BAC on my photos" off: the row ends at Out;
  - the first drink: Drink 1, Beer, Out 0:15;
  - a long night: Drink 9, House red wine, Out 5:40.
  Drink 9 keeps the same size, weight and colour as Drink 1.
- **All UI text in English:** Social, Nights, Search, Settings, "Out tonight · 4", "Live · 4m ago", "Your night · 1h 12m".
- **Formats:**
  - Out is h:mm.
  - The BAC is in % with a dot and two decimals ("0.05 BAC"). The current stamp shows three ("0.061%"), so this rounds to two.
- **Data, no backend:**
  - The drink number and the drink come from the friend's `shared_nights` drinks at or before the photo's `taken_at`. Posts also store `drink_number`, `drink_name` and `drink_icon`.
  - Out comes from the night's start.
  - The BAC is the post's `bac`, which exists only when the setting is on.

## The owner's choice (2026-12-17): A, with no location and a small stamp

His words: "I like A without location, and I want it to show the BAC and the drinks, but in a less vibecoded way than today. I didn't like A's because what it takes up is too invasive."

So A is built with these changes:
- **No location anywhere.** No place chip when posting, no place on the photo or in the header, no place stored. Backend item 1 is dropped, so A needs no backend change at all. The Cheers push (item 2) stays optional.
- **"La cuenta" is out.** The paper ticket covered too much of the photo. Instead, a small and clean stamp: system type, the design-system tokens, one accent colour (amber, which in Tracksip already means the alcohol level), no paper, no stickers, no emoji.
- **What the stamp shows:** one single-colour icon per drink, in the order of the night and all the same size; the time out; the BAC only when "Show BAC on my photos" is on. No total in big type: from 6 drinks on, a plain number replaces the icons, in the same size as the rest.

Three stamps to choose from, each drawn as the posted photo full size, the feed, and the stamp up close (with BAC, without BAC, a night just started):
- Mockup: [`2026-12-17-social-A-sello.html`](2026-12-17-social-A-sello.html) (open with `?v=1`, `?v=2` or `?v=3`).
- Images: `pantallas/social-A-sello-1.png`, `-2.png`, `-3.png` (2400 px wide).

| | Stamp | On the photo | Taps |
|---|---|---|---|
| 1 | **One line on the photo.** No box: a soft shadow along the bottom edge and one line of white text, drinks and time out on the left, "BAC 0,04 %" on the right. | A strip about 40 pt tall at the bottom edge | None |
| 2 | **A pill in the corner.** A small dark glass capsule, bottom left: an icon per kind of drink with how many ("🍺 2 · 🍹 1", drawn as icons), then the BAC. A tap opens the night: each drink with its time, the time out, the BAC. | The size of today's stamp, with less text | One, to open the night |
| 3 | **The stats under the photo.** The photo is untouched. Between the photo and the reactions, a row of three values with small grey labels, like a run in a sports app: COPAS (the icons), FUERA (2 h 08), BAC (0,04 %, amber). Without BAC the row has two values. | Nothing | None |

**My pick: 3.** It is the only one that leaves the photo alone, which is exactly what the owner disliked about "La cuenta", and a row of values with small labels is the calm way sports apps show numbers people care about. It costs about 44 pt of height per post in the feed. If he wants the data on the photo, 1 is second: one line, no box. 2 is the most compact but hides the night behind a tap.

Backend for all three: none. Everything comes from data friends already read (item 0 below): the drinks of the friend's `shared_nights` up to the photo's `taken_at`, the night's start, and the post's own `bac`, which exists only when the setting is on. Today's `PhotoStampChip` in `Views/Social/PhotoPostCard.swift` is what gets replaced.

Mobbin for the stamps:
- Strava, small label over a bold value on a shared activity: https://mobbin.com/screens/f157cfb3-2d58-4acd-a8f6-994d973fb678
- Nike Run Club, three values in a row with their label below: https://mobbin.com/screens/6f110ce2-a76d-4984-a428-ca5500be1078
- Nike Run Club, the run's stats in one black bar: https://mobbin.com/screens/60bc028c-c377-4962-b23a-4da37c9ee2a7
- Oura, a black capsule with three values and small caps labels: https://mobbin.com/screens/0fedbd2c-bfc1-442a-b554-1c768e9dfa55
- Oura, small numbers with their icon in round bubbles: https://mobbin.com/screens/03958157-6ab8-4046-9a49-ebf639baa348
- Reddit, white text on a soft shadow at the photo's edge, no box: https://mobbin.com/screens/4dcf88bb-e89f-46c0-b9ec-b7fe65d76ad5

The sections below are the first round, kept as they were shown to the owner.

## What Social has today (origin/dev, 59deca8)

- **Feed:** friends' photos and mine, newest first, under a "Live now" row built from `shared_nights`. The row shows a green ring and the friend's current BAC under each bubble.
- **Posts:** each post is dual camera (`main_url` + `inset_url`), stamped "Margarita · drink 3 · 0.061%". The stamp has no time and no place, and no place is stored anywhere.
- **Reactions and comments:** only 🍻 and 💧 exist (server whitelist in `functions/interactions.js`). Double-tap gives 🍻 with a pop. Comments live in a sheet per photo.
- **What friends can already read:** `shared_nights/{uid}` (start, end, BAC samples, and each drink's name, icon and time) and the night's photos under `night_photos/{uid}/nights/{startedAt}/photos`.
- **Lifetime:** a post is readable while its night is visible, which is night end (or last drink) + 24 h.
- **Pushes:** a friend started a night (once per 12 h), reactions, comments, replies, mentions. **There is no push when a friend posts a photo.**
- **Recaps:** the only recap is your own night's story (`Views/Summary/`). There is no group recap and no co-location data.

## Rules every direction keeps

**Owner's fixed rules:**
- An account is required to track.
- Reactions and comments only on photos, never on a night.
- Double-tap 🍻 pops and fades.
- Friends' posts expire after 24 h.
- No username = no posting.
- The post-drink nudge appears only on the camera button.
- The bottom bar is Social · Nights · centre · Search · Settings.
- Free, with no paywall and no ads.

**Responsible drinking:**
- Nothing ranks people by BAC or by drinks.
- Nothing rewards drinking more, and there are no drinking streaks.
- BAC shows only when the person allows it ("Show BAC on my photos").
- On the posted photo, every drink takes the same space: no total in big type, no "record", nothing grows or lights up with a higher number.

Two client-only changes are common to all three:
- The "out tonight" bubbles drop the BAC number and show a green dot and how long the friend has been out. Today a friend's BAC shows there whether or not they allow BAC on their photos.
- The "drink · drink 3 · BAC" stamp is replaced by the direction's posted-photo design (screen 5). It shows the drinks of the night up to that photo, the time out, the earlier photos of that night, and the BAC only if allowed.

## A · En vivo (Live)

What happens now: who is out, the dual photo with its "bar tab", and a "Cheers" when two friends post at the same time.

New:
- **Feed:**
  - an "Out tonight" strip (green dot, time out);
  - a small card, "Leo is out too: post at the same time and you cheers";
  - dual posts with a small bar tab on the photo and the earlier photos stacked in a corner;
  - 🍻 / 💧 / comments.
- **Photo open:** the full photo with its tab. Double-tap 🍻 pops with a ring and fades. Below: who reacted and the photo's comments.
- **Posting:** both cameras; chips for time and BAC only if allowed; "posts at once, gone in 24 h". (The first round also had a place chip; the owner dropped location.)
- **Signature, "¡Salud!":** when your photo and a friend's are a few minutes apart, a full screen pairs the two photos. Its button puts a 🍻 on the friend's photo, and the pair shows together in the feed. It rewards posting at the same time, not drinking.
- **Posted photo, "La cuenta" (the tab), replaced by a small stamp after the owner's choice:** a paper bar-tab sticker on the photo reads "LA CUENTA DE ANA". It lists each drink with its icon and "×2", then "out since 21:40", "2 h 08 min" and the BAC line only if allowed. It closes with "💧 water's on the house" (a wellbeing line, not a count). The earlier photos of the night are pinned at the top. There is no total line.

Backend: none since the owner dropped location (it was backend item 1). The stamp, the earlier photos, the time out and the Cheers detection all work today. The Cheers push is optional (backend item 2).

Mobbin:
- BeReal feed, dual photo and reaction row: https://mobbin.com/screens/0e7060ff-4559-43e2-9a51-31d26e18a59f
- BeReal, your own post on top of the feed: https://mobbin.com/screens/d759adc7-e44a-4b3b-9f94-b587c1dfef1a
- Locket camera in a rounded card with a big shutter: https://mobbin.com/screens/27fad399-91d7-41d9-a100-e2dc6bb21f85
- Swarm, place and time in the post header: https://mobbin.com/screens/19cddd28-cbf7-4366-8ba1-4a972151323c
- Luma, a short emoji row over content: https://mobbin.com/screens/41cfb1fe-da3f-41c7-a3a0-c3d86788d430
- Depop, a summary shaped like a ticket with dashed rules (the tab): https://mobbin.com/screens/c9246591-b72e-4fcd-84ac-3a2a4e24c420
- Live Nation, a paper ticket over a photo collage: https://mobbin.com/screens/7cf82174-5a41-4e58-a78c-e0992a54df85

## B · Juntos (Together)

The feed is grouped by place: when several friends post from the same bar, their photos form one "night together".

New:
- **Feed:** a card per place ("Bar El Faro · 4 friends here · since 22:10") with a photo mosaic and the avatars. A friend alone shows as their Polaroid.
- **Photo open:** the photo with its reactions and comments, and a strip of the place's other photos by time.
- **Posting:** a place chip on top, and "Ana, Leo and Sofi are here too: your photo joins the night together".
- **Signature, "Night together":** the place, the time span, who is there (green dots), and a timeline of photos only. It has no drinks, no BAC, no ranking and no reactions on the night: each photo opens for that. It lives as long as its photos.
- **Posted photo, Polaroid with stickers:**
  - The photo sits in a white Polaroid frame, captioned with the place and "2 h 08 min out · with Ana and Sofi".
  - One round sticker per drink (🍺 🍺 🍹), all the same size.
  - A "BAC 0.04 %" sticker only if allowed.
  - The night's earlier Polaroids fan out behind it.

Backend: the place (backend item 1) drives everything grouped here. The grouping runs on the phone: same place name in the last hours. No live location is tracked or shared. Risk: with few friends, places rarely have two people, so the feed falls back to single Polaroids.

Mobbin:
- Bump, "9 friends gathered here" around a place: https://mobbin.com/screens/fd413f2e-dd6d-48ed-856a-55c404b4a74e
- Once, a party page with moments, time left and people: https://mobbin.com/screens/0a45f9a3-8463-4541-990d-d2443047d311
- Swarm, "at Place — with Alex": https://mobbin.com/screens/19cddd28-cbf7-4366-8ba1-4a972151323c
- Swarm timeline by time: https://mobbin.com/screens/dfd98b64-ff9e-44be-a762-bf2fe201a588
- Strava, the avatars of who gave kudos: https://mobbin.com/screens/6e2c17e8-835b-4102-a7df-d2d386423539
- Instagram, a Polaroid-style photo on a story (the frame): https://mobbin.com/screens/010a2013-7d1e-4954-8f47-261b1f5e7e43
- Givingli, a photo in a decorated frame (stickers on the frame): https://mobbin.com/screens/f860aae3-e071-43ae-9585-2964baf402af

## C · El rollo de anoche (Last night's roll)

At night everyone fills their roll of photos; in the morning the group's roll is revealed as a memory, not a scoreboard.

New:
- **Feed:** one row per friend with tonight's photos side by side ("6 photos · since 21:40"). Under each photo, a strip of film shows the drinks since the previous photo. An amber border marks a photo not seen yet; green marks live.
- **Photo open:** full screen. Tap the sides to move between a friend's photos like stories. Double-tap 🍻, 💧 and comments on each photo.
- **Posting:** "Photo 6 of your roll tonight", with your photos of the night beside the shutter and "the group's roll is revealed tomorrow at 12:00". Posting stays instant.
- **Signature, "Last night":** at 12:00 the next day, a recap of the friends whose nights overlapped with yours:
  - a collage and the group's favourite photo (most reactions);
  - the time span, the number of places and photos, and the route of places;
  - "Good morning. A glass of water first.";
  - Save and share as an image.

  It has no drinks, no BAC and no reactions (it is a night), and it disappears with its photos.
- **Posted photo, the night's film strip:** under the photo runs a film strip of the night in order: photo, 🍺 22:05, photo, 🍺 22:40, photo, 🍹 23:30, now. Below it: "left at 21:40 · 2 h 08 min out". It is a timeline, not a scoreboard: no total and no record. BAC sits on the stamp only if allowed.

Backend: only the place, for the stamp and the recap's route of places (backend item 1). The rolls, the film strip, the story viewer and the recap (built on the phone, with a local notification at 12:00) all work today.

Mobbin:
- Dispo, photos "develop" at a fixed hour: https://mobbin.com/screens/f4be3236-2760-4668-a737-ca51fed780ce
- Locket Rollcall, a photo recap with friends that expires: https://mobbin.com/screens/b7af62b7-9fba-4b47-bfe7-45b02d024d93
- Locket, a photo open with who, when, where and a comment: https://mobbin.com/screens/c80cbd3b-ceeb-436d-a029-c4b50526bff1
- Lapse, a shared roll with "Recap": https://mobbin.com/screens/b4ab3e94-3c91-4419-b26b-489f41e597d1
- Retro, a row of photos with the day on each (the strip): https://mobbin.com/screens/605655a6-fdce-420d-ac60-2643474e2401
- Locket, a strip of thumbnails with the time: https://mobbin.com/screens/242fb46e-4d78-4fb9-b332-54406e86d80e

## Backend items and how they hold a Saturday night (the owner's call)

All of it stays on Firebase: Functions, Firestore and Storage, with no always-on server. Nothing below writes once per friend per post when a read can do the job.

**Assumptions behind the numbers:**
- Users are monthly active users.
- Each one goes out 4 nights a month, posts 6 photos a night, has 15 friends and opens the feed 30 times a night out.
- The spike is 30% of users out within the same 4 hours on a Saturday. At 100,000 users that is about 180,000 posts in 4 hours, or 12–13 posts per second.
- Prices are Firestore at $0.06 per 100k reads and $0.18 per 100k writes, and Functions at $0.40 per million invocations after the free 2 million.
- Costs are only what each item adds on top of today's bill.

### 0. The posted-photo designs (A's tab, B's Polaroid, C's film strip): works today

- **Per post:** nothing new is written. The design is drawn on the phone from data friends already read:
  - the friend's `shared_nights` doc (drinks with icon, name and time; start time; BAC samples), filtered to drinks at or before the photo's `taken_at`;
  - the same night's photo list;
  - the post's own `bac`, which is stored only when "Show BAC on my photos" is on.
- **Per feed open:** 0 extra reads. The feed already listens to `shared_nights` for the live strip and lists the night's photos.
- **Hot documents:** none.
- **Cached on the phone:** Firestore's local cache holds the nights and photo lists. The existing 32 px `preview` and the `_feed` image variants serve the thumbnails of earlier photos.
- **Not recommended:** baking the design into an extra uploaded JPEG. That doubles Storage writes and egress at the peak and adds nothing.
- **Cost:** $0 at 1k, 10k and 100k users.

### 1. Place name on a photo (needed by B; used for the stamp in A and C): dropped, the owner wants no location

- **What changes:** `postNightPhoto` accepts an optional `place` string of at most 60 characters, and the rules allow it.
  - The name is picked on the phone from nearby places (MapKit, free, runs on the device).
  - No coordinates are stored.
- **Per post:** the same single write the callable already does, about 40 bytes larger. No extra function call.
- **Per feed open:** 0 extra reads. B's grouping by place, the "also here" list and "night together" are computed on the phone from posts it already loaded.
- **Hot documents:** none.
- **Not recommended:** a document per venue ("who is at Bar El Faro"). Every friend in a busy bar would write it at once on Saturday night (a hot document), and it would be location data the app does not keep today.
- **Cost:** about $0 at 1k, 10k and 100k users (a few MB of Firestore storage).

### 2. Push when a friend posts (optional, A only): backend change

- **Recommended shape:** inside the existing post flow, one Firestore trigger per post.
  - It reads the poster's friends' push tokens (about 15 reads) and sends one FCM multicast. FCM is free.
  - It is throttled to one "Ana posted" push per poster every 30 minutes, and receivers can turn it off with the existing `friend_nights` preference.
  - The fan-out happens once per post, at write time, because a push cannot come from a read-time query.
- **At the peak:** at 100,000 users and 12–13 posts per second, the trigger does at most about 190 token reads per second (fewer after the throttle). Firestore and Functions absorb that without a server.
- **Hot documents:** none, because each poster reads their own friends.
- **Not recommended:**
  - a server-side "Cheers" push, which would query every friend's recent photos on each post (reads that grow per friend per post). The Cheers moment stays in the app, computed from the feed.
  - FCM topics per user, where anyone who guessed a topic name could subscribe to another person's activity.
- **Cost, with about 2 pushes per poster per night after the throttle:**
  - 1k users: about $0;
  - 10k users: about $1 a month;
  - 100k users: about $8–10 a month (12M reads ≈ $7, plus trigger invocations beyond the free tier).

### 3. Group recap "Last night" (C): works today

- **What it uses:** no new backend. At 12:00 a local notification opens the app, which builds the recap from friends' photos that are still readable.
- **Per open:** the same reads as one feed open.
- **When it runs:** late morning, so it is outside the Saturday-night peak.
- **Not recommended:** a scheduled function that builds recaps for everyone at 12:00. That would create a self-made spike and a write per user.
- **Cost:** $0 at every size.

### Cost summary (added monthly cost)

| Item | Directions | 1,000 users | 10,000 users | 100,000 users | Holds a Saturday spike? |
|---|---|---|---|---|---|
| 0. Posted-photo designs, drawn on the phone | A, B, C | $0 | $0 | $0 | Yes: no new reads or writes |
| 1. Place name on a photo (dropped: no location) | B, C | ~$0 | ~$0 | ~$0 | Yes: same single write per post |
| 2. Push when a friend posts (throttled, multicast) | A (optional) | ~$0 | ~$1 | ~$8–10 | Yes: ~15 reads per post, no hot document |
| 3. Group recap, built on the phone | C | $0 | $0 | $0 | Yes: runs in the morning, like a feed open |
| Per-venue "who's here" document | — | — | — | — | **Not recommended**: hot document on Saturday night |
| Server-side Cheers push | — | — | — | — | **Not recommended**: reads grow per friend per post |
| Recaps built by a scheduled function | — | — | — | — | **Not recommended**: makes its own spike |
| Design baked into an extra uploaded image | — | — | — | — | **Not recommended**: doubles Storage at the peak |

## Recommendation (first round; the owner chose A, see the top)

**A "En vivo", then add C's "Last night" recap on top.**

- **Why A:** it is the closest to "BeReal for a night out". The dual photo leads, you see who is out now, and the Cheers moment pushes people to post (what the owner wants) without rewarding drinking.
- **The posted photo:** A's bar tab says "how much I've had" the most playfully, as a list of what you ordered rather than a score.
- **Backend:** A without location runs entirely on today's backend. The push is optional.
- **Why not B:** it depends entirely on places and on several friends being in the same bar, so with small friend groups it stays empty.
- **C next:** its recap needs no backend and can follow A as its own piece.
