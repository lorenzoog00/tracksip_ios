# Social: three proposals for the owner to choose from

Date: 2026-12-17 · Status: proposals, waiting for the owner's choice. No app code.

The owner wants the Social tab to feel like "BeReal, but for a night out drinking". The three
directions below are three different ideas: A is about **now**, B about **the place** you share,
C about **the morning after**. Each shows the feed, a photo open, posting a photo and its own moment.

- Mockups: [`2026-12-17-social-propuestas.html`](2026-12-17-social-propuestas.html) (open with `?d=A`, `?d=B` or `?d=C` for one direction).
- Images for the owner: `pantallas/social-propuesta-A.png`, `-B.png`, `-C.png` (2400 px wide, 4 screens each).

## What Social has today (origin/dev, 59deca8)

- Feed of friends' and my photos, newest first, under a "Live now" row built from `shared_nights` (green ring, current BAC under each bubble).
- Each post is dual camera (`main_url` + `inset_url`), stamped "Margarita · drink 3 · 0.061%". No time and no place on the stamp. No place is stored anywhere.
- Reactions are only 🍻 and 💧 (server whitelist in `functions/interactions.js`); double-tap gives 🍻 with a pop. Comments live in a sheet per photo.
- A post is readable while its night is visible: night end (or last drink) + 24 h.
- Pushes: friend started a night (once per 12 h), reactions, comments, replies, mentions. **No push when a friend posts a photo.**
- The only recap is your own night's story (`Views/Summary/`). There is no group recap and no co-location data.

## Rules every direction keeps

Account required to track; reactions and comments only on photos, never on a night; double-tap 🍻 pops and fades;
friends' posts expire after 24 h; no username = no posting; the post-drink nudge only on the camera button;
bottom bar Social · Nights · centre · Search · Settings; free, no paywall, no ads. Nothing ranks people by BAC or by
drinks, nothing rewards drinking more, no drinking streaks, and BAC shows only when the person allows it
("Show BAC on my photos").

Two client-only changes are common to all three and need no backend:

- The "out tonight" bubbles drop the BAC number: a green dot and how long the friend has been out. Today a friend's BAC shows there whether or not they allow BAC on their photos.
- The photo stamp drops "drink 3". It shows time, place and the BAC only if the person allows it.

## A · En vivo (Live)

What happens now: who is out, the dual photo stamped with time and place, and a "Cheers" when two friends post at the same time.

New:
- Feed: "Out tonight" strip (green dot, time out), a small "Leo is out too: post at the same time and you cheers" card, BeReal-style dual posts with the new stamp, 🍻 / 💧 / comments, latest comment line.
- Photo open: full photo, double-tap 🍻 pops with a ring and fades, who reacted, comments of the photo.
- Posting: both cameras, chips for time, place (picked from nearby places on the phone, removable) and BAC only if allowed; "posts at once, gone in 24 h".
- Signature, "¡Salud!": when your photo and a friend's are a few minutes apart, a full screen pairs the two photos; the button puts a 🍻 on the friend's photo. The pair shows together in the feed. It rewards posting at the same time, not drinking.

Backend:
| Element | Today's backend? |
|---|---|
| Out-tonight strip without BAC, Cheers detection, pairing in the feed, 🍻 on the friend's photo | Works today (client) |
| Place name on the stamp | **Needs** an optional `place` string in `postNightPhoto` and the rules. ~$0/month (one field) |
| Push "Leo just posted, cheers" | **Needs** a push on photo post (optional). Under $1/month at today's volume (function calls; FCM is free) |

Mobbin:
- BeReal feed, dual photo and reaction row: https://mobbin.com/screens/0e7060ff-4559-43e2-9a51-31d26e18a59f
- BeReal, your own post on top of the feed: https://mobbin.com/screens/d759adc7-e44a-4b3b-9f94-b587c1dfef1a
- Locket camera in a rounded card with a big shutter: https://mobbin.com/screens/27fad399-91d7-41d9-a100-e2dc6bb21f85
- Swarm, place and time in the post header: https://mobbin.com/screens/19cddd28-cbf7-4366-8ba1-4a972151323c
- Luma, a short emoji row over content: https://mobbin.com/screens/41cfb1fe-da3f-41c7-a3a0-c3d86788d430

## B · Juntos (Together)

The feed is grouped by place: when several friends post from the same bar, their photos form one "night together".

