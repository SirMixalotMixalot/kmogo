begin;

-- Keep the old display_name field for installed clients, but never store or
-- return a private nickname in it. RLS continues to protect owner-only profiles.
create or replace function public.roam_canonical_public_name()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
    new.display_name := coalesce('@' || new.username, 'Roam user');
    return new;
end;
$$;
revoke all on function public.roam_canonical_public_name() from public, anon, authenticated;
drop trigger if exists roam_public_name on public.roam_profiles;
create trigger roam_public_name before insert or update on public.roam_profiles
    for each row execute function public.roam_canonical_public_name();
update public.roam_profiles set display_name = coalesce('@' || username, 'Roam user');

-- Availability is advisory only. The existing unique index arbitrates races.
-- A boolean for a supplied public handle reveals neither email nor identity.
create or replace function public.roam_username_available(p_username text)
returns boolean language sql stable security definer set search_path = '' as $$
    select coalesce(p_username ~ '^[a-z0-9][a-z0-9_]{2,19}$'
        and not exists (select 1 from public.roam_profiles p where p.username = p_username), false);
$$;
revoke all on function public.roam_username_available(text) from public;
grant execute on function public.roam_username_available(text) to anon, authenticated;

-- Reserve the handle in the same transaction as signup, before confirmation.
-- Legacy clients without roam_username continue to create their profile on login.
create or replace function public.roam_signup_profile()
returns trigger language plpgsql security definer set search_path = '' as $$
declare handle text := lower(btrim(new.raw_user_meta_data ->> 'roam_username'));
begin
    if handle is null then return new; end if;
    if handle !~ '^[a-z0-9][a-z0-9_]{2,19}$' then
        raise exception 'Invalid username' using errcode = '22023';
    end if;
    insert into public.roam_profiles(user_id, username, display_name)
        values (new.id, handle, '@' || handle);
    return new;
end;
$$;
revoke all on function public.roam_signup_profile() from public, anon, authenticated;
drop trigger if exists roam_signup_profile on auth.users;
create trigger roam_signup_profile after insert on auth.users
    for each row execute function public.roam_signup_profile();

create or replace function public.roam_search_profiles(p_query text)
returns table (user_id uuid, display_name text, username text, friendship_id uuid, status text)
language plpgsql stable security definer set search_path = '' as $$
declare
    caller_id uuid := auth.uid();
    term text := lower(btrim(p_query, E' \t\n\r'));
begin
    if caller_id is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    if left(term, 1) = '@' then term := substr(term, 2); end if;
    if term is null or term !~ '^[a-z0-9_]{2,20}$' then return; end if;
    return query
        select p.user_id, coalesce('@' || p.username, 'Roam user'), p.username, f.id,
            case when f.accepted_at is not null then 'accepted'
                when f.requester_id = caller_id then 'outgoing'
                when f.id is not null then 'incoming' else 'none' end
        from public.roam_profiles p
        left join public.roam_friendships f
            on (f.requester_id = caller_id and f.recipient_id = p.user_id)
            or (f.recipient_id = caller_id and f.requester_id = p.user_id)
        where p.user_id <> caller_id and p.username is not null and starts_with(p.username, term)
        order by p.username limit 20;
end;
$$;

create or replace function public.roam_get_profile(p_username text)
returns table (user_id uuid, display_name text, username text, friendship_id uuid, status text,
               study_seconds bigint, virtual_km double precision)
language plpgsql stable security definer set search_path = '' as $$
declare
    caller_id uuid := auth.uid();
    requested text := lower(btrim(p_username, E' \t\n\r'));
begin
    if caller_id is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    if left(requested, 1) = '@' then requested := substr(requested, 2); end if;
    return query
        select p.user_id, coalesce('@' || p.username, 'Roam user'), p.username, f.id,
            case when p.user_id = caller_id then 'self'
                when f.accepted_at is not null then 'accepted'
                when f.requester_id = caller_id then 'outgoing'
                when f.id is not null then 'incoming' else 'none' end,
            g.study_seconds, g.virtual_km
        from public.roam_profiles p
        left join public.roam_friendships f
            on (f.requester_id = caller_id and f.recipient_id = p.user_id)
            or (f.recipient_id = caller_id and f.requester_id = p.user_id)
        left join public.roam_progress g
            on g.user_id = p.user_id and f.accepted_at is not null and p.share_progress
        where p.username = requested;
end;
$$;

create or replace function public.roam_request_friend_by_username(p_username text)
returns void language plpgsql security definer set search_path = '' as $$
declare
    caller_id uuid := auth.uid();
    requested text := lower(btrim(p_username, E' \t\n\r'));
    target_code uuid;
