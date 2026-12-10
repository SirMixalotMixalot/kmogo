# One public username

Account creation asks for a unique handle rather than a real name. The signup trigger reserves that handle atomically with the account, including when email confirmation is pending. The availability check is advisory; the unique database index handles concurrent claims. If another request wins a race, retrying reports that the handle is taken. No username is derived from an email address.

Existing accounts without a handle must choose one after signing in. Their saved progress is retained. A nickname in Settings is optional and local to the device; account refresh no longer uploads it. Public profile, search, friends, passports, group snapshots and new invitations use handles. Old client writes cannot restore a private name to `roam_profiles.display_name`; its compatibility field is canonicalized by a trigger. Owner-only table policies remain in force. Existing Auth metadata is not a public profile.

New PNGs use generic crew wording so exporting an older recap cannot expose its stored host name. Existing exported files cannot be recalled.

## Deployment and verification

Apply `supabase/migrations/202612090001_public_usernames.sql` **before distributing this app update**. It preserves the previous RPC signatures and supports older clients. Do not apply the CI fixtures to Supabase; they only construct an empty, disposable test database.

CI checks all migrations and transactional SQL tests in PostgreSQL 17, with an Auth schema stub. This verifies SQL syntax, access policies and Roam's trigger/RPC rules; it does not replace a real Supabase email-signup test. Before release, create two throwaway accounts with the same handle (including uppercase), confirm one email, sign in on a second device, and check the old-account username gate. Delete those test accounts afterward. Ensure an unfinished old group invite remains safe to open.

The boolean availability RPC accepts a supplied public handle only. It never returns an account identifier, email or private name. No unverified account or private name is copied to another user.
