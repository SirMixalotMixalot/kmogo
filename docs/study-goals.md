# Study goals and reflection

Solo setup and the group lobby accept an optional goal of up to 200 characters.
Group members set their own goals; invites do not transmit them. Starting a run
clears its draft, and account changes/reset clear unsaved drafts.

The active goal persists with the run. Finished and early-ended runs offer Done,
Partly, or Not yet as an optional reflection. A response can be changed by opening
the run from history. Task completion does not change timer completion, distance,
coins, or friends' progress.

Goals and reflections stay in the existing device-local, per-account journey
cache. They are not added to Supabase progress snapshots or shared recap images.
Optional Codable fields keep pre-feature active runs and history readable.
Recaps explicitly label virtual distance and logged study time.

## Validation

StudyGoalsTests covers persistence, legacy decoding, optional and long goals,
independence from timer credit, group invite privacy, and draft/account isolation.
Device review should include a long goal with large text, solo/explore/group runs,
an early-ended run, changing a reflection from history, and all three share styles.
