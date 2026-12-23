# Pausing a study session

Pause and Resume are explicit controls on the session screen. A break freezes personal
study credit, distance, the map position, and the runner animation. Selected apps
are unblocked during a break and blocked again on resume. Ending during a break
credits only study time already logged.

Solo runs keep their remaining study time and move the finish deadline on resume.
They can stay paused past the original deadline. A group always keeps its shared
finish time: late joins and breaks reduce personal credit, not the group duration.
Reaching the group deadline completes the session even if personal distance is
below the original target.

Normal mode still counts while the phone is locked. Strict Mode usually allows a
locked phone that asks for its passcode right away, and applies its away rule to other
apps when it can tell (see run-experience.md); an explicit pause is an intentional break
and does not count as a distraction. Paused state and accumulated breaks survive
relaunch and account-specific journey restoration.

The Live Activity freezes a paused solo countdown and personal progress. A paused
group still shows its shared countdown with a paused indicator. Resume shifts
personal progress intervals to exclude breaks. Open Roam to operate the controls.
No push service or extra server requests are needed.

## Validation

PauseResumeTests and PausedRunActivityTests exercise long and repeated breaks,
ending while paused, late group joins, group expiry, Strict Mode, relaunch,
legacy decoding, accelerated demo runs, and Live Activity state.

On an iPhone, check Pause/Resume with Screen Time blocking, app termination and
relaunch, Lock Screen/Dynamic Island timers, and a group with different break
lengths. Simulator tests cannot verify real app shields or WidgetKit rendering.
