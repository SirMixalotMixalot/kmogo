# Roam

Roam is an iOS study timer where each study session moves a runner along a real map. At the default pace (6:00 /km), 30 minutes of study is 5 km. Your runner moves along Apple Maps routes toward a city you pick. It is built with SwiftUI, with Supabase for accounts.

## Features

| | |
|---|---|
| **Study sessions** | Pick 25, 45, 60 or 90 minutes, or a custom 10 minutes to 10 hours. Distance is study time ÷ pace. A solo session stops at your destination. Optional Pomodoro breaks and a private goal. |
| **Journey** | Routes are walking directions from Apple Maps, or driving directions if walking fails. If neither works, you are asked to check your connection or choose another city. You can change destination mid-route. |
| **Live session** | 3D follow camera, Look Around street view, street name, a message at each kilometre and an optional time-lapse. A Live Activity shows the timer on the Lock Screen. See [run experience](docs/run-experience.md). |
| **Focus** | Roam counts each time you leave the app. Strict mode (off by default) ends a session after more than 60 s away. |
| **Coins and tickets** | 10 coins per km, 20% more for finishing, half if you end early. Spend them on bus (15 km), train (60 km) or plane (to your destination) tickets. |
| **Group sessions** | Up to 12 signed-in people share a start and finish through a `roam://` link. Each follows their own route. See [group sessions](docs/social-group-runs.md). |
| **Passport and history** | Collect the cities your route passes. See study time by day, week and month, search past sessions and export them again. See [passports and history](docs/passports-and-session-history.md). |
| **Friends** | Find people by username. Sharing your place and progress is opt-in, and so is the [weekly board](docs/weekly-board.md). See [friend discovery](docs/friend-discovery.md). |

The app has four tabs: Study, Journey, Friends and You.

## Documentation

