# Roam

Roam is an iOS study timer where each study session is a virtual run on a real map. At the default pace (6:00 /km), 30 minutes of study is a 5K. Your runner moves along Apple Maps routes toward a city you pick. It is built with SwiftUI, with Supabase for accounts.

## Features

| | |
|---|---|
| **Study runs** | Pick 1K, 3K, 5K, 10K, half, marathon, or a custom session of 10 minutes to 10 hours. Session length is distance × pace. A solo session stops at your destination. You can set a private goal. |
| **Journey** | Routes are walking directions from Apple Maps, or driving directions if walking fails. If neither works, you are asked to check your connection or choose another city. You can change destination mid-route. |
| **Live run** | 3D follow camera, Look Around street view, street name and a message at each kilometre. A Live Activity shows the timer on the Lock Screen. See [run experience](docs/run-experience.md). |
| **Focus** | Roam counts each time you leave the app. Strict mode (off by default) ends a run after more than 60 s away. |
| **Coins and shop** | 10 coins per km, 20% more for finishing, half if you end early. Spend them on bus (15 km), train (60 km) or plane (to your destination) tickets. |
| **Group runs** | Up to 12 signed-in people share a start and finish through a `roam://` link. Each follows their own route. See [group runs](docs/social-group-runs.md). |
| **Passport and history** | Collect the cities your route passes. Search past sessions and export them again. See [passports and history](docs/passports-and-session-history.md). |
| **Friends** | Find people by username. Sharing your virtual position and progress is opt-in. See [friend discovery](docs/friend-discovery.md). |

## What's new

- **Start city.** You choose it during onboarding. It can be changed in Settings until your first run or ride.
- **Haptics.** Taps for start, pause, resume, each kilometre, finish, the start and end of a scheduled break, new destination and tickets. There is a switch in Settings.
- **Runner icons and photo.** Settings → Your runner offers eight icons or a photo. Roam does not upload the photo.
- **Five-minute breaks.** Pause starts a five-minute break, and **+5 min** extends it. No study time is logged until you tap Resume. See [pause and resume](docs/pause-resume.md).
- **Pomodoro.** Optional automatic breaks for solo runs, 25/5 by default. Study blocks are 10 to 90 minutes and breaks 5 to 30. Tap Resume after each break. Pausing in the last minute of a block starts its break.
- **Weekly board.** An opt-in ranking of this week's study time among friends who joined, and a separate opt-in one for everyone in Roam. See [weekly board](docs/weekly-board.md).
- **Diagnostics.** Failures and crash notes are kept on the device. Account → Share diagnostics shows them. See [diagnostics](docs/diagnostics.md).
- **Share cards.** 1080×1920 PNGs that lead with study time, then virtual distance and a city stamp. Styles are Route, Map and Sticker (transparent). Share, copy or save to Files.
- **Run summary.** A map of the session's route sits behind it when the map can be loaded.

## Running it

Use Xcode 26 or later (CI uses Xcode 27). The app targets iOS 17.

```sh
open Roam.xcodeproj        # then ⌘R on an iPhone simulator
# or, using the name of a simulator you have
xcodebuild -project Roam.xcodeproj -scheme Roam -destination 'platform=iOS Simulator,name=iPhone 15 Pro' test
```

Routing uses MapKit, so there is no API key. Fetching routes needs a network connection.

CI builds the app and runs the unit tests for pull requests into `main`, `MP2-Roam` and `bk/**`, pushes to `MP2-Roam` and `bk/login`, and manual runs. A separate workflow tests the SQL for pull requests into `main` and `bk/**`.

### Demo data (Debug builds)

Add launch arguments under Scheme → Run → Arguments. `-demo` only works on a fresh install, and every flag above `-tab N` in this table needs it.

| Argument | Effect |
|---|---|
| `-demo` | Makes a profile in Waterloo, a route to Montréal and four past runs, including an 8-hour one |
| `-demoHome <cityID>` | Starts somewhere else, such as `toronto` |
| `-noSamples` | Skips the route and past runs |
| `-warp <n>` | Speeds up new solo runs n times |
| `-demoRun` | Starts a 5K (needs the route, so not with `-noSamples`) |
| `-demoSummary` | Opens the summary of the longest run |
| `-demoLobby` | Opens a group lobby |
| `-exportCards` | Writes the longest run's share cards to Documents |
| `-tab N` | Opens tab N (0 Study, 1 Journey, 2 Friends, 3 You); `-shop` opens the shop. Does not need `-demo` |
| `-cleanRun`, `-marketing` | Hide the run overlays, or only the cheat controls. Do not need `-demo` |

### Cheat code

In Xcode and TestFlight builds, go to Passport → gear → Cheat code and enter `ROAMFAST`. It unlocks time warp (10×, 60×, 300×), a Finish button during runs, extra coins, teleport and sample runs. App Store builds do not offer it.

## Accounts and backend

Create an account from Passport or Friends, confirm the email, then sign in. Each account needs a unique username. Progress sharing starts off. Each account has its own journey file on the device, and whole journeys do not sync between devices.

`Backend.swift` holds the `roam-dev` project URL and publishable key. SQL migrations are in `supabase/migrations/` and their tests in `supabase/tests/`. Supabase's default email sender only delivers to members of the Supabase organization. For other testers, set up [custom SMTP](https://supabase.com/docs/guides/auth/auth-smtp).

More: [usernames](docs/public-usernames.md), [password recovery and AutoFill](docs/account-recovery-and-autofill.md), [account deletion](docs/account-deletion.md), [crew history](docs/crew-history.md).

A timer-only group link for simulator testing:

```sh
xcrun simctl openurl booted "roam://group?id=abc123&host=Sam&start=$(($(date +%s)+60))&km=5&pace=360"
```

## App blocking

Run setup and Settings include **Block distracting apps**. You grant Screen Time access and pick apps, categories or websites in Apple's picker. Blocking lifts during breaks and when a run ends. The RoamMonitor extension lifts it at the scheduled time even if Roam is suspended.

iOS forgets the access status between launches, so Roam asks for it again when it opens, but only if blocking is on and apps are chosen.

The simulator shows a labelled demo prompt and sample apps, and restricts nothing. Real blocking needs a signed iPhone and Family Controls on `com.roamstudy.Roam` and `com.roamstudy.Roam.Monitor`. See [iPhone signing](docs/iphone-development-signing.md). Distribution also needs [Apple's approval](https://developer.apple.com/documentation/FamilyControls/requesting-the-family-controls-entitlement).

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
  Views/          Screens and share cards
RoamMonitor/      Lifts app blocking at the scheduled time
RoamWidgets/      Live Activity
Shared/           Code used by the app and the widget
RoamTests/        Unit tests
supabase/         Migrations and SQL tests
```

The journey is one `Codable` `GameState`, saved as JSON in Application Support after each change. A run in progress survives a relaunch.

## Not built yet

- Universal links for group invites (profile links already use them).
- Direct sharing to Instagram Stories.
