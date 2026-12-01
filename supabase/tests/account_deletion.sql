-- Run after the migration in a privileged SQL session. All fixtures and changes roll back.
begin;
do $$
begin
    if exists (select 1 from auth.users where id in (
        '20000000-0000-4000-8000-000000000001'::uuid,
        '20000000-0000-4000-8000-000000000002'::uuid)) then
        raise exception 'Fixture IDs are already occupied; no fixtures were changed';
    end if;
end;
$$;
insert into auth.users(id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at) values
    ('20000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'roam-delete-a@example.invalid', '{}', '{}', now(), now()),
    ('20000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'roam-delete-b@example.invalid', '{}', '{}', now(), now());
insert into public.roam_profiles(user_id, display_name) values
    ('20000000-0000-4000-8000-000000000001', 'Delete Alice'),
    ('20000000-0000-4000-8000-000000000002', 'Delete Bob');
insert into public.roam_progress(user_id, study_seconds, virtual_km, virtual_latitude, virtual_longitude) values
    ('20000000-0000-4000-8000-000000000001', 1800, 5, 43.5, -80.5),
    ('20000000-0000-4000-8000-000000000002', 3600, 12, 43.5, -80.5);

do $$
declare
    alice uuid := '20000000-0000-4000-8000-000000000001';
    bob uuid := '20000000-0000-4000-8000-000000000002';
    denied boolean;
begin
    if has_function_privilege('anon', 'public.roam_delete_account()', 'execute') then
        raise exception 'Anonymous account deletion is enabled';
    end if;

    insert into public.roam_friendships(requester_id, recipient_id, accepted_at) values (alice, bob, now());

    -- Signed-out callers cannot delete anything.
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', '', true);
    denied := false;
    begin perform public.roam_delete_account();
    exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'Signed-out deletion was allowed'; end if;

    -- Alice deletes her account.
    perform set_config('request.jwt.claim.sub', alice::text, true);
    perform public.roam_delete_account();
    execute 'reset role';

    if exists (select 1 from auth.users where id = alice) then raise exception 'Auth user remains'; end if;
    if exists (select 1 from public.roam_profiles where user_id = alice) then raise exception 'Profile remains'; end if;
    if exists (select 1 from public.roam_progress where user_id = alice) then raise exception 'Progress remains'; end if;
    if exists (select 1 from public.roam_friendships where alice in (requester_id, recipient_id)) then
        raise exception 'Friendship remains';
    end if;

    -- Bob is untouched.
    if not exists (select 1 from auth.users where id = bob)
       or not exists (select 1 from public.roam_profiles where user_id = bob)
       or not exists (select 1 from public.roam_progress where user_id = bob) then
        raise exception 'Another user was affected';
    end if;
end;
$$;
rollback;
