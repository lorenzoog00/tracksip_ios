# Remote switches

What the owner can turn off from the Firebase console, with no deploy and no new build,
when a feature breaks, is abused or costs too much.

The check runs on the server (`functions/switches.js`), so a switch holds for every
version of the app already installed, not only the next one.

They exist once this code is deployed to production: a release to `main`, then the
owner's approval of the backend deploy. Before that, the document below does nothing.

## Turning something off

1. Firebase console → Firestore Database → collection `server_config` → document
   `switches`. The server creates it by itself, with every switch written as `true`, the
   first time one of these features is used after the deploy.
2. Change the field from the table below from `true` to `false`.
3. It is off within about 30 seconds: each server instance re-reads the document every 30
   seconds. A call already running finishes.
4. Check it: use the feature in the app and see the pause notice. The server also logs
   one line when the document changes, `switches: off = […], ignored = […]`; "ignored"
   lists any field whose name or value is not a switch's.

To turn it back on, set the field to `true`.

A feature is off only while its field is the boolean `false`. A field that is missing,
the text `"false"` or a mistyped name leave it on: a slip in the console must never take
the app down. If the server cannot read the document it keeps the last copy it read. A
server instance that has just started waits up to 5 seconds for its first copy; past
that it runs everything until the copy arrives, and logs a warning saying so.

No app can read or write the document: `firestore.rules` has no rule for it.

## The switches

| Field | Turns off | What the person sees while it is off |
|---|---|---|
| `ai_reports` | The morning plan and the coach's reports (`requestReport`). Nothing is sent to the model. | The morning notification still arrives, and the plan says "Plan failed" with a retry. A coach report fails with "Try again". The app also asks for last week's and last month's report by itself when it opens: someone with AI reports on and a night in that period sees a "Report unavailable" notice they did not ask for, again on a later launch. |
| `drink_lookup` | Filling a new drink in from its name (`lookupDrink`). | The pause sentence under the search. A drink can still be added by hand. |
| `photo_posting` | Posting a night photo to friends (`postNightPhoto`). | The photo is kept on the phone as "Waiting to post". It posts by itself once the switch is back on, up to 24 hours after it was taken; after that it says "Couldn't post" and can be sent again by hand. |
| `comments_and_reactions` | Writing a comment or adding a reaction on a night (`addComment`, `reactToNight`). | A notice, "Couldn't send comment" or "Couldn't react", with the pause sentence. Reading, deleting a comment and taking a reaction back still work. |
| `contact_matching` | Checking the address book for friends on TrackSip (`matchContacts`). | "Couldn't check your contacts"; a check saved earlier keeps showing. |
| `user_search` | Finding someone by username (`searchUsers`): the search, and the sheet a friend's link opens. | In the search, "Search failed" with the pause sentence. In the link's sheet, "Couldn't look that up" and a line telling them to check their connection, with the pause sentence below and a retry. Friends already added are untouched. |
| `friend_requests` | Sending a friend request (`sendFriendRequest`). | "Couldn't send request", or "Couldn't update request" from a row of the friends lists, with the pause sentence, and the button goes back. Accepting, declining and cancelling a request still work. |
| `avatar_upload` | Setting a profile photo (`setAvatar`). Nothing is sent to the image check. | In the profile, the pause sentence under the photo. While choosing a username: "Photo not uploaded", and the username is kept. Removing one's photo still works. |

The pause sentence is "This is paused for a moment. Please try again later.", in Spanish
when Spanish is the phone's first language.

What each screen does was read from the app's code on `dev` when this was written, not
tried on a phone against a paused server. An older installed version gets the same answer
from the server; how its screens word it was not checked.

## What is never switchable

Blocking and unblocking someone, reporting, removing a friend, declining or cancelling a
friend request, taking a reaction back, removing one's profile photo, deleting a photo, a
comment or the account, and unregistering a phone from pushes. Turning one of those off would leave someone unable to
get away from another person or to take back what they shared.
`functions/switches.test.js` holds the whole list of what can be turned off.

## While something is off

- The server refuses before the function does anything: no model, image-check or push
  call is made, and no quota of the person is spent. The refused call itself still counts
  as an invocation.
- A waiting photo is sent again after 15 seconds, 1 minute, 5 minutes, then every 15
  minutes, and each time the app is opened, until it posts or 24 hours pass.
- The app reports each refused call to Crashlytics as a non-fatal `backend.<function>`,
  like any failed call. A burst of those is the switch working.
- The refusal is the code `aborted` (HTTP 409), not a 5xx, so that the email alert on
  server errors (`scripts/setup-ops.mjs`) keeps meaning a real error during a pause. That
  the alert stays quiet was not checked against production.

## What this does not cover

- **The text with a phone code.** It goes from the app straight to Firebase Auth. Turn it
  off in the console: Authentication → Sign-in method → Phone, or limit countries under
  Settings → SMS region policy.
- **Meta's and TikTok's SDKs.** They run inside the app at launch; turning them off from
  outside needs an app change.
- **Pushes and jobs the server starts by itself**: the lock-screen updates every five
  minutes, "started a night" pushes, the nightly sweeps.
- **Friend suggestions, usernames and display names.**

## Adding a switch

1. Add the callable and its field to `SWITCH_OF` in `functions/switches.js`, and to the
   list in `functions/switches.test.js`. The server adds the new field to the document as
   `true` by itself.
2. Make sure its handler goes through `switches.pausable` in `functions/index.js`. The
   shared shells (`socialCallable`, `pushingCallable`) already do; a test fails for a
   listed callable that does not.
3. If part of it is how a person takes something back, let that part through in
   `STILL_ANSWERS`.
4. Check what the app does with `aborted` for that call, and add its row above.
