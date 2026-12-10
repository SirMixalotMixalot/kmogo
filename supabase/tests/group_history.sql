begin;
insert into auth.users(id, raw_user_meta_data) values
    ('70000000-0000-4000-8000-000000000001', '{"roam_username":"zzt_history_a"}'),
    ('70000000-0000-4000-8000-000000000002', '{"roam_username":"zzt_history_b"}'),
    ('70000000-0000-4000-8000-000000000003', '{"roam_username":"zzt_history_c"}');
do $$
declare
    a uuid := '70000000-0000-4000-8000-000000000001';
    b uuid := '70000000-0000-4000-8000-000000000002';
    c uuid := '70000000-0000-4000-8000-000000000003';
    group_id uuid := '70000000-0000-4000-8000-000000000010';
    denied boolean := false;
    result jsonb;
begin
    if has_function_privilege('anon','public.roam_group_history(uuid)','execute') then
        raise exception 'Anonymous history access enabled';
    end if;
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', a::text, true);
    perform public.roam_group_create(group_id, repeat('b',32), now()+interval '1 minute', 5, 360,'Waterloo','Toronto');
    perform set_config('request.jwt.claim.sub', b::text, true);
    perform public.roam_group_sync(group_id,repeat('b',32),'join','ready',0,'Vancouver','Whistler');
    perform public.roam_group_sync(group_id,repeat('b',32),'leave','left',0,'Vancouver','Whistler');
    result := public.roam_group_history(group_id);
    if jsonb_array_length(result->'members') <> 2 or result::text not like '%left%' then
        raise exception 'Leaver cannot read known attendance';
    end if;
    if result::text like '%token_hash%' or result::text like '%invite_code%' then raise exception 'History exposed secrets'; end if;
    perform set_config('request.jwt.claim.sub', c::text, true);
    begin perform public.roam_group_history(group_id); exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'Nonmember could read history'; end if;
    execute 'reset role';
end;
$$;
rollback;
