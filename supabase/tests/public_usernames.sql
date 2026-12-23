-- Disposable fixtures; every change rolls back. Run with ON_ERROR_STOP=1.
begin;
insert into auth.users(id, raw_user_meta_data) values
    ('60000000-0000-4000-8000-000000000001', '{"roam_username":"zzt_private_a"}'),
    ('60000000-0000-4000-8000-000000000002', '{"roam_username":"zzt_private_b"}');

do $$
declare
    a uuid := '60000000-0000-4000-8000-000000000001';
    b uuid := '60000000-0000-4000-8000-000000000002';
    denied boolean := false;
    payload text;
    group_id uuid := '60000000-0000-4000-8000-000000000010';
begin
    if public.roam_username_available('zzt_private_a') then raise exception 'Signup did not reserve handle'; end if;
    begin
        insert into auth.users(id, raw_user_meta_data) values
            ('60000000-0000-4000-8000-000000000003', '{"roam_username":"ZZT_PRIVATE_A"}');
    exception when unique_violation then denied := true; end;
    if not denied then raise exception 'Case-insensitive signup duplicate accepted'; end if;
    if exists(select 1 from auth.users where id = '60000000-0000-4000-8000-000000000003') then
        raise exception 'Failed signup left a partial account';
    end if;
    update public.roam_profiles set display_name = 'Private Legal Name', share_progress = true where user_id = b;
    if (select display_name from public.roam_profiles where user_id = b) <> '@zzt_private_b' then
        raise exception 'Old client could republish private name';
    end if;
    insert into public.roam_friendships(requester_id, recipient_id, accepted_at) values(a, b, now());
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', a::text, true);
    if exists (select 1 from public.roam_profiles where user_id = b) then raise exception 'Other profile table exposed'; end if;
    select row_to_json(p)::text into payload from public.roam_get_profile('zzt_private_b') p;
    if payload not like '%@zzt_private_b%' or payload like '%Private Legal Name%' then raise exception 'Profile leaked name'; end if;
    select row_to_json(p)::text into payload from public.roam_get_passport('zzt_private_b') p;
    if payload like '%Private Legal Name%' then raise exception 'Passport leaked name'; end if;
    if exists(select 1 from public.roam_list_friends() where display_name <> '@zzt_private_b') then
        raise exception 'Legacy friends returned private identity';
    end if;
    payload := public.roam_group_create(group_id, repeat('a',32), now()+interval '1 minute', 5, 360, 'Waterloo','Toronto')::text;
    if payload not like '%@zzt_private_a%' or payload like '%Private Legal Name%' then raise exception 'Crew leaked name'; end if;
    execute 'reset role';
end;
$$;
rollback;
