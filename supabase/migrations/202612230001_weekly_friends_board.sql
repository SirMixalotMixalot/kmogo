begin;
-- Waiting behind a busy table would block the live app, so give up and retry instead.
set local lock_timeout = '3s';

-- Opt-in weekly ranking of logged study time among accepted friends. A row means
-- "joined"; leaving deletes it. Weeks run from Monday 00:00 UTC to the next Monday.
create table if not exists public.roam_weekly_board_members (
    user_id uuid primary key references public.roam_profiles(user_id) on delete cascade,
    week_start date not null,
    study_seconds integer not null default 0 check (study_seconds between 0 and 604800)
);

-- All access goes through the RPCs below, so there are deliberately no policies.
alter table public.roam_weekly_board_members enable row level security;
revoke all on public.roam_weekly_board_members from public, anon, authenticated;

create or replace function public.roam_week_start(p_at timestamptz)
returns date language sql immutable set search_path = '' as $$
    select date_trunc('week', p_at at time zone 'UTC')::date;
$$;

-- Study time is reported by the app, so this only refuses what cannot be true: another
-- week, a negative value, or more time than the week has had. A phone clock can run
-- slightly fast, so up to ten minutes over is trimmed rather than refused.
-- The week is a plain UTC calendar date, so no session time zone can shift it.
create or replace function public.roam_weekly_seconds(p_week date, p_seconds bigint, p_now timestamptz)
returns integer language plpgsql immutable set search_path = '' as $$
declare
    this_week date := public.roam_week_start(p_now);
    elapsed bigint := floor(extract(epoch from (p_now at time zone 'UTC') - this_week::timestamp));
begin
    if p_week is distinct from this_week then
        raise exception 'Not the current week' using errcode = '22023';
    end if;
    if p_seconds is null or p_seconds < 0 or p_seconds > elapsed + 600 then
        raise exception 'Impossible study time' using errcode = '22023';
    end if;
    return least(p_seconds, elapsed);
end;
$$;

-- The caller's own board. Someone who hasn't joined learns nothing about who has.
-- Friends appear only while they have joined, are accepted, and share their progress.
-- Whole minutes are ranked because that is what people see; equal minutes share a rank.
create or replace function public.roam_weekly_board()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
    caller uuid := auth.uid();
    this_week date := public.roam_week_start(now());
    has_joined boolean;
    ranking jsonb := '[]'::jsonb;
begin
    if caller is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    has_joined := exists (select 1 from public.roam_weekly_board_members m where m.user_id = caller);
    if has_joined then
        select jsonb_agg(jsonb_build_object('user_id', r.user_id, 'username', r.username,
                'study_minutes', r.minutes, 'rank', case when r.minutes > 0 then r.place end)
            order by r.place, r.username nulls last, r.user_id)
        into ranking
        from (
            select w.user_id, p.username, w.minutes, rank() over (order by w.minutes desc) as place
            from (
                select m.user_id, case when m.week_start = this_week then m.study_seconds / 60 else 0 end as minutes
                from public.roam_weekly_board_members m
            ) w
            join public.roam_profiles p on p.user_id = w.user_id
            where p.user_id = caller or (p.share_progress and exists (
                select 1 from public.roam_friendships f where f.accepted_at is not null
                    and ((f.requester_id = caller and f.recipient_id = p.user_id)
                        or (f.recipient_id = caller and f.requester_id = p.user_id))))
        ) r;
    end if;
    -- Written out in UTC: a timestamptz would use the session's zone, and the app ignores offsets.
    return jsonb_build_object('joined', has_joined,
        'week_starts_at', to_char(this_week::timestamp, 'YYYY-MM-DD"T"HH24:MI:SS"+00:00"'),
        'resets_at', to_char((this_week + 7)::timestamp, 'YYYY-MM-DD"T"HH24:MI:SS"+00:00"'),
        'entries', ranking);
end;
$$;

-- The app names the account it means. If the session has changed since, nothing is written.
create or replace function public.roam_set_weekly_board(p_user_id uuid, p_joined boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    caller uuid := auth.uid();
begin
    if caller is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    if p_user_id is distinct from caller then raise exception 'Different account' using errcode = '42501'; end if;
    if p_joined is null then raise exception 'Invalid choice' using errcode = '22023'; end if;
    if p_joined then
        if not exists (select 1 from public.roam_profiles where user_id = caller) then
            raise exception 'Profile required' using errcode = '42501';
        end if;
        insert into public.roam_weekly_board_members(user_id, week_start)
            values (caller, public.roam_week_start(now())) on conflict (user_id) do nothing;
    else
        delete from public.roam_weekly_board_members where user_id = caller;
    end if;
    return public.roam_weekly_board();
end;
$$;

-- Never joins anyone: without a row this changes nothing. Within a week the highest
-- report stands, so a second or reinstalled device with less history can't lower it. A
-- report that was held up past Monday leaves the newer week alone.
create or replace function public.roam_report_weekly_study(p_user_id uuid, p_week date, p_seconds bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    caller uuid := auth.uid();
    this_week date := public.roam_week_start(now());
    accepted integer;
begin
    if caller is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    if p_user_id is distinct from caller then raise exception 'Different account' using errcode = '42501'; end if;
    accepted := public.roam_weekly_seconds(p_week, p_seconds, now());
    update public.roam_weekly_board_members m
        set study_seconds = case when m.week_start = this_week then greatest(m.study_seconds, accepted) else accepted end,
            week_start = this_week
        where m.user_id = caller and m.week_start <= this_week;
    return public.roam_weekly_board();
end;
$$;

revoke all on function public.roam_week_start(timestamptz),
    public.roam_weekly_seconds(date, bigint, timestamptz) from public, anon, authenticated;
revoke all on function public.roam_weekly_board(), public.roam_set_weekly_board(uuid, boolean),
    public.roam_report_weekly_study(uuid, date, bigint) from public, anon;
grant execute on function public.roam_weekly_board(), public.roam_set_weekly_board(uuid, boolean),
    public.roam_report_weekly_study(uuid, date, bigint) to authenticated;

notify pgrst, 'reload schema';
commit;
