# Weekly board

Friends > Weekly board ranks this week's logged study time. It has two parts,
**Friends** and **Everyone**. Both are off until someone joins, and each is its own
choice. Country rankings wait until people can choose a country themselves.

The app's owner decided to add Everyone on 23 December 2026. Study time is still
reported by phones and can be faked, so neither board should carry prizes.

## Who can see whom: Friends

- Nobody is on the board until they join. Before joining, you can't see who has.
- After joining you always see yourself. A friend appears while the friendship is
  accepted, they have joined, and **Share progress with accepted friends** is on.
- Leaving deletes your entry, so friends stop seeing you on their next load.
  Turning off progress sharing or removing the friend has the same effect.
- Your phone sends one number, the week's total. Sessions and goals stay on it.

## Who can see whom: Everyone

People who joined the friends board were promised that only accepted friends see them.
They stay friends-only until they join Everyone themselves
(`roam_weekly_board_members.everyone_since` is null).

- Tapping **Join Everyone** first says what is shared: your username and this week's
  study time, to anyone in Roam who joins. Nothing is sent before you confirm.
- Joining needs a username and also joins the friends board. **Share progress with
  accepted friends** doesn't apply to Everyone.
- People who haven't joined see nothing about who has.
- Leaving Everyone keeps you on the friends board. Leaving the friends board leaves
  both, and rejoining it doesn't bring Everyone back.
- It shows this week's top 50, plus your own rank if you are further down. People with
  less than a minute aren't listed, except to themselves.
- A total above 16 hours for each UTC day of the week so far is hidden from others. The
  person still sees it, with the reason. The friends board has no such limit.

### Hide and report

Touch and hold a row, or use the VoiceOver action. After a confirmation, the two people
stop seeing each other on Everyone and a report is saved. Friendships and the friends
board don't change. Hidden people are left out before ranking, so ranks can differ
slightly between people and no gap shows that someone is missing. Each person can
report 20 new people a day. The app has no undo.

Nobody is notified of a report, so check them regularly in the Supabase SQL editor:

```sql
select reported_id, username, study_minutes, count(*) over (partition by reported_id) as reports, created_at
from public.roam_weekly_everyone_reports order by created_at desc;
```

The name and minutes are from the time of the report. To take someone off Everyone:

```sql
insert into public.roam_weekly_everyone_removals(user_id) values ('<reported_id>');
```

They keep the friends board and can't rejoin Everyone until that row is deleted. After
that they have to join again themselves. Deleting an account deletes its reports and any
removal with it, so someone who signs up again starts fresh. To undo a mistaken hide, delete its report row.

## The week and the ranking

A week is Monday 00:00 UTC to the next Monday, the same for everyone. The screen
shows the dates and the reset in local time. Only study time counts; virtual
distance isn't shown. Times are ranked in whole minutes, as displayed, so equal
times share a rank and the next rank is skipped (1, 2, 2, 4). On the friends board,
people with less than a minute are listed without a rank.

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
since Monday, or up to the 16-hour limit on Everyone. Two devices on one account aren't added together. Fixing either needs
the server to own study sessions.

## Rollout and checks

Apply `supabase/migrations/202612230001_weekly_friends_board.sql`, then
`202612230002_weekly_everyone_board.sql`. They only add to the database and change
nothing that older app versions use. If a new app runs before the first, Friends hides
the board. If only the second is missing, just Everyone is hidden. Everything else works.
A migration gives up after three seconds if a table is busy; run it again if so.

To withdraw Everyone only, drop `roam_weekly_everyone()`; the app then hides it and
the friends board carries on. To withdraw the whole feature, drop every function and
table that the two migrations add.

`supabase/tests/weekly_friends_board.sql` checks access, ties, limits, leaving and
the reset in three time zones, and rolls back. `weekly_everyone_board.sql` does the same
for Everyone, with hiding, reports and removals. `WeeklyBoardTests` covers the app side.
Before release, check on two phones whose accounts aren't friends: join Everyone on both,
finish a run, compare, hide one from the other, then leave on one.
