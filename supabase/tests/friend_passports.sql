-- Run in a privileged SQL session after the migration. All fake fixtures roll back.
begin;
do $$
begin
    if exists (select 1 from auth.users where id::text like '50000000-0000-4000-8000-00000000000%')
        or exists (select 1 from public.roam_profiles where username in ('zzt_pass_alice','zzt_pass_bob','zzt_pass_cara')) then
        raise exception 'Fixture identities occupied; no fixtures were changed';
    end if;
end;
$$;
insert into auth.users(id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    select ('50000000-0000-4000-8000-' || lpad(i::text,12,'0'))::uuid,
        'authenticated','authenticated','roam-passport-' || i || '@example.invalid','{}','{}',now(),now()
    from generate_series(1,3) i;
insert into public.roam_profiles(user_id, display_name, username, share_progress) values
    ('50000000-0000-4000-8000-000000000001','Passport Alice','zzt_pass_alice',true),
    ('50000000-0000-4000-8000-000000000002','Passport Bob','zzt_pass_bob',true),
    ('50000000-0000-4000-8000-000000000003','Passport Cara','zzt_pass_cara',true);
insert into public.roam_progress(user_id, study_seconds, virtual_km, city_ids) values
    ('50000000-0000-4000-8000-000000000002',3600,10,array['waterloo','toronto','montreal']);
do $$
declare
    alice uuid := '50000000-0000-4000-8000-000000000001';
    bob uuid := '50000000-0000-4000-8000-000000000002';
    cara uuid := '50000000-0000-4000-8000-000000000003';
    link_id uuid;
    row_data record;
    denied boolean;
begin
    if has_function_privilege('anon','public.roam_get_passport(text,uuid)','execute') then
        raise exception 'Anonymous passport access enabled';
    end if;
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub','',true);
    denied := false;
    begin perform public.roam_get_passport('zzt_pass_bob');
    exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'Signed-out passport access allowed'; end if;
    perform set_config('request.jwt.claim.sub',alice::text,true);
    if exists(select 1 from public.roam_get_passport('zzt_pass_bob')) then raise exception 'Stranger access allowed'; end if;
    if exists(select 1 from public.roam_get_passport(null,bob)) then raise exception 'UUID lookup bypassed friendship'; end if;
    if exists(select 1 from public.roam_progress where user_id = bob) then raise exception 'Direct passport data leaked'; end if;
    denied := false;
    begin insert into public.roam_progress(user_id, city_ids) values (bob, array['ottawa'])
        on conflict(user_id) do update set city_ids = excluded.city_ids;
    exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'Another user overwrote a passport'; end if;
    execute 'reset role';
    insert into public.roam_friendships(requester_id,recipient_id) values(alice,bob) returning id into link_id;
    execute 'set local role authenticated';
    if exists(select 1 from public.roam_get_passport('zzt_pass_bob')) then raise exception 'Pending request access allowed'; end if;
    execute 'reset role';
    update public.roam_friendships set accepted_at = now() where id = link_id;
    execute 'set local role authenticated';
    select * into row_data from public.roam_get_passport(' @ZZT_PASS_BOB ');
    if row_data.city_ids is distinct from array['waterloo','toronto','montreal'] or row_data.study_seconds <> 3600 then
        raise exception 'Accepted friend passport incorrect';
    end if;
    select * into row_data from public.roam_get_passport(null,bob);
    if row_data.city_ids is distinct from array['waterloo','toronto','montreal'] then raise exception 'UUID passport incorrect'; end if;
    perform set_config('request.jwt.claim.sub',cara::text,true);
    if exists(select 1 from public.roam_get_passport('zzt_pass_bob')) then raise exception 'Unrelated account access allowed'; end if;
    perform set_config('request.jwt.claim.sub',bob::text,true);
    update public.roam_profiles set share_progress = false where user_id = bob;
    select * into row_data from public.roam_get_passport('zzt_pass_bob');
    if row_data.city_ids is null then raise exception 'Owner cannot read own private passport'; end if;
    perform set_config('request.jwt.claim.sub',alice::text,true);
    select * into row_data from public.roam_get_passport('zzt_pass_bob');
    if row_data.city_ids is not null or row_data.study_seconds is not null or row_data.virtual_km is not null then
        raise exception 'Sharing opt-out leaked passport';
    end if;
    execute 'reset role';
    update public.roam_profiles set share_progress = true where user_id = bob;
    delete from public.roam_friendships where id = link_id;
    execute 'set local role authenticated';
    if exists(select 1 from public.roam_get_passport('zzt_pass_bob')) then raise exception 'Removed friend retains access'; end if;
    perform set_config('request.jwt.claim.sub',bob::text,true);
    update public.roam_progress set city_ids = null where user_id = bob;
    select * into row_data from public.roam_get_passport('zzt_pass_bob');
    if row_data.city_ids is not null then raise exception 'Legacy state incorrect'; end if;
    update public.roam_progress set city_ids = '{}' where user_id = bob;
    select * into row_data from public.roam_get_passport('zzt_pass_bob');
    if row_data.city_ids is distinct from '{}'::text[] then raise exception 'Empty collection incorrect'; end if;
    denied := false;
    begin update public.roam_progress set city_ids = array_fill('waterloo'::text,array[129]) where user_id = bob;
    exception when check_violation then denied := true; end;
    if not denied then raise exception 'Unbounded collection allowed'; end if;
    perform public.roam_delete_account();
    execute 'reset role';
    if exists(select 1 from public.roam_progress where user_id = bob) then raise exception 'Deleted account passport remains'; end if;
end;
$$;
select 'PASS: private friend passports, acceptance, sharing opt-out, removal, ownership, legacy/empty data, size bounds and account deletion; fixtures rolled back' as result;
rollback;