- [What's new](docs/whats-new.md): recent changes in plain English, what still needs trying on a real phone, and what needs switching on.
- [Design guide](docs/design.md): colours, corners, buttons, cards and what belongs in each tab.
- [Diagnostics](docs/diagnostics.md): failures and crash notes are kept on the device and shared only by the tester.

## Running it

Use Xcode 26 or later (CI uses Xcode 27). The app targets iOS 17.

```sh
open Roam.xcodeproj        # then ⌘R on an iPhone simulator
# or, using the name of a simulator you have
xcodebuild -project Roam.xcodeproj -scheme Roam -destination 'platform=iOS Simulator,name=iPhone 15 Pro' test
```

Routing uses MapKit, so there is no API key. Fetching routes needs a network connection.

### Demo data (Debug builds)

Add launch arguments under Scheme → Run → Arguments. `-demo` only works on a fresh install, and every flag above `-tab N` in this table needs it.

| Argument | Effect |
|---|---|
| `-demo` | Makes a profile in Waterloo, a route to Montréal and four past sessions, including an 8-hour one |
| `-demoHome <cityID>` | Starts somewhere else, such as `toronto` |
| `-noSamples` | Skips the route and past sessions |
| `-warp <n>` | Speeds up new solo sessions n times |
| `-demoRun` | Starts a 5 km session (needs the route, so not with `-noSamples`) |
| `-demoSummary` | Opens the summary of the longest session |
| `-demoLobby` | Opens a group lobby |
| `-exportCards` | Writes the longest session's share cards to Documents |
| `-tab N` | Opens tab N (0 Study, 1 Journey, 2 Friends, 3 You); `-shop` opens Tickets. Does not need `-demo` |
| `-cleanRun`, `-marketing` | Hide the session overlays, or only the cheat controls. Do not need `-demo` |

### Cheat code

In Xcode and TestFlight builds, go to You → Settings → Cheat code and enter `ROAMFAST`. It unlocks time warp (10×, 60×, 300×), a Finish button during sessions, extra coins, teleport and sample sessions. App Store builds do not offer it.

## Releases

- **Pull requests:** GitHub Actions builds the app and runs the unit tests for pull requests into `main`, `MP2-Roam` and `bk/**` (also on pushes to `MP2-Roam` and `bk/login`, and on manual runs). A separate workflow tests the SQL for pull requests into `main` and `bk/**`.
- **`main`:** every push makes Xcode Cloud test, archive and upload the app to TestFlight. That workflow is set up outside this repository.
- **By hand:** `scripts/release.sh` also archives and uploads.

Database migrations are not applied by any of these. Apply them to Supabase yourself.

## Accounts and backend

Create an account from You or Friends, confirm the email, then sign in. Each account needs a unique username. Progress sharing starts off. Each account has its own journey file on the device, and whole journeys do not sync between devices.

`Backend.swift` holds the `roam-dev` project URL and publishable key. SQL migrations are in `supabase/migrations/` and their tests in `supabase/tests/`. Supabase's default email sender only delivers to members of the Supabase organization. For other testers, set up [custom SMTP](https://supabase.com/docs/guides/auth/auth-smtp).

More: [usernames](docs/public-usernames.md), [password recovery and AutoFill](docs/account-recovery-and-autofill.md), [account deletion](docs/account-deletion.md), [group history](docs/crew-history.md).

A timer-only group link for simulator testing:

```sh
xcrun simctl openurl booted "roam://group?id=abc123&host=Sam&start=$(($(date +%s)+60))&km=5&pace=360"
```

## App blocking

The Study tab and Settings include app blocking. You grant Screen Time access and pick apps, categories or websites in Apple's picker. Blocking lifts during breaks and when a session ends. The RoamMonitor extension lifts it at the scheduled time even if Roam is suspended.

iOS forgets the access status between launches, so Roam asks for it again when it opens, but only if blocking is on and apps are chosen.

The simulator shows a labelled demo prompt and sample apps, and restricts nothing. Real blocking needs a signed iPhone and Family Controls on `com.roamstudy.Roam` and `com.roamstudy.Roam.Monitor`. See [iPhone signing](docs/iphone-development-signing.md). Distribution also needs [Apple's approval](https://developer.apple.com/documentation/FamilyControls/requesting-the-family-controls-entitlement).

## Running on a Mac

The app is built for iPhone only. On a Mac it runs as the iPhone app; `SafeStepper` works around a crash in SwiftUI's `Stepper` there. The rest has not been tried on a Mac.

## Launch videos (Remotion)

`marketing/launch-video/` is a [Remotion](https://www.remotion.dev) project with two 1080×1920, 30 fps launch videos. Both use the same app footage, cut to the song's beat.

| Composition | Song | Cut | Look |
|---|---|---|---|
| `RoamLaunch` | HEADLOCK by Luci Gang (130 BPM) | 0:59 → 1:38, 38.8 s. The breakdown, then the drop, then the 16-bar phrase | Kinetic type; R-O-A-M slams one letter per beat |
| `RoamLaunchMollyTalk` | MOLLY TALK by ISOxo (150 BPM, half-time) | 0:22 → 0:56, 33.6 s. The build, the silent pre-drop bar, drop 1 | Uppercase; 3·2·1 countdown on the silent bar, then "GO."; red/cyan glitch on heavy hits |

```sh
# 1. Put your licensed copies of the songs in marketing/launch-video/public/
#    as headlock.mp3 and molly-talk.mp3
# 2. (Re)generate the beat maps (stdlib Python + ffmpeg; --bpm N forces a tempo)
python3 marketing/analyze_song.py marketing/launch-video/public/headlock.mp3 marketing/launch-video/src/beats-headlock.json
python3 marketing/analyze_song.py marketing/launch-video/public/molly-talk.mp3 marketing/launch-video/src/beats-molly.json
# 3. Capture app footage from a booted simulator (screenshots, 3D run clips, share cards)
marketing/capture_assets.sh
# 4. Preview / render
cd marketing/launch-video && npm install
npm run studio            # live preview with a scrubbable timeline (both videos)
npm run render            # → out/roam-launch.mp4 and out/roam-launch-molly-talk.mp4
```

Each video is a "cut" in `src/cuts.tsx`: the song, the bar it starts on, its length, a look, and a scene list laid out in bars. Adding a version for another song means analyzing it, picking the bars, and writing a new cut. The songs and captured footage are gitignored.

**Before rendering new footage:** the videos still have an Explore scene (`ExploreScene` in `src/scenes.tsx`) that uses `screens/explore.png`. Explore runs were removed and the script no longer captures that screen, so replace that scene in the `features` list in `src/cuts.tsx` first.

Using commercial songs in public posts needs a license. Instagram and TikTok can also mute uploads that contain them. The alternative is to render without audio (`npx remotion render <id> out/silent.mp4 --muted`) and add the track from the platform's own music library: start HEADLOCK at 0:59.1 or MOLLY TALK at 0:22.4 and the cuts line up.

## Code map

```
Roam/
  RoamApp.swift   App entry, root navigation, run flow, shared components
  Model/          Game rules (AppStore), saved types, cities, accounts, group runs
  Services/       Routing, notifications, app blocking, haptics, diagnostics, Live Activity
  Views/          Screens, the design system and share cards
  TimeLapse/      Experimental study time-lapse (removal notes in TimeLapseLibrary.swift)
RoamMonitor/      Lifts app blocking at the scheduled time
RoamWidgets/      Live Activity
Shared/           Code used by the app and the widget
RoamTests/        Unit tests
supabase/         Migrations and SQL tests
```

The journey is one `Codable` `GameState`, saved as JSON in Application Support after each change. A session in progress survives a relaunch.

## Not built yet

- Universal links for group invites (profile links already use them).
- Direct sharing to Instagram Stories.
