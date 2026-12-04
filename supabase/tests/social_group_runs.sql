-- Privileged SQL session, after the migration. Fake users only; EVERYTHING rolls back.
begin;
do $$
begin
    if exists (select 1 from auth.users where id::text like '30000000-0000-4000-8000-0000000000%')
       or exists (select 1 from public.roam_group_sessions where id = '40000000-0000-4000-8000-000000000001') then
        raise exception 'Fixture IDs occupied; no fixtures were changed';
    end if;
end;
$$;
insert into auth.users(id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    select ('30000000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid,
        'authenticated', 'authenticated', 'roam-crew-' || i || '@example.invalid', '{}', '{}', now(), now()
    from generate_series(1, 13) i;
insert into public.roam_profiles(user_id, display_name)
    select ('30000000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid, 'Crew fixture ' || i
    from generate_series(1, 13) i;

do $$
declare
    host uuid := '30000000-0000-4000-8000-000000000001';
    peer uuid := '30000000-0000-4000-8000-000000000002';
    stranger uuid := '30000000-0000-4000-8000-000000000013';
    run_id uuid := '40000000-0000-4000-8000-000000000001';
    secret text := '0123456789abcdef0123456789abcdef';
    result jsonb;
    denied boolean;
    i integer;
begin
    if has_function_privilege('anon', 'public.roam_group_create(uuid,text,timestamptz,double precision,integer,text,text)', 'execute')
       or has_function_privilege('anon', 'public.roam_group_sync(uuid,text,text,text,double precision,text,text)', 'execute')
       or has_function_privilege('authenticated', 'public.roam_group_snapshot(uuid)', 'execute') then
        raise exception 'Private function exposed';
    end if;
    if not (select relrowsecurity from pg_class where oid = 'public.roam_group_sessions'::regclass)
       or not (select relrowsecurity from pg_class where oid = 'public.roam_group_members'::regclass) then
        raise exception 'RLS disabled';
    end if;

    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', '', true);
    denied := false;
    begin perform public.roam_group_create(run_id, secret, now() + interval '1 minute', 5, 360, 'A', 'B');
    exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'Signed-out creation allowed'; end if;

    perform set_config('request.jwt.claim.sub', host::text, true);
    denied := false;
    begin perform public.roam_group_create(run_id, secret, now() - interval '1 minute', 5, 360, 'A', 'B');
    exception when invalid_parameter_value then denied := true; end;
    if not denied then raise exception 'Past start allowed'; end if;
    denied := false;
    begin perform public.roam_group_create(run_id, 'guessable', now() + interval '1 minute', 5, 360, 'A', 'B');
    exception when invalid_parameter_value then denied := true; end;
    if not denied then raise exception 'Weak invite allowed'; end if;
    result := public.roam_group_create(run_id, secret, now() + interval '1 minute', 5, 360, 'Waterloo', 'Toronto');
    if jsonb_array_length(result->'members') <> 1 or result->'session'->>'host_id' <> host::text then
        raise exception 'Host roster incorrect';
    end if;
    if result::text like '%' || secret || '%' or result::text like '%example.invalid%' then
        raise exception 'Secret or email leaked';
    end if;

    denied := false;
    begin perform * from public.roam_group_sessions;
    exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'Direct session reads allowed'; end if;
    denied := false;
    begin update public.roam_group_members set status = 'finished';
    exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'Direct member writes allowed'; end if;

    perform set_config('request.jwt.claim.sub', peer::text, true);
    denied := false;
    begin perform public.roam_group_sync(run_id, repeat('0',32), 'join', 'ready', 0, 'A', 'B');
    exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'Wrong token joined'; end if;
    denied := false;
    begin perform public.roam_group_sync(run_id, secret, 'pulse', 'running', 1, 'A', 'B');
    exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'Nonmember heartbeat allowed'; end if;
    result := public.roam_group_sync(run_id, secret, 'join', 'ready', 0, 'Vancouver', 'Victoria');
    result := public.roam_group_sync(run_id, secret, 'join', 'running', 900, 'A', 'B');
    if jsonb_array_length(result->'members') <> 2 then raise exception 'Duplicate membership'; end if;
    if (select (m->>'study_seconds')::float8 from jsonb_array_elements(result->'members') m where m->>'user_id' = peer::text) <> 0 then
        raise exception 'Join awarded credit';
    end if;
    result := public.roam_group_sync(run_id, secret, 'pulse', 'running', 9999, 'Vancouver', 'Victoria');
    if (select (m->>'study_seconds')::float8 from jsonb_array_elements(result->'members') m where m->>'user_id' = peer::text) <> 0 then
        raise exception 'Pre-start credit awarded';
    end if;
    denied := false;
    begin perform public.roam_group_sync(run_id, secret, 'pulse', 'running', 'NaN'::float8, 'A', 'B');
    exception when invalid_parameter_value then denied := true; end;
    if not denied then raise exception 'Nonfinite credit accepted'; end if;
    denied := false;
    begin perform public.roam_group_sync(run_id, secret, null, 'running', 0, 'A', 'B');
    exception when invalid_parameter_value then denied := true; end;
    if not denied then raise exception 'Null action accepted'; end if;

    execute 'reset role';
    update public.roam_group_sessions set starts_at = now() - interval '10 minutes', ends_at = now() + interval '20 minutes'
        where id = run_id;
    update public.roam_group_members set joined_at = now() - interval '10 minutes' where session_id = run_id and user_id = host;
    update public.roam_group_members set joined_at = now() - interval '2 minutes' where session_id = run_id and user_id = peer;
    execute 'set local role authenticated';
    result := public.roam_group_sync(run_id, secret, 'pulse', 'running', 9999, 'Vancouver', 'Victoria');
    if (select (m->>'study_seconds')::float8 from jsonb_array_elements(result->'members') m where m->>'user_id' = peer::text) <> 120 then
        raise exception 'Late join credited time before membership';
    end if;
    result := public.roam_group_sync(run_id, secret, 'pulse', 'paused', 120, 'Vancouver', 'Victoria');
    result := public.roam_group_sync(run_id, secret, 'leave', 'left', 0, 'Vancouver', 'Victoria');
    result := public.roam_group_sync(run_id, secret, 'pulse', 'running', 600, 'Vancouver', 'Victoria');
    if (select m->>'status' from jsonb_array_elements(result->'members') m where m->>'user_id' = peer::text) <> 'left'
       or (select (m->>'study_seconds')::float8 from jsonb_array_elements(result->'members') m where m->>'user_id' = peer::text) <> 120 then
        raise exception 'Leaving lost credit or late heartbeat revived member';
    end if;
    if (select (m->>'study_seconds')::float8 from jsonb_array_elements(result->'members') m where m->>'user_id' = host::text) <> 0 then
        raise exception 'Peer changed host credit';
    end if;
    for i in 3..12 loop
        perform set_config('request.jwt.claim.sub', '30000000-0000-4000-8000-' || lpad(i::text,12,'0'), true);
        result := public.roam_group_sync(run_id, secret, 'join', 'ready', 0, 'City', 'Destination');
    end loop;
    perform set_config('request.jwt.claim.sub', stranger::text, true);
    denied := false;
    begin perform public.roam_group_sync(run_id, secret, 'join', 'ready', 0, 'A', 'B');
    exception when invalid_parameter_value then denied := true; end;
    if not denied then raise exception 'Capacity exceeded'; end if;

    perform set_config('request.jwt.claim.sub', peer::text, true);
    perform public.roam_delete_account();
    execute 'reset role';
    if exists (select 1 from public.roam_group_members where user_id = peer)
       or not exists (select 1 from public.roam_group_sessions where id = run_id) then
        raise exception 'Member deletion did not cascade correctly';
    end if;
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', host::text, true);
    perform public.roam_delete_account();
    execute 'reset role';
    if exists (select 1 from public.roam_group_sessions where id = run_id)
       or exists (select 1 from public.roam_group_members where session_id = run_id)
       or not exists (select 1 from auth.users where id = stranger) then
        raise exception 'Host deletion affected incorrect rows';
    end if;
end;
$$;
select 'PASS: crew permissions, invite access, capacity, credit bounds, terminal states and deletion cascades; fixtures rolled back' as result;
rollback;
