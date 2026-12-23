# Design guide

For whoever changes the app next. Everything here is defined in
[`Roam/Views/DesignSystem.swift`](../Roam/Views/DesignSystem.swift). Screens pick a
role from it instead of a number or a colour, so buttons that do the same job
don't drift apart.

## Colours (`Theme`)

| Name | Light / dark | Use it for |
|---|---|---|
| `orange` | `#FF6B2B` | The trail: route lines, progress bars, charts, the runner's ring. Too light for text or to sit behind it |
| `action` | `#CC4208` | Filled buttons and selected choices, with white text |
| `accent` | `#B23A07` / `#FF9466` | Tappable text and icons; the app tint |
| `accentSoft` | `#FBE4D8` / `#43261A` | Behind accent text: secondary buttons, gentle highlights |
| `friend` | `#1F6F78` / `#6EC5CE` | Other people |
| `friendPin` | `#1F6F78` | Friend markers on a map (white pins need the darker one) |
| `ahead` | `#6B625B` | The road still ahead |
| `success` | `#256B42` / `#7BD39B` | Something done or reached |
| `danger` | `#B3261E` / `#FF8A80` | Errors and destructive actions |
| `coin` | `#B07400` / `#FFC94D` | The coin symbol |
| `page` | warm `#FAF5EF` / system grouped black | Behind every screen |
| `card` | system secondary grouped background | Cards and floating panels |
| `night`, `dusk` | dark blues | Backgrounds for share cards and sticker previews |

The Live Activity is a separate target and copies the dark values by hand in
`RoamWidgets/RoamRunLiveActivity.swift`. Change both together.

## Corners (`Radius`)

| Size | Points | Shape | For |
|---|---|---|---|
| `control` | 28 | `.control` | Full-width buttons |
| `surface` | 24 | `.surface` | Cards, maps, floating panels |
| `inset` | 12 | `.inset` | Things inside a card: choices, thumbnails, icon tiles |

## Buttons

| Style | Looks like | Use it for |
|---|---|---|
| `.primaryAction` | Full width, filled `action`, 56 pt or taller | The one main action on a screen |
| `.secondaryAction` | Same shape and height, `accentSoft` | Other full-width actions |
| `.smallAction` | Small capsule with a 44 pt touch area | A button beside other content: Change city, Accept. `.smallAction(prominent: true)` fills it, as on ticket prices |
| `.mapControl` | 44 pt round button; `isOn` fills it | Buttons on a map |

Give a destructive button `role: .destructive`; the secondary and small styles turn
it `danger`. Inside a list or form, add `.primaryActionRow()` so a full-width button
fills the row. For a main button that must stay in reach, use `.bottomAction { }`
(defined in `StudyView.swift`).

## Cards and page

- `.card()`: the standard card (16 pt padding, full width, `surface` corners).
- `.mapPanel()`: a solid card with a shadow, for anything floating over a map.
- `.roamPage()`: the page colour behind a scroll view, list or form.

## Headings and rows

- `.sectionTitle()`: a heading above a group. It is marked as a header for VoiceOver.
- `TitledSection("...")`: a list section with that heading.
- `.cardTitle()`: the larger title inside a card, such as the destination.
- `RowLabel`: a list row with an accent icon and plain text.

## Choice chips

`ChoiceChip` is one option in a short row, such as session length or how a goal
went. Selected chips fill with `action`. Wrap it in a plain button and add the
`.isSelected` accessibility trait. An unselected chip is card-coloured, so give it
an outline if it sits on a card. For switching views (Day / Week / Month, Friends /
Everyone) the app uses a segmented picker.

## Don't

- Don't type a colour, corner size or one-off button look into a screen.
- Don't put two primary buttons on one screen.
- Don't use `orange` for text or behind it.
- Don't use `friend` teal for yourself, or orange for someone else.
- Don't use the system `Stepper`; use `SafeStepper`, which doesn't crash on a Mac.
- Don't lay stats side by side by hand; `StatTiles` stacks them at large text sizes.

## The four tabs

| Tab | What belongs there |
|---|---|
| **Study** | Starting a session: study totals, destination, length, Pomodoro, app blocking, group session, Start. Coins open Tickets |
| **Journey** | The map (your trail, the road ahead, cities, friends), Change city, Tickets, Passport |
| **Friends** | Requests, the weekly board, your friends, finding more. A badge counts incoming requests |
| **You** | Photo or runner, lifetime numbers, sign in, study history, username and sharing, passport, account, settings |

A running session, its summary and the group lobby cover the tabs full screen.
