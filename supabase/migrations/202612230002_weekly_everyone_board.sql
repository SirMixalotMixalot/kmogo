begin;
-- Waiting behind a busy table would block the live app, so give up and retry instead.
set local lock_timeout = '3s';

-- "Everyone" is a second, separate choice on the weekly board. People already on the board
-- were promised that only accepted friends see them, so they start, and stay, at null.
alter table public.roam_weekly_board_members add column if not exists everyone_since timestamptz;

-- One row per person reported. It also hides the two from each other on Everyone. The name and
-- time are kept as they were, because both can change before a moderator looks.
create table if not exists public.roam_weekly_everyone_reports (
    reporter_id uuid not null references public.roam_profiles(user_id) on delete cascade,
    reported_id uuid not null references public.roam_profiles(user_id) on delete cascade,
    username text not null,
    study_minutes integer not null,
    created_at timestamptz not null default now(),
    primary key (reporter_id, reported_id),
    check (reporter_id <> reported_id)
);
create index if not exists roam_weekly_everyone_reports_reported_idx
    on public.roam_weekly_everyone_reports(reported_id);

-- People a moderator has taken off Everyone. Edited by hand in the SQL editor; no RPC writes it.
create table if not exists public.roam_weekly_everyone_removals (
    user_id uuid primary key references public.roam_profiles(user_id) on delete cascade,
    removed_at timestamptz not null default now()
);

-- All access goes through the RPCs below, so there are deliberately no policies.
alter table public.roam_weekly_everyone_reports enable row level security;
alter table public.roam_weekly_everyone_removals enable row level security;
revoke all on public.roam_weekly_everyone_reports, public.roam_weekly_everyone_removals
    from public, anon, authenticated;

-- A removal also ends the person's choice, so lifting it later never shows them unasked.
create or replace function public.roam_weekly_everyone_removed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
    update public.roam_weekly_board_members set everyone_since = null where user_id = new.user_id;
    return new;
end;
$$;
drop trigger if exists roam_weekly_everyone_removed on public.roam_weekly_everyone_removals;
create trigger roam_weekly_everyone_removed after insert on public.roam_weekly_everyone_removals
    for each row execute function public.roam_weekly_everyone_removed();

-- The most minutes a total can have and still be shown: 16 hours for each UTC day of the week
-- that has started. The friends board has no such limit.
create or replace function public.roam_weekly_everyone_limit(p_at timestamptz)
returns integer language sql immutable set search_path = '' as $$
    select extract(isodow from p_at at time zone 'UTC')::integer * 16 * 60;
$$;

-- Everybody who is on Everyone now, with this week's whole minutes. Internal.
create or replace function public.roam_weekly_everyone_people()
returns table (user_id uuid, username text, minutes integer)
language sql stable security definer set search_path = '' as $$
    select m.user_id, p.username,
        case when m.week_start = public.roam_week_start(now()) then m.study_seconds / 60 else 0 end
    from public.roam_weekly_board_members m
    join public.roam_profiles p on p.user_id = m.user_id
    where m.everyone_since is not null and p.username is not null
        and not exists (select 1 from public.roam_weekly_everyone_removals r where r.user_id = m.user_id);
$$;

-- The same shape as roam_weekly_board: this week's top 50, then the caller if they aren't among
-- them. The caller's own rank is null while they have no time yet or their time is over the limit.
-- Someone who hasn't joined Everyone learns nothing about who has. People hidden from the caller
-- are left out before ranking, so no gap in the ranks gives away that somebody is missing.
create or replace function public.roam_weekly_everyone()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
    caller uuid := auth.uid();
    this_week date := public.roam_week_start(now());
    has_joined boolean;
    ranking jsonb := '[]'::jsonb;
