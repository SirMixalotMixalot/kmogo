begin;

create table public.roam_profiles (
    user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
    display_name text not null check (char_length(btrim(display_name)) between 1 and 40),
    invite_code uuid not null unique default gen_random_uuid(),
    share_progress boolean not null default false
);

create table public.roam_progress (
    user_id uuid primary key default auth.uid() references public.roam_profiles(user_id) on delete cascade,
    study_seconds bigint not null default 0 check (study_seconds >= 0),
    virtual_km double precision not null default 0
        check (virtual_km >= 0 and virtual_km < 'Infinity'::double precision),
    virtual_latitude double precision,
    virtual_longitude double precision,
    check (
        (virtual_latitude is null and virtual_longitude is null)
        or (virtual_latitude is not null and virtual_longitude is not null
            and virtual_latitude between -90 and 90 and virtual_longitude between -180 and 180)
    )
);

create table public.roam_friendships (
    id uuid primary key default gen_random_uuid(),
    requester_id uuid not null references public.roam_profiles(user_id) on delete cascade,
    recipient_id uuid not null references public.roam_profiles(user_id) on delete cascade,
    accepted_at timestamptz,
    check (requester_id <> recipient_id)
);

create unique index roam_friendships_pair_idx on public.roam_friendships (
    least(requester_id, recipient_id), greatest(requester_id, recipient_id)
);
create index roam_friendships_requester_idx on public.roam_friendships (requester_id);
create index roam_friendships_recipient_idx on public.roam_friendships (recipient_id);

alter table public.roam_profiles enable row level security;
alter table public.roam_progress enable row level security;
alter table public.roam_friendships enable row level security;

revoke all on table public.roam_profiles, public.roam_progress, public.roam_friendships
    from public, anon, authenticated;

grant select on public.roam_profiles to authenticated;
grant insert (user_id, display_name, share_progress), update (user_id, display_name, share_progress)
    on public.roam_profiles to authenticated;
grant select, insert, update, delete on public.roam_progress to authenticated;

create policy roam_profile_owner on public.roam_profiles to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()));

create policy roam_progress_owner on public.roam_progress to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()));

create function public.roam_request_friend(p_invite_code uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
    caller_id uuid := auth.uid();
    friend_id uuid;
begin
    select user_id into friend_id
    from public.roam_profiles
    where invite_code = p_invite_code and user_id <> caller_id;

    if friend_id is null then
        raise exception 'Invalid friend invite code' using errcode = '22023';
    end if;

    insert into public.roam_friendships (requester_id, recipient_id)
    values (caller_id, friend_id)
    on conflict do nothing;
end;
$$;

create function public.roam_accept_friend(p_friendship_id uuid)
returns boolean
language sql
security definer
set search_path = ''
as $$
    with accepted as (
        update public.roam_friendships
        set accepted_at = coalesce(accepted_at, now())
        where id = p_friendship_id and recipient_id = auth.uid()
        returning id
    )
    select exists (select 1 from accepted);
$$;

create function public.roam_remove_friend(p_friendship_id uuid)
returns boolean
language sql
security definer
set search_path = ''
as $$
    with removed as (
        delete from public.roam_friendships
        where id = p_friendship_id and auth.uid() in (requester_id, recipient_id)
        returning id
    )
    select exists (select 1 from removed);
$$;

create function public.roam_list_friends()
returns table (
    friendship_id uuid,
    friend_id uuid,
    display_name text,
    status text,
    study_seconds bigint,
    virtual_km double precision,
    virtual_latitude double precision,
    virtual_longitude double precision
)
language sql
stable
security definer
set search_path = ''
as $$
    with memberships as (
        select id, accepted_at,
            requester_id = (select auth.uid()) as outgoing,
            case when requester_id = (select auth.uid()) then recipient_id else requester_id end as peer_id
        from public.roam_friendships
        where (select auth.uid()) in (requester_id, recipient_id)
    )
    select memberships.id, profiles.user_id, profiles.display_name,
        case when memberships.accepted_at is not null then 'accepted'
            when memberships.outgoing then 'outgoing' else 'incoming' end,
        progress.study_seconds, progress.virtual_km, progress.virtual_latitude, progress.virtual_longitude
    from memberships
    join public.roam_profiles as profiles on profiles.user_id = memberships.peer_id
    left join public.roam_progress as progress on progress.user_id = profiles.user_id
        and memberships.accepted_at is not null and profiles.share_progress;
$$;

revoke execute on function public.roam_request_friend(uuid), public.roam_accept_friend(uuid),
    public.roam_remove_friend(uuid), public.roam_list_friends() from public, anon, authenticated;
grant execute on function public.roam_request_friend(uuid), public.roam_accept_friend(uuid),
    public.roam_remove_friend(uuid), public.roam_list_friends() to authenticated;

notify pgrst, 'reload schema';

commit;
