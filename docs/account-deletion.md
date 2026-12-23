# Account deletion

App Store Review Guideline 5.1.1(v) requires apps that support account creation to
let people delete their account from inside the app.

You > Account > Delete account asks for confirmation, then calls the `roam_delete_account`
RPC. The function runs as its owner, so the app never ships an admin key. It only
touches the caller's own rows:

- every friendship where the caller is the requester or recipient
- the weekly board entry, reports by or about the caller on Everyone, and any removal from it
- their `roam_progress` and `roam_profiles` rows (including the username)
- their `auth.users` row, which cascades identities, sessions and refresh tokens

After the server confirms, the app signs out locally, switches back to the guest
journey and deletes that account's journey cache (`roam-account-<id>.json`). The
guest journey on the device is left alone. Deletion is disabled during a session. If
the request fails, the user stays signed in and sees the error.

## Backend rollout and checks

Apply `supabase/migrations/202611290001_account_deletion.sql` before shipping an app
build with the button. Older builds are unaffected.

Run `supabase/tests/account_deletion.sql` in a privileged SQL session after the
migration. It uses reserved test UUIDs and `.invalid` emails and rolls back. It
checks that anonymous and signed-out callers are refused, that every row for the
deleted user is gone, and that another user's data is untouched.

Device check: create a throwaway account, add a friend, delete it, confirm the
friend no longer lists you, and confirm signing in with the old password fails.
