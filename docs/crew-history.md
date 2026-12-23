# Group routes, leaving and attendance

The app calls these group sessions; code and database names say "crew".

The group shares its start/end time and combined contribution. Each person follows their own chosen city route; neither joining nor the host's route can teleport another person. There is no new random Explore fallback. Choose a personal destination in the lobby if none is set, then join for the remaining time.

An interrupted sign-in invite waits until username setup is complete. The last verified handle is cached with that account's local journey so an ordinary offline relaunch does not lock an existing user out of their study timer. It is never reused for a different account.

Leaving is labelled **Leave group**, including the confirmation. It ends only that person's participation and retains their logged minutes/distance. Other members keep studying. Existing final-contribution retries remain durable across network outages.

The session recap/history saves known group members, public handles, contributed study seconds and terminal states. Only explicit `left` means Left early. A stale/missing final update reads Result not received. Updating a roster does not mutate ActiveRun or emit another heartbeat. Study goals and invitation tokens are not stored in attendance or PNGs.

Opening a session refreshes recent attendance using the membership-only `roam_group_history` RPC. People who left remain authorized; strangers and anonymous clients cannot read it. Server access is limited to seven days, consistent with existing opportunistic group cleanup. Local saved attendance remains available afterward and offline; if a final result was never received, the app cannot reconstruct it. This is local history, not cross-device session backup.

## Release checks

Apply `202612090002_group_history.sql` after `202612090001_public_usernames.sql`. PostgreSQL CI checks member/leaver access, outsider denial and absence of invite secrets. Simulator regressions cover unknown versus explicit left status, saved history, delayed updates, unchanged personal credit and roster updates that cannot cause a publish loop. Rendering attachments include normal and large Dynamic Type.

On two signed iPhones, start from different cities, join the same group, pause one, leave one early, and confirm the other timer continues. Reopen both session histories after the shared deadline, then in airplane mode. Verify actual participants/outcomes, one durable final upload after reconnect, and unchanged personal study credit. Older records without a roster show an honest fallback.
