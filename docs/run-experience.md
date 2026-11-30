# Lock Screen timer and focus controls

RoamWidgets is an embedded WidgetKit extension, with the ActivityKit attributes
compiled into the app and extension from Shared. The app declares
NSSupportsLiveActivities. The extension bundle identifier is
com.roamstudy.Roam.Widgets and uses the app's existing signing team.

Starting a run requests one Live Activity. Its date-based countdown and progress
bar animate on the Lock Screen and Dynamic Island without a background timer,
push service, or additional Supabase calls. Returning to Roam reuses the activity.
Finishing, resetting, or changing accounts reconciles and removes old activities.
Unavailable or disabled Live Activities do not prevent a run from starting.

Normal mode continues counting down when the phone locks. Strict Mode retains
the existing one-minute-away rule, including when locking the phone. While away,
its Live Activity displays the return deadline rather than claiming continued
verified focus. Returning in time restores the normal countdown. A finished timer
clamps at zero; reopening Roam records completion and removes the activity.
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
selection are still required; the setup control clearly reports this state and
opens the permission/picker flow. Roam cannot silently grant permission or select
installed apps by their names. Existing scheduled unblocking remains unchanged.

## Validation

The unit suite checks normal/background and Strict Mode timer deadlines, near-end
grace clamping, warp deadlines, Explore labeling, and missing/saved blocking
preferences. CI builds the app and both extensions; the manual workflow also runs
unit tests. A simulator build does not verify Apple signing or real app shields.
Frame-store tests cover holding the current street while rendering, failed loads,
out-of-order results, and closing during a render. Actual transition appearance
still needs the device check below.

Device checks with an updated signed build:

- Start a normal run, lock the phone, and verify the countdown advances and clamps
  at zero. Open the card to resume Roam. End early and confirm removal.
- Check compact/expanded/minimal Dynamic Island presentations where available.
- Relaunch during a run and switch accounts/reset after a run; ensure no duplicate
  or previous-account card remains. Disable Live Activities and verify runs work.
- In Strict Mode, verify the return warning and existing failure/completion rules.
- Close/reopen and resize Street View while moving through covered/uncovered
  streets. Check that updates keep a stable viewer and old requests do not flash.
- On a fresh install, grant Screen Time access, choose apps, and verify blocking
  begins with a run and releases at its end. Repeat with an explicit opt-out.

## Why Explore can feel like backwards progress

Explore is a free-roam detour, useful without a city destination or when choosing a
different direction. It preserves study distance and coins, but moves the runner
to the detour's endpoint and recalculates the remaining city route from there.
That route can be longer. Current map taps also switch setup into Explore mode.
Toward remains the clearest primary flow for steady progress toward a destination;
moving Explore behind an explicit optional detour choice would avoid surprises.
