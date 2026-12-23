# Diagnostics

Roam uses Apple's tools only: the system log, MetricKit and Xcode Organizer. There
is no third-party SDK, server or upload.

## What is recorded

Each failure is an operation and a coarse reason, both from fixed lists in
`Diagnostics.swift`, plus the time and a repeat count. For example:

`2026-12-23T14:05:00Z auth.signIn invalidCredentials`

| Area | Failures |
|---|---|
| auth | Sign-in, sign-up, confirmation and reset emails, reset links, password change, sign-out, account deletion, and sessions ended by the server |
| sync | Account refresh, sharing, username, friend requests, search, profiles, passports and the weekly board |
| crew | Creating, joining, updating and leaving a crew, and loading its history |
| routing | No usable Apple Maps route, and group invite links that can't be read |
| storage | A journey file that can't be opened or saved, and a time-lapse that can't be saved |

`backendMismatch` means the database is missing something this build calls, usually
a migration that hasn't been applied. For routes, `noRoute` means Apple Maps answered
but no road goes there; `server` means Maps itself failed.

The phone keeps the latest 50 entries. Repeats within an hour share one entry, so
the 15-second refresh can't fill the list. The list is in the app's Caches folder:
it isn't backed up, and iOS may clear it when storage is low.

MetricKit adds up to 10 crash and hang notes with the build, signal, exception type
or hang length. iOS usually delivers them at the next launch.

Cancelled requests, a lost connection and form mistakes (a taken username,
mismatched passwords) are not recorded.

## What never is

Passwords, tokens, emails, usernames, account IDs, study goals, invite or reset
links, positions, place names, server messages and error text. MetricKit's text
fields and call stacks are dropped too, because exception messages can quote app
data. `Diagnostics.record` accepts no text, and errors passed to it are reduced to
a reason. Keep it that way when adding events: add a case, not a string.

## Getting a report from a tester

Ask them to open **You → Account** (signed out: **You → Sign in or create an account**),
tap **Share diagnostics**, read the text and share it. It is
also on the "Couldn't open your journey" screen. Nothing is sent unless they
share it. **Clear** empties the list.

## Crashes in Xcode Organizer

1. Open **Window → Organizer → Crashes** and sign in with an account on the team.
2. Choose Roam, then the version and build. Hangs have their own section.
3. Select a crash for its symbolicated stack, or **Open in Project** to jump to the
   line. Match the build number with a tester's report.

Organizer covers TestFlight and App Store builds. TestFlight crashes always arrive;
App Store crashes come only from people who share analytics with developers. Reports
can take a day or more. Upload symbols with each
archive or the stacks will be unreadable.

## Logs in Console

1. Connect the iPhone to a Mac, open **Console** and select it.
2. Search `subsystem:com.roamstudy.Roam`. The category is the area above, or `crash`.
3. Press **Start**, then reproduce the problem.

For a booted simulator:

`xcrun simctl spawn booted log stream --predicate 'subsystem == "com.roamstudy.Roam"'`

## Not included

There is no shared dashboard and nobody is alerted when failures rise. Either needs
the team to choose a provider, then update the privacy manifest, App Store privacy
answers and privacy policy before any data is sent.

## Validation

`DiagnosticsTests` covers redaction, limits, repeats and damaged files.
Simulators don't deliver real MetricKit reports. On an iPhone running a TestFlight
build, force a crash, reopen Roam and check the note appears in Share diagnostics.
