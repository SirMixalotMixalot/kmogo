# What's new in Roam

For people who use the app. This covers a large batch of work: what changed, and why.

## Menus and look

- There are four tabs: **Study**, **Journey**, **Friends** and **You**. Each has one job, so it's easier to guess where something is.
- **Study** starts a session. **Journey** is your map. **Friends** is other people. **You** holds your history, profile, passport, account and settings.
- Buttons, cards and colours now match across the app. A screen's main action is the solid orange button.
- The app says "session" and "group" throughout.
- Large text and VoiceOver work better: rows stack instead of splitting words, and icon-only buttons have names.
- Questions such as ending a session or removing a friend now show both choices, including the way back.

## Starting a session

- Setup asks only for a starting city. You can change it in Settings until your first session or ride. Travel speed (pace) is in Settings too.
- After setup, Roam tries to point you at the nearest city, so your first session is one tap away.
- You pick a study time, not a running distance: 25, 45, 60, 90 minutes or your own. Roam remembers it.
- **Start studying** stays at the bottom of the screen.
- Before you choose a new city, you see the real route's distance and study time. The numbers in the city list are rough, because real roads can be much longer than a straight line.
- Explore (random) sessions are gone. You always head to a city.
- Routes no longer cross oceans or double back.
- Optional **Pomodoro breaks** for solo sessions, 25 and 5 minutes unless you change them.

## During a session

- The big number is what happens next: time to your break, time left on a break, or study time left.
- **Add goal** or edit it from the session screen. It no longer pops up when you start. If your last goal was "Partly" or "Not yet", you can continue it with one tap.
- A break lasts five minutes, and **+5 min** extends it. No study time counts until you tap **Resume**.
- Gentle vibrations mark key moments. You can turn them off.
- Your runner stays still unless you turn bouncing on, so it doesn't distract you.
- Street View shows only when there's something to see, and you can look around in it.
- In **Strict mode**, locking your phone usually no longer counts as leaving. It isn't exact: without a passcode asked for right away, a lock can still count, and unlocking straight into another app isn't noticed.
- The Lock Screen timer uses the app's colours.

## After a session

- The summary leads with how long you studied, then today's total, how far you moved, roughly what's left of the trip, and your coins.
- Your route map sits behind the summary when it can be loaded.
- One **Share** button, with Copy and Save beside it. Shared cards lead with study time and a city stamp.
- If you set a goal, say how it went. Your history shows goals and results, and you can search them.
- Arriving somewhere you've been says "Welcome back", and you can choose the next city right there.
- Tickets (the coin button on Study, or **Tickets** on Journey) explain what each one saves, why you can't buy one, and what a ride did. Prices and coin earning are unchanged.

## Study totals

- The Study tab shows **Today**, **This week** and **This month**. Tap them for your history.
- History has a chart by day, week or month. Breaks don't count, and neither do cheat-code sessions.

## Your name, photo and runner

- You have one name everywhere: your unique username. Without an account you're "Guest". Private nicknames are gone.
- Tap your picture on **You** to choose one of eight runners or a photo. Only you see the photo; Roam doesn't upload it.
- Your passport groups city badges by area. Passing through a city earns its stamp.

## Friends and the weekly board

- Friends and their places appear on the Journey map.
- Sharing your progress with friends is a switch on **You**. It starts off.
- Study together with up to 12 people. Lengths are in minutes, and everyone keeps their own route. Leaving is called **Leave group**, and history shows who was there.
- The **weekly board** ranks study time for the week, starting Monday 00:00 UTC. You're not on it until you join.
  - **Friends**: only accepted friends who also joined, with sharing on, can see you.
  - **Everyone**: a separate choice. Anyone who joins can see your username and study time. It shows the top 50. Touch and hold someone to hide and report them.
- Times come from each person's phone and could be faked, so treat the board as friendly.

## App blocking

- Roam now says blocking is off until you allow Screen Time access and choose apps.
- If you haven't set it up, Roam offers once when you tap Start, though not on your very first session.
- Fixed in code: blocking could stop working after Roam was closed and reopened, or unblock apps after a pause and resume. See below about testing.

## Time-lapse (experimental)

- Tap **Time-lapse** during a session to record a short, silent video of yourself. It only records when you ask.
- It pauses during breaks and when you leave Roam.
- The video stays on your phone, isn't backed up or uploaded, and is deleted after 14 days. You can save or share it first.

## Running on a Mac

- The iPhone app crashed as soon as it opened on a Mac. The cause was the system's plus/minus control, so on a Mac Roam now draws its own.

## What hasn't been tried on a real phone yet

- **App blocking while Roam is fully closed.** Check that apps stay blocked after you reopen Roam mid-session, and unlock when the session ends with Roam closed. If apps ever stay locked, open Roam to unlock them.
- **The time-lapse camera.** So far it has only run with a drawn demo picture in the simulator.
- **The whole app on a Mac.**

## Needs switching on

The **Everyone** board needs database migration `202612230002` applied. Until then the app shows the friends board only. See [weekly board](weekly-board.md).

## Known rough edge

If sharing is off, the weekly board tells you to turn it on in Friends. The switch is actually on **You**.