begin
    if caller is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    has_joined := exists (select 1 from public.roam_weekly_everyone_people() e where e.user_id = caller);
    if has_joined then
        with people as (
            select e.user_id, e.username, e.minutes,
                e.minutes between 1 and public.roam_weekly_everyone_limit(now()) as counts
            from public.roam_weekly_everyone_people() e
            where not exists (select 1 from public.roam_weekly_everyone_reports r
                where (r.reporter_id = caller and r.reported_id = e.user_id)
                    or (r.reported_id = caller and r.reporter_id = e.user_id))
        ), ranked as (
            select p.user_id, p.username, p.minutes, rank() over (order by p.minutes desc) as place,
                row_number() over (order by p.minutes desc, p.username, p.user_id) as line
            from people p where p.counts
        ), shown as (
            select r.user_id, r.username, r.minutes, r.place, r.line from ranked r
                where r.line <= 50 or r.user_id = caller
            union all
            select p.user_id, p.username, p.minutes, null, null from people p
                where p.user_id = caller and not p.counts
        )
        select jsonb_agg(jsonb_build_object('user_id', s.user_id, 'username', s.username,
                'study_minutes', s.minutes, 'rank', s.place) order by s.line nulls last)
        into ranking from shown s;
    end if;
    -- Written out in UTC, as roam_weekly_board does.
    return jsonb_build_object('joined', has_joined,
        'week_starts_at', to_char(this_week::timestamp, 'YYYY-MM-DD"T"HH24:MI:SS"+00:00"'),
        'resets_at', to_char((this_week + 7)::timestamp, 'YYYY-MM-DD"T"HH24:MI:SS"+00:00"'),
        'entries', ranking);
end;
$$;

-- Joining also joins the friends board, which is where study time is reported. Leaving only
-- leaves Everyone. Leaving the friends board deletes the row, and this choice with it.
create or replace function public.roam_set_weekly_everyone(p_user_id uuid, p_joined boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    caller uuid := auth.uid();
begin
    if caller is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    if p_user_id is distinct from caller then raise exception 'Different account' using errcode = '42501'; end if;
    if p_joined is null then raise exception 'Invalid choice' using errcode = '22023'; end if;
    if p_joined then
        if not exists (select 1 from public.roam_profiles where user_id = caller and username is not null) then
            raise exception 'Username required' using errcode = '22023';
        end if;
        if exists (select 1 from public.roam_weekly_everyone_removals where user_id = caller) then
            raise exception 'Removed from Everyone' using errcode = 'P0001';
        end if;
        insert into public.roam_weekly_board_members as m (user_id, week_start, everyone_since)
            values (caller, public.roam_week_start(now()), now())
            on conflict (user_id) do update set everyone_since = coalesce(m.everyone_since, excluded.everyone_since);
    else
        update public.roam_weekly_board_members set everyone_since = null where user_id = caller;
    end if;
    return public.roam_weekly_everyone();
end;
$$;

-- Hides two people from each other on Everyone and leaves a report for a moderator. Friendships
-- and the friends board are untouched. Repeating it changes nothing. At most 20 new people a day.
create or replace function public.roam_hide_and_report(p_user_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    caller uuid := auth.uid();
begin
    if caller is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    if p_user_id is null or p_user_id = caller then
        raise exception 'Invalid person' using errcode = '22023';
    end if;
    -- One at a time per reporter, so simultaneous requests can't pass the limit together.
    perform 1 from public.roam_weekly_board_members where user_id = caller for update;
    -- Checked first, so that people who haven't joined can't use this to find out who has.
    if not exists (select 1 from public.roam_weekly_everyone_people() e where e.user_id = caller) then
        raise exception 'Join Everyone first' using errcode = '42501';
    end if;
    if not exists (select 1 from public.roam_weekly_everyone_reports
        where reporter_id = caller and reported_id = p_user_id) then
        -- The same answer for someone who hid the caller, so nobody can find out who reported them.
        if not exists (select 1 from public.roam_weekly_everyone_people() e where e.user_id = p_user_id)
            or exists (select 1 from public.roam_weekly_everyone_reports
                where reporter_id = p_user_id and reported_id = caller) then
            raise exception 'Not on Everyone' using errcode = '22023';
        end if;
        if (select count(*) from public.roam_weekly_everyone_reports
            where reporter_id = caller and created_at > now() - interval '1 day') >= 20 then
            raise exception 'Too many reports' using errcode = 'P0001';
        end if;
        insert into public.roam_weekly_everyone_reports(reporter_id, reported_id, username, study_minutes)
            select caller, e.user_id, e.username, e.minutes
            from public.roam_weekly_everyone_people() e where e.user_id = p_user_id;
    end if;
    return public.roam_weekly_everyone();
end;
$$;

revoke all on function public.roam_weekly_everyone_removed(), public.roam_weekly_everyone_limit(timestamptz),
    public.roam_weekly_everyone_people() from public, anon, authenticated;
revoke all on function public.roam_weekly_everyone(), public.roam_set_weekly_everyone(uuid, boolean),
    public.roam_hide_and_report(uuid) from public, anon;
grant execute on function public.roam_weekly_everyone(), public.roam_set_weekly_everyone(uuid, boolean),
    public.roam_hide_and_report(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
