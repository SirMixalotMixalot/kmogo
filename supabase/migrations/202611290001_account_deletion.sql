begin;

-- Lets a signed-in user permanently delete their own account (App Store Review Guideline 5.1.1(v)).
-- Runs as the function owner so the app never needs an admin key. Only the caller's rows are touched.
create or replace function public.roam_delete_account()
returns void language plpgsql security definer set search_path = '' as $$
declare
    caller_id uuid := auth.uid();
begin
    if caller_id is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    delete from public.roam_friendships where caller_id in (requester_id, recipient_id);
    delete from public.roam_progress where user_id = caller_id;
    delete from public.roam_profiles where user_id = caller_id;
    -- Removes the login itself; Supabase cascades identities, sessions and refresh tokens.
    delete from auth.users where id = caller_id;
end;
$$;

revoke all on function public.roam_delete_account() from public, anon;
grant execute on function public.roam_delete_account() to authenticated;

notify pgrst, 'reload schema';
commit;
