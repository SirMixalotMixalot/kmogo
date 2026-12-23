# Weekly board

Friends > Weekly board ranks this week's logged study time. It is off until
someone joins, and covers accepted friends only. Global and country rankings wait
until study credit is owned by the server and people choose a country themselves.

## Who can see whom

- Nobody is on the board until they join. Before joining, you can't see who has.
- After joining you always see yourself. A friend appears while the friendship is
  accepted, they have joined, and **Share progress with accepted friends** is on.
- Leaving deletes your entry, so friends stop seeing you on their next load.
  Turning off progress sharing or removing the friend has the same effect.
- Your phone sends one number, the week's total. Sessions and goals stay on it.

## The week and the ranking

A week is Monday 00:00 UTC to the next Monday, the same for everyone. The screen
shows the dates and the reset in local time. Only study time counts; virtual
distance isn't shown. Times are ranked in whole minutes, as displayed, so equal
times share a rank and the next rank is skipped (1, 2, 2, 4). People with less than
a minute are listed without a rank.

The total comes from saved runs, so it changes when a run ends, not during one:

- A run counts from its start for as long as was actually studied, without breaks.
- A run that crosses the reset is split there. Its later part counts for the new
  week. The earlier part belongs to the week that just closed, which is no longer
  shown or accepted.
- Saved runs don't record when a break was taken. Study time is placed straight
  after the start, so a break near the reset can only move time to the earlier week.
- Overlapping runs count once, and nothing past the current time counts.
- Time-warped, instantly finished and sample runs from the cheat menu don't count.
  Ones saved before this version carry no mark, so they can't be recognised and do.

## What the server checks

`roam_report_weekly_study` refuses any week but the current one, negative values,
and more seconds than the week has had. Up to ten minutes over is trimmed instead,
for a phone clock that runs fast. Within a week the highest report stands, so a
second or reinstalled device can't lower the total. **Reset all progress** doesn't
lower it either, and its dialog says so. Leaving and rejoining clears it.

Each request to join, leave or report names the account it is for. The server refuses
it if someone else is signed in by the time it arrives. The week is sent as a UTC
calendar date and returned in UTC, so the database's time zone doesn't matter.

**This does not prove anyone studied.** The phone reports the number. A modified app,
a direct API call or a changed clock can claim any amount up to the time elapsed
since Monday. Two devices on one account aren't added together. Fixing either needs
the server to own study sessions.

## Rollout and checks

Apply `supabase/migrations/202612230001_weekly_friends_board.sql`. It adds one table
and new functions, and changes nothing that older app versions use. If a new app
runs before the migration, Friends hides the board and everything else works. The
migration gives up after three seconds if a table is busy; run it again if so.

To withdraw the feature, drop the five functions and `roam_weekly_board_members`;
the app then hides it again.

`supabase/tests/weekly_friends_board.sql` checks access, ties, limits, leaving and
the reset in three time zones, and rolls back. `WeeklyBoardTests` covers the app side. Before release,
check on two phones: join on both, finish a run, compare, then leave on one.
