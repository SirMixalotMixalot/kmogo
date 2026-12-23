-- Run in a privileged SQL session after the migration. All fake fixtures roll back.
begin;
do $$
begin
    if exists (select 1 from auth.users where id::text like '60000000-0000-4000-8000-00000000000%')
        or exists (select 1 from public.roam_profiles where username like 'zzt\_week\_%') then
        raise exception 'Fixture identities occupied; no fixtures were changed';
    end if;
end;
$$;
insert into auth.users(id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    select ('60000000-0000-4000-8000-' || lpad(i::text,12,'0'))::uuid,
        'authenticated','authenticated','roam-week-' || i || '@example.invalid','{}','{}',now(),now()
    from generate_series(1,5) i;
insert into public.roam_profiles(user_id, display_name, username, share_progress) values
    ('60000000-0000-4000-8000-000000000001','Alice','zzt_week_alice',true),
    ('60000000-0000-4000-8000-000000000002','Bob','zzt_week_bob',true),
    ('60000000-0000-4000-8000-000000000003','Cara','zzt_week_cara',true),
    ('60000000-0000-4000-8000-000000000004','Dan','zzt_week_dan',true),
    ('60000000-0000-4000-8000-000000000005','Eve','zzt_week_eve',true);
-- Bob and Cara are Alice's friends (either direction), Dan is pending, Eve is a stranger.
insert into public.roam_friendships(requester_id, recipient_id, accepted_at) values
    ('60000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000002',now()),
    ('60000000-0000-4000-8000-000000000003','60000000-0000-4000-8000-000000000001',now()),
    ('60000000-0000-4000-8000-000000000004','60000000-0000-4000-8000-000000000001',null);

-- "alice 1 90, bob - 0": username, rank and minutes in display order.
create function pg_temp.standing(p_board jsonb) returns text language sql as $$
    select coalesce(string_agg(replace(e ->> 'username', 'zzt_week_', '') || ' ' || coalesce(e ->> 'rank', '-')
        || ' ' || (e ->> 'study_minutes'), ', ' order by n), '')
    from jsonb_array_elements(p_board -> 'entries') with ordinality x(e, n);
$$;
create function pg_temp.expect(p_what text, p_actual text, p_expected text) returns void language plpgsql as $$
begin
    if p_actual is distinct from p_expected then
        raise exception '%: expected "%", got "%"', p_what, p_expected, p_actual;
    end if;
end;
$$;
-- True when the statement is refused with this SQLSTATE.
create function pg_temp.refused(p_sql text, p_state text) returns boolean language plpgsql as $$
begin
    execute p_sql;
    return false;
exception when others then
    if sqlstate <> p_state then raise; end if;
    return true;
end;
$$;

-- Limits, at fixed times so the result doesn't depend on when this runs.
create function pg_temp.check_limits() returns void language plpgsql as $$
declare
    monday date := '2026-12-21';
    noon timestamptz := '2026-12-21 12:00+00';
    bad text;
begin
    perform pg_temp.expect('Monday starts a week', public.roam_week_start('2026-12-21 00:00+00')::text, '2026-12-21');
    perform pg_temp.expect('Sunday ends a week', public.roam_week_start('2026-12-27 23:59:59+00')::text, '2026-12-21');
    perform pg_temp.expect('Weeks follow UTC', public.roam_week_start('2026-12-20 20:00-05')::text, '2026-12-21');
    perform pg_temp.expect('Weeks cross years', public.roam_week_start('2027-01-01 12:00+00')::text, '2026-12-28');
    perform pg_temp.expect('Plausible time', public.roam_weekly_seconds(monday, 3600, noon)::text, '3600');
    perform pg_temp.expect('Zero', public.roam_weekly_seconds(monday, 0, '2026-12-21 00:00+00')::text, '0');
    perform pg_temp.expect('Fast clock is trimmed', public.roam_weekly_seconds(monday, 43800, noon)::text, '43200');
    foreach bad in array array[
        '''2026-12-21'', 43801', '''2026-12-21'', 9223372036854775807', '''2026-12-21'', -1', '''2026-12-21'', null',
        '''2026-12-14'', 60', '''2026-12-28'', 60', '''2026-12-22'', 60', 'null, 60'] loop
        if not pg_temp.refused(format('select public.roam_weekly_seconds(%s, ''2026-12-21 12:00+00'')', bad), '22023') then
            raise exception 'Impossible report accepted: %', bad;
        end if;
    end loop;
end;
$$;

create function pg_temp.check_board() returns void language plpgsql as $$
declare
    alice uuid := '60000000-0000-4000-8000-000000000001';
    bob uuid := '60000000-0000-4000-8000-000000000002';
    cara uuid := '60000000-0000-4000-8000-000000000003';
    dan uuid := '60000000-0000-4000-8000-000000000004';
    eve uuid := '60000000-0000-4000-8000-000000000005';
    this_week date := public.roam_week_start(now());
    elapsed integer := floor(extract(epoch from (now() at time zone 'UTC') - this_week::timestamp));
    board jsonb;
    person uuid;
    call text;
begin
    foreach call in array array['public.roam_weekly_board()', 'public.roam_set_weekly_board(uuid,boolean)',
        'public.roam_report_weekly_study(uuid,date,bigint)', 'public.roam_week_start(timestamptz)',
        'public.roam_weekly_seconds(date,bigint,timestamptz)'] loop
        if has_function_privilege('anon', call, 'execute') then raise exception 'Anonymous access to %', call; end if;
    end loop;
    if has_function_privilege('authenticated', 'public.roam_weekly_seconds(date,bigint,timestamptz)', 'execute') then
        raise exception 'Internal check is callable';
    end if;

    -- Signed out.
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', '', true);
    if not pg_temp.refused('select public.roam_weekly_board()', '42501')
        or not pg_temp.refused('select public.roam_set_weekly_board(null, true)', '42501')
        or not pg_temp.refused(format('select public.roam_report_weekly_study(null, %L, 0)', this_week), '42501') then
        raise exception 'Signed-out access allowed';
    end if;

    -- Off by default, and reporting never joins anyone.
    perform set_config('request.jwt.claim.sub', alice::text, true);
    board := public.roam_weekly_board();
    perform pg_temp.expect('Off by default', board ->> 'joined', 'false');
    -- The app reads these as UTC and ignores any offset, so the text itself must be UTC.
    perform pg_temp.expect('Start', board ->> 'week_starts_at', to_char(this_week, 'YYYY-MM-DD') || 'T00:00:00+00:00');
    perform pg_temp.expect('Reset', board ->> 'resets_at', to_char(this_week + 7, 'YYYY-MM-DD') || 'T00:00:00+00:00');
    board := public.roam_report_weekly_study(alice, this_week, elapsed);
    perform pg_temp.expect('A report does not join', board ->> 'joined', 'false');

    -- Clients can't touch the table directly.
    if not pg_temp.refused('select * from public.roam_weekly_board_members', '42501')
        or not pg_temp.refused(format('insert into public.roam_weekly_board_members values (%L, %L, 5)', alice, this_week), '42501') then
        raise exception 'Direct table access allowed';
    end if;

    -- Joining shows yourself, unranked until you have a minute. Joining twice is harmless.
    board := public.roam_set_weekly_board(alice, true);
    board := public.roam_set_weekly_board(alice, true);
    perform pg_temp.expect('Just joined', pg_temp.standing(board), 'alice - 0');

    -- The report RPC applies the limits and keeps the highest value this week.
    board := public.roam_report_weekly_study(alice, this_week, elapsed + 300);
    board := public.roam_report_weekly_study(alice, this_week, 0);
    if (board #>> '{entries,0,study_minutes}')::integer <> elapsed / 60 then raise exception 'Report not kept: %', board; end if;
    if not pg_temp.refused(format('select public.roam_report_weekly_study(%L, %L, 604800 + 601)', alice, this_week), '22023')
        or not pg_temp.refused(format('select public.roam_report_weekly_study(%L, %L, -1)', alice, this_week), '22023')
        or not pg_temp.refused(format('select public.roam_report_weekly_study(%L, %L, 0)', alice, this_week - 7), '22023')
        or not pg_temp.refused(format('select public.roam_report_weekly_study(%L, %L, 0)', alice, this_week + 7), '22023') then
        raise exception 'Impossible report accepted';
    end if;

    -- A request meant for another account is refused and changes nobody.
    if not pg_temp.refused(format('select public.roam_report_weekly_study(%L, %L, 0)', bob, this_week), '42501')
        or not pg_temp.refused(format('select public.roam_report_weekly_study(null, %L, 0)', this_week), '42501')
        or not pg_temp.refused(format('select public.roam_set_weekly_board(%L, false)', bob), '42501')
        or not pg_temp.refused('select public.roam_set_weekly_board(null, false)', '42501') then
        raise exception 'Request for another account accepted';
    end if;
    perform pg_temp.expect('Still joined', public.roam_weekly_board() ->> 'joined', 'true');

    -- Everyone else joins; only accepted friends appear.
    foreach person in array array[bob, cara, dan, eve] loop
        perform set_config('request.jwt.claim.sub', person::text, true);
        perform public.roam_set_weekly_board(person, true);
    end loop;
    execute 'reset role';
    update public.roam_weekly_board_members set study_seconds = case user_id
        when alice then 5400 when bob then 7259 when cara then 7200 when dan then 9000 else 9600 end
        where user_id in (alice, bob, cara, dan, eve);
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', alice::text, true);
    perform pg_temp.expect('Same minutes share a rank and the next is skipped',
        pg_temp.standing(public.roam_weekly_board()), 'bob 1 120, cara 1 120, alice 3 90');
    perform set_config('request.jwt.claim.sub', bob::text, true);
    perform pg_temp.expect('A friend of a friend is not shown', pg_temp.standing(public.roam_weekly_board()), 'bob 1 120, alice 2 90');
    perform set_config('request.jwt.claim.sub', dan::text, true);
    perform pg_temp.expect('A pending request shows nobody', pg_temp.standing(public.roam_weekly_board()), 'dan 1 150');
    perform set_config('request.jwt.claim.sub', eve::text, true);
    perform pg_temp.expect('A stranger sees nobody', pg_temp.standing(public.roam_weekly_board()), 'eve 1 160');

    -- Turning off progress sharing hides you from friends but not from yourself.
    perform set_config('request.jwt.claim.sub', bob::text, true);
    update public.roam_profiles set share_progress = false where user_id = bob;
    perform pg_temp.expect('Your own entry stays', pg_temp.standing(public.roam_weekly_board()), 'bob 1 120, alice 2 90');
    perform set_config('request.jwt.claim.sub', alice::text, true);
    perform pg_temp.expect('Sharing off hides a friend', pg_temp.standing(public.roam_weekly_board()), 'cara 1 120, alice 2 90');

    -- Leaving is immediate both ways, and discards the reported time.
    perform set_config('request.jwt.claim.sub', cara::text, true);
    board := public.roam_set_weekly_board(cara, false);
    perform pg_temp.expect('Left', (board ->> 'joined') || pg_temp.standing(board), 'false');
    perform set_config('request.jwt.claim.sub', alice::text, true);
    perform pg_temp.expect('A friend who left is gone', pg_temp.standing(public.roam_weekly_board()), 'alice 1 90');
    perform set_config('request.jwt.claim.sub', cara::text, true);
    perform pg_temp.expect('Rejoining starts at zero', pg_temp.standing(public.roam_set_weekly_board(cara, true)), 'alice 1 90, cara - 0');

    -- Last week's time counts as zero, and a new report replaces it.
    execute 'reset role';
    update public.roam_weekly_board_members set week_start = this_week - 7, study_seconds = 604800 where user_id = alice;
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', alice::text, true);
    perform pg_temp.expect('The week resets', pg_temp.standing(public.roam_weekly_board()), 'alice - 0, cara - 0');
    board := public.roam_report_weekly_study(alice, this_week, 0);
    perform pg_temp.expect('Last week is not carried over', pg_temp.standing(board), 'alice - 0, cara - 0');

    -- A report that was held up until after the reset leaves the newer week alone.
    execute 'reset role';
    update public.roam_weekly_board_members set week_start = this_week + 7, study_seconds = 60 where user_id = alice;
    execute 'set local role authenticated';
    board := public.roam_report_weekly_study(alice, this_week, elapsed);
    execute 'reset role';
    if not exists (select 1 from public.roam_weekly_board_members
        where user_id = alice and week_start = this_week + 7 and study_seconds = 60) then
        raise exception 'A late report replaced a newer week';
    end if;
    execute 'set local role authenticated';

    -- Removing a friend hides them; deleting an account removes the entry.
    perform public.roam_remove_friend((select f.friendship_id from public.roam_list_friend_profiles() f where f.friend_id = cara));
    perform pg_temp.expect('A removed friend is gone', pg_temp.standing(public.roam_weekly_board()), 'alice - 0');
    perform public.roam_delete_account();
    execute 'reset role';
    if exists (select 1 from public.roam_weekly_board_members where user_id = alice) then
        raise exception 'Deleted account stays on the board';
    end if;
end;
$$;

-- Repeat in time zones either side of UTC, where a date can differ from the UTC one.
savepoint fixtures;
set local time zone 'UTC';
select pg_temp.check_limits(), pg_temp.check_board();
rollback to fixtures;
set local time zone 'Pacific/Kiritimati';
select pg_temp.check_limits(), pg_temp.check_board();
rollback to fixtures;
set local time zone 'America/Los_Angeles';
select pg_temp.check_limits(), pg_temp.check_board();
rollback to fixtures;
select 'PASS: weekly board opt-in, leaving, friendship and sharing rules, ties, weekly reset, impossible, late and misdirected reports, session time zones and account deletion; fixtures rolled back' as result;
rollback;
