-- Run in a privileged SQL session after the migrations. All fake fixtures roll back.
-- Anyone really on Everyone is set aside inside the transaction, so ranks here are exact.
begin;
do $$
begin
    if exists (select 1 from auth.users where id::text like '61000000-0000-4000-8000-00000000%')
        or exists (select 1 from public.roam_profiles where username like 'zze\_%') then
        raise exception 'Fixture identities occupied; no fixtures were changed';
    end if;
end;
$$;
update public.roam_weekly_board_members set everyone_since = null where everyone_since is not null;
create function pg_temp.person(p_number integer) returns uuid language sql immutable as $$
    select ('61000000-0000-4000-8000-' || lpad(p_number::text, 12, '0'))::uuid;
$$;
insert into auth.users(id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    select pg_temp.person(i), 'authenticated','authenticated','roam-everyone-' || i || '@example.invalid','{}','{}',now(),now()
    from generate_series(1,70) i;
-- Nobody shares progress: Everyone is its own choice. Finn (6) has no username. 11 to 70 are a crowd.
insert into public.roam_profiles(user_id, display_name, username, share_progress)
    select pg_temp.person(i), 'Fixture', case when i > 10 then 'zze_c' || i
        else (array['zze_alice','zze_bob','zze_cara','zze_dan','zze_eve',null,'zze_gail','zze_hal','zze_ivy','zze_jo'])[i] end, false
    from generate_series(1,70) i;
-- Alice and Bob are friends. Nobody else is.
insert into public.roam_friendships(requester_id, recipient_id, accepted_at)
    values (pg_temp.person(1), pg_temp.person(2), now());

-- "alice 1 90, bob - 0": username, rank and minutes in display order.
create function pg_temp.standing(p_board jsonb) returns text language sql as $$
    select coalesce(string_agg(replace(e ->> 'username', 'zze_', '') || ' ' || coalesce(e ->> 'rank', '-')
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
-- What this person sees, through the API role, whichever role is active before and after.
create function pg_temp.sees(p_number integer) returns text language plpgsql as $$
declare board jsonb;
begin
    perform set_config('request.jwt.claim.sub', pg_temp.person(p_number)::text, true);
    board := public.roam_weekly_everyone();
    return (board ->> 'joined') || ': ' || pg_temp.standing(board);
end;
$$;
create function pg_temp.join_everyone(p_number integer, p_joined boolean default true) returns jsonb language plpgsql as $$
begin
    perform set_config('request.jwt.claim.sub', pg_temp.person(p_number)::text, true);
    return public.roam_set_weekly_everyone(pg_temp.person(p_number), p_joined);
end;
$$;

create function pg_temp.check_access() returns void language plpgsql as $$
declare
    call text;
    tab text;
    act text;
begin
    foreach call in array array['public.roam_weekly_everyone()', 'public.roam_set_weekly_everyone(uuid,boolean)',
        'public.roam_hide_and_report(uuid)', 'public.roam_weekly_everyone_people()',
        'public.roam_weekly_everyone_limit(timestamptz)', 'public.roam_weekly_everyone_removed()'] loop
        if has_function_privilege('anon', call, 'execute') then raise exception 'Anonymous access to %', call; end if;
    end loop;
    foreach call in array array['public.roam_weekly_everyone_people()', 'public.roam_weekly_everyone_limit(timestamptz)',
        'public.roam_weekly_everyone_removed()'] loop
        if has_function_privilege('authenticated', call, 'execute') then raise exception 'Internal function is callable: %', call; end if;
    end loop;
    foreach tab in array array['public.roam_weekly_board_members', 'public.roam_weekly_everyone_reports',
        'public.roam_weekly_everyone_removals'] loop
        if not (select relrowsecurity from pg_class where oid = tab::regclass)
            or exists (select 1 from pg_policy where polrelid = tab::regclass) then
            raise exception 'Row security is not closed on %', tab;
        end if;
        foreach act in array array['select', 'insert', 'update', 'delete', 'truncate'] loop
            if has_table_privilege('anon', tab, act) or has_table_privilege('authenticated', tab, act) then
                raise exception 'Direct % allowed on %', act, tab;
            end if;
        end loop;
        if has_any_column_privilege('authenticated', tab, 'select, insert, update') then
            raise exception 'Direct column access allowed on %', tab;
        end if;
    end loop;

    -- 16 hours for each UTC day that has started, whatever the session's zone.
    perform pg_temp.expect('Monday begins', public.roam_weekly_everyone_limit('2026-12-21 00:00+00')::text, '960');
    perform pg_temp.expect('Monday ends', public.roam_weekly_everyone_limit('2026-12-21 23:59:59+00')::text, '960');
    perform pg_temp.expect('Tuesday begins', public.roam_weekly_everyone_limit('2026-12-21 19:00-05')::text, '1920');
    perform pg_temp.expect('Sunday ends', public.roam_weekly_everyone_limit('2026-12-27 23:59:59+00')::text, '6720');

    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', '', true);
    if not pg_temp.refused('select public.roam_weekly_everyone()', '42501')
        or not pg_temp.refused('select public.roam_set_weekly_everyone(null, true)', '42501')
        or not pg_temp.refused(format('select public.roam_set_weekly_everyone(%L, true)', pg_temp.person(1)), '42501')
        or not pg_temp.refused(format('select public.roam_hide_and_report(%L)', pg_temp.person(1)), '42501') then
        raise exception 'Signed-out access allowed';
    end if;
    perform set_config('request.jwt.claim.sub', pg_temp.person(1)::text, true);
    if not pg_temp.refused(format('select public.roam_set_weekly_everyone(%L, true)', pg_temp.person(2)), '42501')
        or not pg_temp.refused('select public.roam_set_weekly_everyone(null, true)', '42501')
        or not pg_temp.refused(format('select public.roam_set_weekly_everyone(%L, null)', pg_temp.person(1)), '22023')
        or not pg_temp.refused('select * from public.roam_weekly_board_members', '42501')
        or not pg_temp.refused('update public.roam_weekly_board_members set everyone_since = now()', '42501')
        or not pg_temp.refused('select * from public.roam_weekly_everyone_reports', '42501')
        or not pg_temp.refused('delete from public.roam_weekly_everyone_removals', '42501') then
        raise exception 'Wrong account or direct table access allowed';
    end if;
    execute 'reset role';
    if exists (select 1 from public.roam_weekly_board_members where user_id in (pg_temp.person(1), pg_temp.person(2))) then
        raise exception 'A refused request joined someone';
    end if;
end;
$$;

create function pg_temp.check_board() returns void language plpgsql as $$
declare
    alice uuid := pg_temp.person(1);
    bob uuid := pg_temp.person(2);
    cara uuid := pg_temp.person(3);
    dan uuid := pg_temp.person(4);
    eve uuid := pg_temp.person(5);
    this_week date := public.roam_week_start(now());
    most integer := extract(isodow from now() at time zone 'UTC')::integer * 960;
    board jsonb;
    since timestamptz;
begin
    -- Alice, Bob and Cara joined the friends board before Everyone existed.
    insert into public.roam_weekly_board_members(user_id, week_start, study_seconds)
        values (alice, this_week, 5400), (bob, this_week, 7259), (cara, this_week, 7200);
    if exists (select 1 from public.roam_weekly_board_members where user_id in (alice, bob, cara) and everyone_since is not null) then
        raise exception 'Existing members are on Everyone';
    end if;
    update public.roam_profiles set share_progress = true where user_id = bob;

    execute 'set local role authenticated';
    perform pg_temp.expect('Existing members have not joined', pg_temp.sees(1), 'false: ');
    -- Eve only joins Everyone. She was never on the friends board, and sees nobody who hasn't chosen this.
    board := pg_temp.join_everyone(5);
    perform pg_temp.expect('Existing members stay invisible', pg_temp.standing(board), 'eve - 0');
    perform pg_temp.expect('Start', board ->> 'week_starts_at', to_char(this_week, 'YYYY-MM-DD') || 'T00:00:00+00:00');
    perform pg_temp.expect('Reset', board ->> 'resets_at', to_char(this_week + 7, 'YYYY-MM-DD') || 'T00:00:00+00:00');
    perform pg_temp.expect('Same shape as the friends board',
        (select string_agg(k, ',' order by k) from jsonb_object_keys(board) k) || ' '
            || (select string_agg(k, ',' order by k) from jsonb_object_keys(board #> '{entries,0}') k),
        (select string_agg(k, ',' order by k) from jsonb_object_keys(public.roam_weekly_board()) k) || ' '
            || (select string_agg(k, ',' order by k) from jsonb_object_keys(public.roam_weekly_board() #> '{entries,0}') k));
    perform pg_temp.expect('Joining joins the friends board', public.roam_weekly_board() ->> 'joined', 'true');
    perform pg_temp.expect('A non-member still sees nothing', pg_temp.sees(1), 'false: ');
    perform pg_temp.expect('Someone on neither board sees nothing', pg_temp.sees(4), 'false: ');

    -- Joining keeps this week's time, needs no progress sharing, and ties share a rank.
    perform pg_temp.join_everyone(1);
    perform pg_temp.join_everyone(2);
    perform pg_temp.join_everyone(3);
    perform pg_temp.expect('Ties', pg_temp.sees(1), 'true: bob 1 120, cara 1 120, alice 3 90');
    -- Eve has no time: she sees the others, and they don't see her.
    perform pg_temp.expect('No time yet', pg_temp.sees(5), 'true: bob 1 120, cara 1 120, alice 3 90, eve - 0');
    execute 'reset role';
    update public.roam_weekly_board_members set study_seconds = 59 where user_id = eve;
    execute 'set local role authenticated';
    perform pg_temp.expect('Under a minute', pg_temp.sees(1), 'true: bob 1 120, cara 1 120, alice 3 90');
    -- The friends board keeps its own rules: Bob shares his progress, Alice doesn't.
    perform set_config('request.jwt.claim.sub', alice::text, true);
    perform pg_temp.expect('Friends board as before', pg_temp.standing(public.roam_weekly_board()), 'bob 1 120, alice 2 90');
    perform set_config('request.jwt.claim.sub', bob::text, true);
    perform pg_temp.expect('Sharing still decides there', pg_temp.standing(public.roam_weekly_board()), 'bob 1 120');

    -- A username is required, and a member without one is not shown.
    perform set_config('request.jwt.claim.sub', pg_temp.person(6)::text, true);
    if not pg_temp.refused(format('select public.roam_set_weekly_everyone(%L, true)', pg_temp.person(6)), '22023') then
        raise exception 'Joined without a username';
    end if;
    perform pg_temp.expect('Refusal joins nothing', public.roam_weekly_board() ->> 'joined', 'false');
    execute 'reset role';
    insert into public.roam_weekly_board_members(user_id, week_start, study_seconds, everyone_since)
        values (pg_temp.person(6), this_week, 9000, now());
    execute 'set local role authenticated';
    perform pg_temp.expect('No username, not shown', pg_temp.sees(1), 'true: bob 1 120, cara 1 120, alice 3 90');
    perform pg_temp.expect('No username, sees nobody', pg_temp.sees(6), 'false: ');

    -- 16 hours a day is shown; a minute more is not, except to that person.
    execute 'reset role';
    update public.roam_weekly_board_members set study_seconds = most * 60 + 59 where user_id = bob;
    execute 'set local role authenticated';
    perform pg_temp.expect('At the limit', pg_temp.sees(1), format('true: bob 1 %s, cara 2 120, alice 3 90', most));
    execute 'reset role';
    update public.roam_weekly_board_members set study_seconds = (most + 1) * 60 where user_id = bob;
    execute 'set local role authenticated';
    perform pg_temp.expect('Over the limit', pg_temp.sees(1), 'true: cara 1 120, alice 2 90');
    perform pg_temp.expect('Over the limit, to yourself', pg_temp.sees(2), format('true: cara 1 120, alice 2 90, bob - %s', most + 1));
    perform set_config('request.jwt.claim.sub', alice::text, true);
    perform pg_temp.expect('Friends still see it', pg_temp.standing(public.roam_weekly_board()), format('bob 1 %s, alice 2 90', most + 1));
    execute 'reset role';
    update public.roam_weekly_board_members set study_seconds = 7259 where user_id = bob;

    -- Leaving Everyone keeps the friends board, its time included. Rejoining is a new choice.
    execute 'set local role authenticated';
    board := pg_temp.join_everyone(2, false);
    perform pg_temp.expect('Left Everyone', (board ->> 'joined') || pg_temp.standing(board), 'false');
    perform pg_temp.expect('Still on the friends board', pg_temp.standing(public.roam_weekly_board()), 'bob 1 120');
    perform pg_temp.expect('Gone for others', pg_temp.sees(1), 'true: cara 1 120, alice 2 90');
    perform pg_temp.join_everyone(2);
    perform pg_temp.expect('Rejoined with the same time', pg_temp.sees(1), 'true: bob 1 120, cara 1 120, alice 3 90');
    -- Leaving twice, or without ever joining, is harmless and joins nothing.
    perform pg_temp.join_everyone(4, false);
    perform pg_temp.expect('Leaving does not join', public.roam_weekly_board() ->> 'joined', 'false');
    execute 'reset role';
    update public.roam_weekly_board_members set everyone_since = now() - interval '3 days' where user_id = bob;
    execute 'set local role authenticated';
    perform pg_temp.join_everyone(2);
    execute 'reset role';
    select everyone_since into since from public.roam_weekly_board_members where user_id = bob;
    perform pg_temp.expect('Joining twice keeps the first date', (since < now() - interval '2 days')::text, 'true');

    -- Leaving the whole board leaves both. Rejoining the friends board doesn't bring Everyone back.
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', bob::text, true);
    perform public.roam_set_weekly_board(bob, false);
    perform pg_temp.expect('Left both', pg_temp.sees(2), 'false: ');
    perform public.roam_set_weekly_board(bob, true);
    perform pg_temp.expect('Rejoining friends only', pg_temp.sees(2), 'false: ');
    perform pg_temp.expect('Others do not see them', pg_temp.sees(1), 'true: cara 1 120, alice 2 90');
    -- Neither does joining again while on it, nor reporting time.
    perform set_config('request.jwt.claim.sub', bob::text, true);
    perform public.roam_set_weekly_board(bob, true);
    perform public.roam_report_weekly_study(bob, this_week, 0);
    perform pg_temp.expect('Reports do not join Everyone', pg_temp.sees(2), 'false: ');
    -- Friends-only calls leave someone's Everyone choice alone.
    perform set_config('request.jwt.claim.sub', alice::text, true);
    perform public.roam_set_weekly_board(alice, true);
    perform public.roam_report_weekly_study(alice, this_week, 0);
    perform pg_temp.expect('Choice kept', pg_temp.sees(1), 'true: cara 1 120, alice 2 90');

    -- Last week's time counts as none.
    execute 'reset role';
    update public.roam_weekly_board_members set week_start = this_week - 7 where user_id = cara;
    execute 'set local role authenticated';
    perform pg_temp.expect('Reset for others', pg_temp.sees(1), 'true: alice 1 90');
    perform pg_temp.expect('Reset, still joined', pg_temp.sees(3), 'true: alice 1 90, cara - 0');

    -- Deleting an account removes the entry.
    perform public.roam_delete_account();
    execute 'reset role';
    if exists (select 1 from public.roam_weekly_board_members where user_id = cara) then
        raise exception 'Deleted account stays on the board';
    end if;
end;
$$;

create function pg_temp.check_crowd() returns void language plpgsql as $$
declare
    this_week date := public.roam_week_start(now());
    board jsonb;
begin
    -- 60 people with 100, 99, ... 41 minutes, and Alice behind them all with 5.
    insert into public.roam_weekly_board_members(user_id, week_start, study_seconds, everyone_since)
        select pg_temp.person(i), this_week, (111 - i) * 60, now() from generate_series(11, 70) i
        union all select pg_temp.person(1), this_week, 300, now()
        union all select pg_temp.person(5), this_week, 0, now();
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', pg_temp.person(1)::text, true);
    board := public.roam_weekly_everyone();
    perform pg_temp.expect('Top 50 and yourself', jsonb_array_length(board -> 'entries')::text, '51');
    perform pg_temp.expect('Fiftieth', board #>> '{entries,49,rank}', '50');
    perform pg_temp.expect('Your true rank', (board #>> '{entries,50,username}') || ' ' || (board #>> '{entries,50,rank}'), 'zze_alice 61');
    perform set_config('request.jwt.claim.sub', pg_temp.person(5)::text, true);
    board := public.roam_weekly_everyone();
    perform pg_temp.expect('Top 50 and yourself without a rank', jsonb_array_length(board -> 'entries') || ' '
        || (board #>> '{entries,50,username}') || ' ' || coalesce(board #>> '{entries,50,rank}', '-'), '51 zze_eve -');

    -- Inside the top 50, at its edge, and just past it.
    perform set_config('request.jwt.claim.sub', pg_temp.person(60)::text, true);
    board := public.roam_weekly_everyone();
    perform pg_temp.expect('Fiftieth is not repeated', jsonb_array_length(board -> 'entries') || ' ' || (board #>> '{entries,49,username}'), '50 zze_c60');
    perform set_config('request.jwt.claim.sub', pg_temp.person(61)::text, true);
    board := public.roam_weekly_everyone();
    perform pg_temp.expect('Fifty-first', jsonb_array_length(board -> 'entries') || ' ' || (board #>> '{entries,50,rank}'), '51 51');

    -- All tied: still 50 rows, and someone left out by name order keeps the shared rank.
    execute 'reset role';
    update public.roam_weekly_board_members set study_seconds = 600 where everyone_since is not null;
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', pg_temp.person(70)::text, true);
    board := public.roam_weekly_everyone();
    perform pg_temp.expect('A large tie', jsonb_array_length(board -> 'entries') || ' ' || (board #>> '{entries,50,username}')
        || ' ' || (board #>> '{entries,50,rank}'), '51 zze_c70 1');
    perform pg_temp.expect('Nobody twice', (select count(distinct e ->> 'user_id')::text from jsonb_array_elements(board -> 'entries') e), '51');
    execute 'reset role';
end;
$$;

create function pg_temp.check_reports() returns void language plpgsql as $$
declare
    alice uuid := pg_temp.person(1);
    bob uuid := pg_temp.person(2);
    dan uuid := pg_temp.person(4);
    this_week date := public.roam_week_start(now());
    board jsonb;
    i integer;
begin
    update public.roam_profiles set share_progress = true where user_id in (alice, bob);
    -- Dan is only on the friends board. Hal watches.
    insert into public.roam_weekly_board_members(user_id, week_start, study_seconds, everyone_since) values
        (alice, this_week, 5400, now()), (bob, this_week, 7200, now()), (pg_temp.person(3), this_week, 6000, now()),
        (dan, this_week, 9000, null), (pg_temp.person(8), this_week, 60, now());

    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', dan::text, true);
    if not pg_temp.refused(format('select public.roam_hide_and_report(%L)', bob), '42501')
        or not pg_temp.refused(format('select public.roam_hide_and_report(%L)', pg_temp.person(9)), '42501') then
        raise exception 'A non-member can probe who is on Everyone';
    end if;
    perform set_config('request.jwt.claim.sub', alice::text, true);
    if not pg_temp.refused(format('select public.roam_hide_and_report(%L)', alice), '22023')
        or not pg_temp.refused('select public.roam_hide_and_report(null)', '22023')
        or not pg_temp.refused(format('select public.roam_hide_and_report(%L)', dan), '22023')
        or not pg_temp.refused(format('select public.roam_hide_and_report(%L)', gen_random_uuid()), '22023') then
        raise exception 'Reported yourself or someone who is not on Everyone';
    end if;

    -- Hidden from each other, with no gap in the ranks, and from nobody else. Repeating is harmless.
    board := public.roam_hide_and_report(bob);
    board := public.roam_hide_and_report(bob);
    perform pg_temp.expect('Hidden from the reporter', pg_temp.standing(board), 'cara 1 100, alice 2 90, hal 3 1');
    perform pg_temp.expect('Hidden from the reported', pg_temp.sees(2), 'true: bob 1 120, cara 2 100, hal 3 1');
    perform pg_temp.expect('Others see both', pg_temp.sees(8), 'true: bob 1 120, cara 2 100, alice 3 90, hal 4 1');
    -- Still friends, and on each other's friends board.
    perform set_config('request.jwt.claim.sub', alice::text, true);
    perform pg_temp.expect('Still friends', (select status from public.roam_list_friend_profiles() where friend_id = bob), 'accepted');
    perform pg_temp.expect('Friends board untouched', pg_temp.standing(public.roam_weekly_board()), 'bob 1 120, alice 2 90');
    -- Bob can't tell being hidden by Alice from Alice having left, and leaving and rejoining
    -- doesn't undo any of it.
    perform set_config('request.jwt.claim.sub', bob::text, true);
    if not pg_temp.refused(format('select public.roam_hide_and_report(%L)', alice), '22023') then
        raise exception 'A hidden person can find out who hid them';
    end if;
    perform public.roam_set_weekly_board(bob, false);
    perform pg_temp.join_everyone(2);
    execute 'reset role';
    update public.roam_weekly_board_members set study_seconds = 7200 where user_id = bob;
    perform pg_temp.expect('Only the first report', (select string_agg(r.username || ' ' || r.study_minutes, ', ' order by r.username)
        from public.roam_weekly_everyone_reports r where r.reporter_id in (alice, bob)), 'zze_bob 120');
    execute 'set local role authenticated';
    perform pg_temp.expect('Still hidden after rejoining', pg_temp.sees(1), 'true: cara 1 100, alice 2 90, hal 3 1');

    -- 20 new people a day. Repeats still succeed at the limit, and it lifts after a day.
    execute 'reset role';
    insert into public.roam_weekly_board_members(user_id, week_start, everyone_since)
        select pg_temp.person(n), this_week, now() from generate_series(11, 32) n;
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', alice::text, true);
    for i in 11..29 loop perform public.roam_hide_and_report(pg_temp.person(i)); end loop;
    if not pg_temp.refused(format('select public.roam_hide_and_report(%L)', pg_temp.person(30)), 'P0001') then
        raise exception 'No limit on reports';
    end if;
    perform public.roam_hide_and_report(bob);
    execute 'reset role';
    update public.roam_weekly_everyone_reports set created_at = now() - interval '25 hours' where reporter_id = alice;
    execute 'set local role authenticated';
    perform public.roam_hide_and_report(pg_temp.person(30));

    -- A moderator's removal hides someone from everybody and them from Everyone.
    execute 'reset role';
    insert into public.roam_weekly_everyone_removals(user_id) values (pg_temp.person(3));
    execute 'set local role authenticated';
    perform pg_temp.expect('Removed for others', pg_temp.sees(8), 'true: bob 1 120, alice 2 90, hal 3 1');
    perform pg_temp.expect('Removed person sees nobody', pg_temp.sees(3), 'false: ');
    perform set_config('request.jwt.claim.sub', pg_temp.person(3)::text, true);
    perform pg_temp.expect('Keeps the friends board', pg_temp.standing(public.roam_weekly_board()), 'cara 1 100');
    -- It outlasts leaving and rejoining everything, and even a row that says joined.
    perform public.roam_set_weekly_board(pg_temp.person(3), false);
    perform public.roam_set_weekly_board(pg_temp.person(3), true);
    if not pg_temp.refused(format('select public.roam_set_weekly_everyone(%L, true)', pg_temp.person(3)), 'P0001') then
        raise exception 'A removed person rejoined';
    end if;
    execute 'reset role';
    update public.roam_weekly_board_members set everyone_since = now(), study_seconds = 6000 where user_id = pg_temp.person(3);
    execute 'set local role authenticated';
    perform pg_temp.expect('Removal wins', pg_temp.sees(8), 'true: bob 1 120, alice 2 90, hal 3 1');
    perform pg_temp.expect('Removal wins for them too', pg_temp.sees(3), 'false: ');
    -- Lifting it doesn't bring anyone back unasked.
    execute 'reset role';
    delete from public.roam_weekly_everyone_removals where user_id = pg_temp.person(3);
    insert into public.roam_weekly_everyone_removals(user_id) values (pg_temp.person(3));
    delete from public.roam_weekly_everyone_removals where user_id = pg_temp.person(3);
    execute 'set local role authenticated';
    perform pg_temp.expect('A lifted removal asks again', pg_temp.sees(3), 'false: ');
    perform pg_temp.join_everyone(3);
    perform pg_temp.expect('And lets them rejoin', pg_temp.sees(3), 'true: bob 1 120, cara 2 100, alice 3 90, hal 4 1');

    -- Deleting an account takes its reports, on either side, and its removal with it.
    execute 'reset role';
    insert into public.roam_weekly_everyone_removals(user_id) values (alice);
    execute 'set local role authenticated';
    perform set_config('request.jwt.claim.sub', alice::text, true);
    perform public.roam_delete_account();
    execute 'reset role';
    if exists (select 1 from public.roam_weekly_everyone_reports where alice in (reporter_id, reported_id))
        or exists (select 1 from public.roam_weekly_everyone_removals where user_id = alice)
        or exists (select 1 from public.roam_weekly_board_members where user_id = alice) then
        raise exception 'A deleted account leaves something behind';
    end if;
end;
$$;

-- Repeat in time zones either side of UTC, where a date can differ from the UTC one.
savepoint fixtures;
set local time zone 'UTC';
select pg_temp.check_access(), pg_temp.check_board();
rollback to fixtures;
select pg_temp.check_crowd();
rollback to fixtures;
select pg_temp.check_reports();
rollback to fixtures;
set local time zone 'Pacific/Kiritimati';
select pg_temp.check_access(), pg_temp.check_board();
rollback to fixtures;
select pg_temp.check_crowd();
rollback to fixtures;
set local time zone 'America/Los_Angeles';
select pg_temp.check_access(), pg_temp.check_board();
rollback to fixtures;
select pg_temp.check_crowd();
rollback to fixtures;
select 'PASS: Everyone opt-in, existing members unseen, access, ties, top 50, own rank, limit, leaving, reset, hiding, reporting, removal, session time zones and account deletion; fixtures rolled back' as result;
rollback;
