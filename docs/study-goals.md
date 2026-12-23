# Study goals and reflection

A goal is optional and can be added or edited at any time during a session, from **Add goal** on the session screen. Nothing pops up at the start, and the group lobby has no goal field. If the last goal was marked Partly or Not yet, the sheet offers to continue it in one tap. Goals can be up to 200 characters. Group members set their own; invites do not transmit them.

The active goal persists with the run. Finished and early-ended runs offer Done,
Partly, or Not yet as an optional reflection. A response can be changed by opening
the session from history. Study history shows goals and results and can search them. Task completion does not change timer completion, distance,
coins, or friends' progress.

Goals and reflections stay in the existing device-local, per-account journey
cache. They are not added to Supabase progress snapshots or shared recap images.
Optional Codable fields keep pre-feature active runs and history readable.
Shared cards label virtual distance and logged study time.

## Validation

StudyGoalsTests covers persistence, legacy decoding, optional and long goals,
independence from timer credit, group invite privacy, and draft/account isolation.
Device review should include a long goal with large text, solo/group runs,
an early-ended run, changing a reflection from history, and all three share styles.
