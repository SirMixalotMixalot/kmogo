begin;

create table if not exists public.roam_group_sessions (
    id uuid primary key,
    host_id uuid not null references auth.users(id) on delete cascade,
    token_hash bytea not null,
    starts_at timestamptz not null,
    ends_at timestamptz not null,
    km double precision not null check (km between 0.1 and 100),
    pace integer not null check (pace between 60 and 3600),
    check (ends_at > starts_at and ends_at <= starts_at + interval '12 hours')
);
create index if not exists roam_group_sessions_expiry on public.roam_group_sessions(ends_at);

create table if not exists public.roam_group_members (
    session_id uuid not null references public.roam_group_sessions(id) on delete cascade,
    user_id uuid not null references auth.users(id) on delete cascade,
    joined_at timestamptz not null default now(),
    status text not null check (status in ('ready', 'running', 'paused', 'away', 'finished', 'left')),
    study_seconds double precision not null default 0 check (study_seconds >= 0 and study_seconds <= 43200),
    origin text not null default '' check (length(origin) <= 80),
    destination text not null default '' check (length(destination) <= 80),
    updated_at timestamptz not null default now(),
    primary key (session_id, user_id)
);
create index if not exists roam_group_members_user on public.roam_group_members(user_id);

-- All access goes through narrow authenticated RPCs. No table policies permit
-- clients to list crews, find invitation hashes, or edit another participant.
alter table public.roam_group_sessions enable row level security;
alter table public.roam_group_members enable row level security;
revoke all on public.roam_group_sessions, public.roam_group_members from public, anon, authenticated;