New:
- Feed: a card per place ("Bar El Faro · 4 friends here · since 22:10") with a photo mosaic and the avatars; a friend alone shows as a normal post with "at Casa de Vale".
- Photo open: the photo with its reactions and comments, and a strip of the place's other photos by time.
- Posting: a place chip on top, and "Ana, Leo and Sofi are here too: your photo joins the night together".
- Signature, "Night together": the place, the time span, who is there (green dots), and a timeline of photos only. No drinks, no BAC, no ranking, no reactions on the night (each photo opens for that). It lives as long as its photos.

Backend:
| Element | Today's backend? |
|---|---|
| Everything grouped by place (feed cards, strip, "night together", "also here") | **Needs** the same `place` field as A. ~$0/month |
| Grouping itself | Works today on the phone once posts carry a place: same place name in the last hours. No live location is tracked or shared |

Risk: with few friends, places rarely have two people, so the feed falls back to single posts.

Mobbin:
- Bump, "9 friends gathered here" around a place: https://mobbin.com/screens/fd413f2e-dd6d-48ed-856a-55c404b4a74e
- Once, a party page with moments, time left and people: https://mobbin.com/screens/0a45f9a3-8463-4541-990d-d2443047d311
- Swarm, "at Place — with Alex": https://mobbin.com/screens/19cddd28-cbf7-4366-8ba1-4a972151323c
- Swarm timeline by time: https://mobbin.com/screens/dfd98b64-ff9e-44be-a762-bf2fe201a588
- Strava, the avatars of who gave kudos: https://mobbin.com/screens/6e2c17e8-835b-4102-a7df-d2d386423539

## C · El rollo de anoche (Last night's roll)

At night everyone fills their roll of photos; in the morning the group's roll is revealed as a memory, not a scoreboard.

New:
- Feed: one row per friend with tonight's photos side by side ("6 photos · since 21:40"); amber border = not seen yet, green = live. It counts photos, never drinks.
- Photo open: full screen, tap the sides to move between a friend's photos like stories; double-tap 🍻, 💧 and comments on each photo.
- Posting: "Photo 6 of your roll tonight", your photos of the night beside the shutter, "the group's roll is revealed tomorrow at 12:00". Posting stays instant.
- Signature, "Last night": at 12:00 the next day, a recap of the friends whose nights overlapped with yours: collage, the group's favourite photo (most reactions), the time span, number of places and photos, the route of places, and "Good morning. A glass of water first." Save and share as an image. No drinks, no BAC, no reactions (it is a night); it disappears with its photos.

Backend:
| Element | Today's backend? |
|---|---|
| Roll feed, story viewer, roll counter | Works today (client) |
| "Last night" recap, its 12:00 notification | Works today: built on the phone from friends' photos still readable, local notification |
| Places row in the recap and place on the stamp | **Needs** the same `place` field. ~$0/month |

Mobbin:
- Dispo, photos "develop" at a fixed hour: https://mobbin.com/screens/f4be3236-2760-4668-a737-ca51fed780ce
- Locket Rollcall, a photo recap with friends that expires: https://mobbin.com/screens/b7af62b7-9fba-4b47-bfe7-45b02d024d93
- Locket, a photo open with who, when, where and a comment: https://mobbin.com/screens/c80cbd3b-ceeb-436d-a029-c4b50526bff1
- Lapse, a shared roll with "Recap": https://mobbin.com/screens/b4ab3e94-3c91-4419-b26b-489f41e597d1

## Backend changes, all directions (the owner's call)

1. **Place name on a photo** (A, B, C): optional `place` string, at most 60 characters, picked on the phone from nearby places (MapKit, free) and sent with `postNightPhoto`; rules allow the field. No coordinates are stored. ~$0/month.
2. **Push when a friend posts** (A, optional): one push per friend post or only for a Cheers pair, throttled like reactions. Under $1/month at today's volume. Serverless, no always-on server.

Nothing else in the three directions needs the backend.

## Recommendation

**A "En vivo", then add C's "Last night" recap on top.** A is the closest to "BeReal for a night out": the dual
photo leads, you see who is out now, and the Cheers moment pushes people to post (what the owner wants) without
rewarding drinking. Almost all of it runs on today's backend; the only new thing is the place name on a photo.
B depends entirely on places and on several friends being in the same bar, so with small friend groups it stays
empty. C's recap needs no backend and can follow A as its own piece.
