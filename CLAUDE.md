# TrackSip iOS

## Releasing to TestFlight

**Every release to TestFlight bumps the version.** Each `dev` → `main` release PR must raise `MARKETING_VERSION` to a number that was never uploaded, in all 14 entries of `siptrack.xcodeproj/project.pbxproj`. Put the bump in `dev` before you open the release PR.

- A merge to `main` triggers `.github/workflows/testflight.yml`.
- Apple rejects an upload on a version it has already approved or received for review (errors 90062 and 90186). The rejection only comes at the last step, after the whole CI run and the archive.
- CI sets the build number (`CURRENT_PROJECT_VERSION`) to a UTC timestamp, so the marketing version is the only number to bump.

## Adding files

`SipTrack/`, `Firebase/` and `siptrackTests/` are synchronized folders in the Xcode project: a file there joins its target by being on disk. Do not register it in `siptrack.xcodeproj/project.pbxproj`.

- A file in those folders that must stay out of the build goes in `membershipExceptions` of the set "Exceptions for … folder in … target" of the target that owns the folder. Anything not listed is compiled, or bundled as a resource.
- A file of `SipTrack/` that the Watch app also compiles goes in the set for the "SipTrack Watch Watch App" target. That target does not own the folder, so there an entry adds the file.
- A pull request that changes `siptrack.xcodeproj` is also archived for a device, unsigned, by `ci.yml`.