create or replace function public.roam_group_snapshot(p_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
    select jsonb_build_object(
        'session', jsonb_build_object('id', s.id, 'host_id', s.host_id,
            'host_name', coalesce(p.display_name, 'Runner'), 'starts_at', s.starts_at,
            'km', s.km, 'pace', s.pace),
        'server_now', now(),
        'members', coalesce((select jsonb_agg(jsonb_build_object(
            'user_id', m.user_id, 'display_name', coalesce(q.display_name, 'Runner'),
            'status', m.status, 'study_seconds', m.study_seconds,
            'origin', m.origin, 'destination', m.destination, 'updated_at', m.updated_at
        ) order by m.joined_at, m.user_id)
        from public.roam_group_members m left join public.roam_profiles q on q.user_id = m.user_id
        where m.session_id = s.id), '[]'::jsonb))
    from public.roam_group_sessions s left join public.roam_profiles p on p.user_id = s.host_id
    where s.id = p_id;
$$;
revoke all on function public.roam_group_snapshot(uuid) from public, anon, authenticated;

create or replace function public.roam_group_create(
    p_id uuid, p_token text, p_starts_at timestamptz, p_km double precision, p_pace integer,
    p_origin text, p_destination text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    caller uuid := auth.uid();
begin
    if caller is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    if p_id is null or p_token is null or p_token !~ '^[a-f0-9]{32}$'
       or p_km is null or not (p_km between 0.1 and 100)
       or p_pace is null or not (p_pace between 60 and 3600)
       or p_km * p_pace > 43200 or p_starts_at is null
       or p_starts_at < now() + interval '10 seconds' or p_starts_at > now() + interval '1 day'
       or p_origin is null or length(p_origin) > 80
       or p_destination is null or length(p_destination) > 80 then
        raise exception 'Invalid group' using errcode = '22023';
    end if;
    if not exists (select 1 from public.roam_profiles where user_id = caller) then
        raise exception 'Profile required' using errcode = '42501';
    end if;
    -- Opportunistic retention cleanup; never touches personal run history.
    delete from public.roam_group_sessions where ends_at < now() - interval '7 days';
    if (select count(*) from public.roam_group_sessions where host_id = caller and ends_at > now()) >= 5 then
        raise exception 'Too many upcoming groups' using errcode = '22023';
    end if;
    insert into public.roam_group_sessions(id, host_id, token_hash, starts_at, ends_at, km, pace)
        values (p_id, caller, sha256(convert_to(p_token, 'UTF8')), p_starts_at,
            p_starts_at + make_interval(secs => p_km * p_pace), p_km, p_pace);
    insert into public.roam_group_members(session_id, user_id, status, origin, destination)
        values (p_id, caller, 'ready', p_origin, p_destination);
    return public.roam_group_snapshot(p_id);
end;
$$;

create or replace function public.roam_group_sync(
    p_id uuid, p_token text, p_action text, p_status text, p_study_seconds double precision,
    p_origin text, p_destination text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    caller uuid := auth.uid();
    run public.roam_group_sessions%rowtype;
    member public.roam_group_members%rowtype;
    next_status text;
    eligible_seconds double precision;
begin
    if caller is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    if p_token is null or p_token !~ '^[a-f0-9]{32}$' then
        raise exception 'Group unavailable' using errcode = '42501';
    end if;
    -- Serializes joins (including the capacity check) and final/late heartbeats.
    select * into run from public.roam_group_sessions where id = p_id
        and token_hash = sha256(convert_to(p_token, 'UTF8')) for update;
    if not found or run.ends_at < now() - interval '1 day' then
        raise exception 'Group unavailable' using errcode = '42501';
    end if;
    if p_action is null or p_action not in ('join', 'pulse', 'leave')
       or p_status is null or p_status not in ('ready', 'running', 'paused', 'away', 'finished', 'left')
       or p_study_seconds is null or not (p_study_seconds between 0 and 43200)
       or p_origin is null or length(p_origin) > 80
       or p_destination is null or length(p_destination) > 80 then
        raise exception 'Invalid update' using errcode = '22023';
    end if;
    select * into member from public.roam_group_members where session_id = p_id and user_id = caller;
    if p_action = 'join' and member.user_id is null then
        if now() >= run.ends_at then raise exception 'Group finished' using errcode = '22023'; end if;
        if not exists (select 1 from public.roam_profiles where user_id = caller) then
            raise exception 'Profile required' using errcode = '42501';
        end if;
        if (select count(*) from public.roam_group_members where session_id = p_id) >= 12 then
            raise exception 'Group full' using errcode = '22023';
        end if;
        insert into public.roam_group_members(session_id, user_id, status, origin, destination)
            values (p_id, caller, 'ready', p_origin, p_destination);
        return public.roam_group_snapshot(p_id);
    end if;
    if member.user_id is null then raise exception 'Join first' using errcode = '42501'; end if;
    -- Retried join requests preserve credit and status. Final states cannot be
    -- revived by an in-flight heartbeat, nor can a leaver rejoin for more credit.
    if p_action = 'join' or member.status in ('finished', 'left') then
        return public.roam_group_snapshot(p_id);
    end if;
    eligible_seconds := greatest(0, extract(epoch from
        (least(now(), run.ends_at) - greatest(member.joined_at, run.starts_at))));
    next_status := case when p_action = 'leave' then 'left'
        when now() < run.starts_at then 'ready'
        when p_status = 'finished' and now() < run.ends_at then 'left'
        else p_status end;
    update public.roam_group_members set
        status = next_status,
        study_seconds = greatest(member.study_seconds, least(p_study_seconds, eligible_seconds)),
        origin = p_origin, destination = p_destination, updated_at = now()
        where session_id = p_id and user_id = caller;
    return public.roam_group_snapshot(p_id);
end;
$$;

revoke all on function public.roam_group_create(uuid, text, timestamptz, double precision, integer, text, text),
    public.roam_group_sync(uuid, text, text, text, double precision, text, text) from public, anon;
grant execute on function public.roam_group_create(uuid, text, timestamptz, double precision, integer, text, text),
    public.roam_group_sync(uuid, text, text, text, double precision, text, text) to authenticated;

notify pgrst, 'reload schema';
commit;
