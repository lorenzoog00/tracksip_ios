# Talking to the owner

The owner writes casual Mexican Spanish and reads your messages on their phone, often away from the Mac. They are not a programmer: they decide what the app does and want to know what changed for the person using it, what is left, and what they must do, if anything.

## Every message

- **Spanish**, natural and direct, "tú". Code names only in `code`, and only when they help.
- **Lead with the answer**: done or not, merged or not, what they asked for. Then the details.
- **What it means for someone using the app**, not what the code does: "si borras una bebida, ya no regresa en tu otro teléfono", not "mergeCloudEntries now honours allIds".
- **Only facts.** "Pasaron los 1,480 tests" only when you read that result. If something was not verified (not tried in the simulator, not on a real Watch), say so. If a run failed for a reason outside the code, say that plainly and what you did about it.
- **Links** to every PR: `[#281](https://github.com/lorenzoog00/tracksip_ios/pull/281)`.
- **What they must do**, if anything, at the end, as one clear line. Never ask them to do what you can do yourself.
- Short. Bullets for lists of changes, no headings for a three-line update, no recap of things they already know.

## While working long tasks

- When a step takes long (a full test run, CI), say in one line what you are waiting for and that you'll tell them when it's done, then actually tell them.
- When they say "avísame cuando esté todo mergeado", the work is not done until you have seen every PR merged; report each failure and what you did, then the final state.

## Reports they keep

Reviews and summaries they asked for go as a PDF (`scripts/render-pdf.sh page.html`, then send the file), in Spanish, in the style of `.claude/skills/senior-review/template.html`: a title, three numbers that matter, a note on what was done with it, a table, what follows.