begin
    if caller_id is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    if left(requested, 1) = '@' then requested := substr(requested, 2); end if;
    select p.invite_code into target_code from public.roam_profiles p
        where p.username = requested and p.user_id <> caller_id;
    if target_code is null then raise exception 'Profile unavailable' using errcode = '22023'; end if;
    perform public.roam_request_friend(target_code);
end;
$$;

-- Preserve the old RPC for installed clients; the new client also receives usernames.
create or replace function public.roam_list_friend_profiles()
returns table (friendship_id uuid, friend_id uuid, display_name text, username text, status text,
               study_seconds bigint, virtual_km double precision,
               virtual_latitude double precision, virtual_longitude double precision)
language sql stable security definer set search_path = '' as $$
    with memberships as (
        select f.id, f.accepted_at, f.requester_id = auth.uid() as outgoing,
            case when f.requester_id = auth.uid() then f.recipient_id else f.requester_id end as peer_id
        from public.roam_friendships f where auth.uid() in (f.requester_id, f.recipient_id)
    )
    select m.id, p.user_id, coalesce('@' || p.username, 'Roam user'), p.username,
        case when m.accepted_at is not null then 'accepted'
            when m.outgoing then 'outgoing' else 'incoming' end,
        g.study_seconds, g.virtual_km, g.virtual_latitude, g.virtual_longitude
    from memberships m join public.roam_profiles p on p.user_id = m.peer_id
    left join public.roam_progress g on g.user_id = p.user_id and m.accepted_at is not null and p.share_progress;
$$;

create or replace function public.roam_get_passport(p_username text default null, p_user_id uuid default null)
returns table (user_id uuid, display_name text, username text, city_ids text[],
               study_seconds bigint, virtual_km double precision)
language plpgsql stable security definer set search_path = '' as $$
declare
    caller uuid := auth.uid();
    requested text := lower(btrim(p_username, E' \t\n\r'));
begin
    if caller is null then raise exception 'Sign in required' using errcode = '42501'; end if;
    if left(requested, 1) = '@' then requested := substr(requested, 2); end if;
    if p_user_id is null and (requested is null or requested !~ '^[a-z0-9][a-z0-9_]{2,19}$') then return; end if;
    return query
        select p.user_id, coalesce('@' || p.username, 'Roam user'), p.username, g.city_ids, g.study_seconds, g.virtual_km
        from public.roam_profiles p
        left join public.roam_progress g on g.user_id = p.user_id
            and (p.user_id = caller or p.share_progress)
        where ((p_user_id is not null and p.user_id = p_user_id) or (p_user_id is null and p.username = requested))
            and (p.user_id = caller or exists (
            select 1 from public.roam_friendships f where f.accepted_at is not null
                and ((f.requester_id = caller and f.recipient_id = p.user_id)
                    or (f.recipient_id = caller and f.requester_id = p.user_id))));
end;
$$;
revoke all on function public.roam_get_passport(text, uuid) from public, anon;
grant execute on function public.roam_get_passport(text, uuid) to authenticated;

create or replace function public.roam_group_snapshot(p_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
    select jsonb_build_object(
        'session', jsonb_build_object('id', s.id, 'host_id', s.host_id,
            'host_name', coalesce('@' || p.username, 'Roam user'), 'starts_at', s.starts_at,
            'km', s.km, 'pace', s.pace),
        'server_now', now(),
        'members', coalesce((select jsonb_agg(jsonb_build_object(
            'user_id', m.user_id, 'display_name', coalesce('@' || q.username, 'Roam user'),
            'status', m.status, 'study_seconds', m.study_seconds,
            'origin', m.origin, 'destination', m.destination, 'updated_at', m.updated_at
        ) order by m.joined_at, m.user_id)
        from public.roam_group_members m left join public.roam_profiles q on q.user_id = m.user_id
        where m.session_id = s.id), '[]'::jsonb))
    from public.roam_group_sessions s left join public.roam_profiles p on p.user_id = s.host_id
    where s.id = p_id;
$$;
revoke all on function public.roam_group_snapshot(uuid) from public, anon, authenticated;


create or replace function public.roam_list_friends()
returns table (friendship_id uuid, friend_id uuid, display_name text, status text,
    study_seconds bigint, virtual_km double precision,
    virtual_latitude double precision, virtual_longitude double precision)
language sql stable security definer set search_path = '' as $$
    select f.friendship_id, f.friend_id, f.display_name, f.status,
        f.study_seconds, f.virtual_km, f.virtual_latitude, f.virtual_longitude
    from public.roam_list_friend_profiles() f;
$$;
revoke all on function public.roam_list_friends() from public, anon;
grant execute on function public.roam_list_friends() to authenticated;

notify pgrst, 'reload schema';
commit;
