# Next Roam build and App Store update

> A record of an earlier release (version 1.0.1 era). Screen names and wording have changed since; see [what's new](whats-new.md). Current release steps are in the [README](../README.md#releases).

## Review and merge

These PRs form a stack; none has been merged automatically:

1. [#16 — routes and passport repair](https://github.com/SirMixalotMixalot/kmogo/pull/16)
2. [#17 — one public username](https://github.com/SirMixalotMixalot/kmogo/pull/17)
3. [#18 — simpler study flow, motion setting and interactive Street View](https://github.com/SirMixalotMixalot/kmogo/pull/18)
4. [#19 — group leaving and saved attendance](https://github.com/SirMixalotMixalot/kmogo/pull/19)

Review and merge in that order, with passing checks on the exact head commit. **After a parent lands, retarget the next PR to `main` before merging it.** A merge into its current feature-branch base does not publish that work to main. Using merge commits preserves the stack's ancestry. If you squash/rebase a parent, rebase its child onto main and rerun CI before merging; do not merge duplicate parent commits blindly.

Example after squashing #16 (keep the local parent branch pointer until the child is rebased):

```bash
git fetch origin
git switch bk/username-privacy
git rebase --onto origin/main bk/route-reliability
git push --force-with-lease origin bk/username-privacy
gh pr edit 17 --base main
```

Repeat with the corresponding child/parent for later PRs. If conflicts appear, resolve and rerun the checks. Mark linked Linear work Done only after it is merged; record device results separately.

## Backend first — BK

In the Roam Supabase project, apply these reviewed migrations in order, using SQL Editor or your normal migration process:

1. `supabase/migrations/202612090001_public_usernames.sql`
2. `supabase/migrations/202612090002_group_history.sql`

Earlier migrations are prerequisites and are already in this app's setup. The new migrations preserve old RPC signatures. Do **not** run `supabase/tests/fixtures` on Supabase: those files create a disposable test database only. Regression scripts in `supabase/tests/*.sql` roll back fixtures; prefer running those in a staging project. CI already exercises them against PostgreSQL with an Auth stub.

Before inviting users, test actual Supabase signup with a fresh handle, email confirmation, login, duplicate/case-variant claims, and an existing account with no handle. Verify a second account cannot see a private nickname, an unshared passport or another crew's attendance. SQL CI cannot validate the hosted email/Auth service itself.

## Build on Patrick's Mac

1. Pull the final merged main. Keep an existing populated install for upgrade testing; do not delete everyone's app data.
2. Open `Roam.xcodeproj` in the Xcode version that supports the project. Confirm the Roam scheme and Apple team `X767SL92S7`; include both `RoamMonitor` and `RoamWidgets` extensions and their existing capabilities/profiles.
3. Set **Version / MARKETING_VERSION** consistently for Roam and both extensions to the next App Store version. The source currently uses **1.0.1**; **1.0.2 is an example only if it is higher than the latest approved version in App Store Connect**. Never reuse a closed version train. Leave this as one release change after the feature PRs, so individual PRs do not fight over versions.
4. Run Product → Test, then check a signed physical-device install. The unsigned simulator CI does not prove Family Controls distribution signing or Live Activity entitlement behavior.
5. From the repository on the Mac, run:

```bash
git switch main
git pull --ff-only
bash scripts/release.sh
```

The existing script archives a Release build and uploads it to App Store Connect; it uses the current Unix time for a unique build number. It reads the marketing version from the Xcode project, so set that first. For an archive-only signing check use `bash scripts/release.sh --no-upload`; do not run both unless you need two separate archives. Failure details are in `build/release/archive.log`.

An upload creates a TestFlight build after processing. It does not submit or release an App Store update by itself. [Apple's version-update instructions](https://developer.apple.com/help/app-store-connect/update-your-app/create-a-new-version/).

## TestFlight gate — all four teammates

Record build number, device/iOS version and results in Linear:

| Owner | Required checks |
| --- | --- |
| BK | New/legacy username setup, duplicate claims, confirmation/login, private-name isolation, backend migrations and membership-only history access. |
| Patrick | Signed app/extensions, lock-screen finish, two phones on different city routes, one person leaving while the other's timer continues, archive/upload. |
| Rita | Offline/unsupported directions preserve progress; old offshore route recovery; no reversal near a destination; Toronto ticket and pass-through stamps including an upgraded saved install. |
| Mikayla | Motion switch persists across relaunch; system Reduce Motion overrides it; goal save/skip/swipe dismissal and keyboard Done; app blocking/pause/resume while goals or Street View are open; large-text layout. |

Everyone should open Look around, drag/pan, return to the run, hide/reopen the inset, and let a timer finish while a sheet is open. Open old and new session histories, check offline attendance and reconnect updates, and share a PNG. A missing heartbeat must not become Left early. New group PNGs must not include a private host name or study goal.

In App Store Connect → Roam → TestFlight, add the processed build to the internal group and fill What to Test with these changes. After internal checks, add it to the external group and complete any beta review Apple requests. Testers use their own accounts; Apple's reviewer needs the working demo credentials in review information. [Apple's tester instructions](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-testers-to-builds/).

## Submit the public update

Create/select the matching new App Store version, attach the tested build, add What's New, and verify support/privacy URLs and review credentials. Keep App Privacy accurate: handles and crew data are linked app-functionality data; virtual positions are not physical GPS. No analytics SDK or new tracking has been added by this update.

Suggested release notes: “A simpler study-run setup, optional goals after starting, a setting for a still avatar, interactive Street View, more reliable city stamps, unique public usernames, and clearer group-run history.”

Submit for App Review. Choose a manual or phased public release after approval if you want to watch the pilot first. Further PRs and TestFlight builds can continue while that version is in review; they are separate uploads, and changing the submitted binary requires selecting another build/reviewing the submission state.

## Deferred deliberately

Observability dashboard/retention analytics and NFC mode remain backlog work. Recap artwork, a friends weekly board, Pomodoro breaks and runner icons were deferred from this release and have since been added to the code. See [the per-feature research and priority matrix](next-update-decisions.md). They are not prerequisites for correcting this release's core journey, identity and accessibility problems.
