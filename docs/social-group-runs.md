# Group sessions

## Experience

The app calls this a group; code and database names say "crew". Lengths are 25, 45, 60
or 90 minutes, or a custom 10 minutes to 10 hours.

Tap **Study with a group** on the Study tab, create a group, share the invite, and join the starting line. Up to 12 signed-in
members see each other before the scheduled start. At the start, each person
continues their own virtual journey. One compact group button sits above the session
controls; tapping it shows each member's name, virtual origin/destination, status
and session contribution. There are no split-screen maps or additional map/API
requests for other runners.

The shared **km together** total adds confirmed individual contributions. Four
people studying for 10 minutes at 6 min/km contribute about 6.67 virtual km
together; each still earns only 1.67 km and 10 study minutes. This makes the group
move faster collectively without changing personal pace, coins, destinations,
goals, or timer credit. Pauses and late joins retain the same shared finish time.
Nobody loses progress because a teammate pauses or leaves. Private goals and
Done / Partly / Not yet reflections are never uploaded to the crew.

## Why this design

- Carr & Walton (2014), [Cues of working together fuel intrinsic motivation](https://www.sciencedirect.com/science/article/pii/S0022103114000420),
  reports five experiments where working-together cues affected motivation even
  when participants worked individually. This supports testing a visible group
  and common start; it does not establish an effect for Roam or studying.
- [Focusmate's official workflow](https://www.focusmate.com/how-it-works/) puts
  social contact at the beginning and end, with quiet individual work between.
  Roam borrows that lightweight structure, using a starting line and group recap
  rather than an ongoing chat or video call. This is a product precedent, not a
  controlled evaluation of our design.
- A compact panel keeps the individual's map readable. Split-screen maps add
  simultaneous routes, cameras, network requests, and decisions unrelated to
  studying. Choosing one map plus labeled contribution lanes is a design
  inference; we should validate whether users understand it.
- The cooperative sum gives everyone a useful contribution without ranking
  people or increasing rewards for merely opening a group link. A numerical
  pace multiplier was rejected because it would make study credit less clear.

## Network, access and privacy

- Existing Supabase project; no new paid service, GPS access or video streaming.
- One authenticated RPC returns the roster and updates the caller's heartbeat:
  every 5 seconds in the lobby, every 10 seconds during a foreground run, plus
  join/pause/resume/finish changes. Four active members generate about 24 polling
  requests/minute in total, excluding those changes and existing friend polling.
  Payload is bounded to 12 members. Background polling stops. This is an
  architectural estimate, not a measured production load test.
- Final contributions are queued in the account's local cache until the server
  acknowledges them, including after relaunch. Foreground polling retries them
  within the group's 24-hour post-finish access window. The displayed shared
  total can lag while a teammate is offline; personal credit remains local.
- The group panel animates progress for at most 15 seconds after a heartbeat.
  After 35 seconds it shows last seen; it never treats connectivity as proof of
  attention. Background status is explicit, while the personal timer follows
  existing app rules. Only confirmed reported seconds enter the shared total.
- New links carry a random 128-bit capability and UUID; only the SHA-256 hash is
  stored server-side. Signed-in users explicitly join to share their name,
  virtual route labels, run state and session progress with invite holders.
  Do not post private group links publicly. Legacy links remain timer-only.
- RLS is enabled and table access revoked. Only authenticated RPCs create/join
  or update the caller; the private snapshot helper cannot be called by clients.
  Membership and token checks protect rosters; no email, exact coordinates,
  study content, or auth tokens are returned. Server duration/membership bounds
  prevent pre-start or pre-join credit. The timer remains client-reported,
  **not verified attention or an anti-cheat system**.
- Leaving/finishing is terminal, so a delayed heartbeat cannot revive a member.
  Account deletion cascades membership; deleting the host also deletes the
  hosted group. Personal recaps stay on each user's device. Ended groups become
  inaccessible after 24 hours and are purged on a subsequent group creation
  once older than seven days. This is opportunistic cleanup, not a guaranteed
  seven-day deletion schedule.

## Rollout and technical proof

The migration was applied to roam-dev on December 4, 2026, and the rollback-only
SQL suite passed there. For another environment, apply
`supabase/migrations/202612040001_social_group_runs.sql` before testing the new
build. Older builds and links keep their existing behavior.
Run `supabase/tests/social_group_runs.sql` in a privileged SQL session; fake
accounts, fixtures and all mutations roll back. It checks anonymous access,
RLS/table permissions, token validation, membership, duplicate joins, capacity,
pre-start/late-join credit, final states, and deletion cascades.

`GroupRunTests` covers link compatibility, honest cooperative totals, bounded
animation, stale/paused/background states, finish deadlines, private payloads,
pause/resume, connection failure, changed invitations, account-switch and
out-of-order responses, and leaving during route preparation. Two SwiftUI
screenshots are attached to the test result. Dispatch **Roam iOS Build** on this
branch to build, run all unit tests, and download the `roam-test-proof` artifact.
The screenshots use synthetic participants; they prove rendering, not live
multi-device connectivity or motivation.

## Student test before making effectiveness claims

With 3–5 students on two or more devices:

1. Open one invite, identify everyone at the starting line and each destination.
2. Start together, inspect the compact panel, pause one device, then resume.
   Late-join another account and end one person's run early. Check the crew sum,
   each personal recap, and that nobody else's contribution disappears.
3. Put one device offline for 45 seconds. Confirm last-seen state, a working
   personal timer, and convergence after reconnecting. Test relaunch/sign-out.
4. Ask what “km together” means and which distance advances their own journey.
   Record task completion, misunderstandings and perceived clutter.
5. Counterbalance a short solo session and a group session; ask about motivation,
   distraction and desire to repeat. Invite a later return session. Report the
   sample and observations honestly; positive comments alone do not establish
   better focus, persistence or retention.
