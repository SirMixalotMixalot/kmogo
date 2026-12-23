# Lock Screen timer and focus controls

RoamWidgets is an embedded WidgetKit extension, with the ActivityKit attributes
compiled into the app and extension from Shared. The app declares
NSSupportsLiveActivities. The extension bundle identifier is
com.roamstudy.Roam.Widgets and uses the app's existing signing team.

Starting a run requests one Live Activity. Its date-based countdown and progress
bar animate on the Lock Screen and Dynamic Island without a background timer,
push service, or additional Supabase calls. Returning to Roam reuses the activity.
Finishing, resetting, or changing accounts reconciles old activities. Completed
runs receive final content and request a five-minute Lock Screen dismissal delay;
early endings, reset, account changes and starting another run clear old cards.
Unavailable or disabled Live Activities do not prevent a run from starting.

Normal mode continues counting down when the phone locks. Strict Mode retains
the existing one-minute-away rule, except when the phone locks. For up to 25
seconds after Roam leaves the screen, a background task checks whether iOS has made
protected data unavailable, which happens about ten seconds after a phone with a
passcode locks. If so, the run continues and nothing counts as leaving. This is not
exact in either direction. Without a passcode, with one that isn't required
immediately, or if iOS ends the background time early, a lock can still count as
leaving and the minute applies. Once a lock is seen, unlocking the phone straight
into another app isn't noticed. While away,
its Live Activity displays the return deadline rather than claiming continued
verified focus. Returning in time restores the normal countdown. At the scheduled
finish, the system's stale-content transition switches the card to a large green
checkmark, “Run complete!” and “Nice work. Take a breather.” The countdown and
progress bar disappear. Group runs say “Group run complete!” even if a participant
took breaks; full personal distance is never inferred from that shared deadline.
The Dynamic Island uses a checkmark and “Done” instead of 00:00 in its compact
presentation, with the completion message in its expanded view. A paused solo run
never completes at its old deadline. An earlier Strict Mode return timeout is a
neutral “Run ended,” not a success badge.

Reopening Roam records completion, provides actual logged time / virtual distance,
and ends the Live Activity with final content. The requested five-minute retention
is anchored to the actual wall-clock finish, excluding synthetic logged-time dates
used for pauses/time warp. iOS controls refresh/dismissal timing; a suspended app
does not execute an exact-deadline callback or automatically end the activity.
This uses the existing local stale date, with no new pushes or backend services.
No background completion callback is assumed. Apple controls activity lifetime
(normally up to eight hours), so very long custom sessions can outlast the card.

Street View has separate expand/shrink and close buttons. Close hides the entire
card, resets its size, and cancels pending scene work. The binoculars button opens
it again. The non-navigable inset renders MapKit Look Around snapshots before
displaying them. It retains the previous rendered image until the next one is
ready, then cross-dissolves between images (or swaps directly with Reduce Motion).
This avoids exposing the native viewer's black frame during scene replacement.
Failures and cancelled/out-of-order renders retain the last good image. Timer
redraws do not trigger new renders; scene or inset-size changes do. Complete
MapKit images remain visible, preserving any built-in attribution.

App blocking defaults to enabled when the preference is absent. Explicit saved
opt-outs remain respected. Apple Screen Time permission and an opaque app/category
selection are still required. Until both are done the control says blocking is off
and opens the permission/picker flow, and the first solo Start offers setup once. Roam cannot silently grant permission or select
installed apps by their names.

Every blocked stretch has a schedule whose end makes the RoamMonitor extension unblock
apps, even if Roam isn't running. iOS also reports an end when a schedule is replaced
early, so each schedule gets a newer name and the extension ignores an end only while a
newer schedule exists. A relaunch or resume with the same end keeps its schedule.
Pausing or finishing unblocks apps directly and lets the schedule run out.

At launch Roam asks iOS to confirm access. If that fails, starting a run or returning to
Roam tries again, unless a prompt may have been shown. After 20 seconds without an answer
Roam stops saying apps are blocked, though a late yes still blocks them. A cancelled prompt
turns blocking off and says so.

## Validation

Phone locking can't be proven in the simulator. On an iPhone with a passcode, start a
strict run, lock it for two minutes and check that the run continues, the Lock Screen
card drops its return deadline, no warning arrives and the finish alert still does.
Then switch apps for two minutes and check that the run ends. Repeat without a passcode,
and with Require Passcode set to a delay if the phone allows it.


The unit suite checks normal/background and Strict Mode timer deadlines, near-end
grace clamping, warp deadlines, Explore labeling, and missing/saved blocking
preferences. CI builds the app and both extensions; the manual workflow also runs
unit tests. A simulator build does not verify Apple signing or real app shields.
Frame-store tests cover holding the current street while rendering, failed loads,
out-of-order results, and closing during a render. Actual transition appearance
still needs the device check below.

Device checks with an updated signed build:

- Start a short normal run, lock the phone and let it finish without reopening.
  Verify that the timer/progress becomes a checkmark and completion message. Open
  the card to see the recap; check the final earned stats and requested five-minute
  Lock Screen retention. End another run early and confirm immediate removal.
- Check compact/expanded/minimal Dynamic Island presentations where available.
- Relaunch during a run and switch accounts/reset after a run; ensure no duplicate
  or previous-account card remains. Disable Live Activities and verify runs work.
- In Strict Mode, verify the return warning and existing failure/completion rules.
- Leave a solo run paused past its original end: it must still say paused. Let a
  group finish during a break: celebrate the group finish with personal credit only.
- Close/reopen and resize Street View while moving through covered/uncovered
  streets. Check that updates keep a stable viewer and old requests do not flash.
- On a fresh install, grant Screen Time access, choose apps, and verify blocking
  begins with a run and releases at its end. Repeat with an explicit opt-out.
- With blocking on, reopen Roam during a run, then pause and quickly resume. Wait a
  minute each time and check that the apps are still blocked, then that they unlock at
  the end with Roam closed. End a long run early, start a shorter one and check again.
- Turn off Roam's Screen Time access in Settings during a run and return to Roam.

## Why Explore can feel like backwards progress

Explore is a free-roam detour, useful without a city destination or when choosing a
different direction. It preserves study distance and coins, but moves the runner
to the detour's endpoint and recalculates the remaining city route from there.
That route can be longer. Current map taps also switch setup into Explore mode.
Toward remains the clearest primary flow for steady progress toward a destination;
moving Explore behind an explicit optional detour choice would avoid surprises.

## Completion references and proof

Apple documents [stale content](https://developer.apple.com/documentation/activitykit/activitystate/stale),
[ending with final content](https://developer.apple.com/documentation/activitykit/activity/end(_:dismissalpolicy:))
and [delayed dismissal](https://developer.apple.com/documentation/activitykit/activityuidismissalpolicy/after(_:)).
Completion tests cover normal/strict/paused/group transitions, legacy content,
actual earned summaries, privacy and wall-clock retention after breaks/time warp.
The manual CI workflow exports solo/group completion card renders in its test
proof artifact. These renders verify the shared SwiftUI card; they do not verify
the device's actual Lock Screen or Dynamic Island scheduling. Use the device
checks above for that.
