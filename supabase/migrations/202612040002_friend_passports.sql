begin;

-- IDs from the app's existing city catalogue, not photos, GPS history or private
-- study sessions. NULL distinguishes an older client from an empty collection.
alter table public.roam_progress add column if not exists city_ids text[];
do $$
begin
    if not exists (select 1 from pg_constraint where conrelid = 'public.roam_progress'::regclass
        and conname = 'roam_progress_city_ids_size') then
        alter table public.roam_progress add constraint roam_progress_city_ids_size check (
            city_ids is null or (cardinality(city_ids) <= 128
                and (cardinality(city_ids) = 0 or array_ndims(city_ids) = 1)
                and array_position(city_ids, null) is null
                and coalesce(octet_length(array_to_string(city_ids, ',')), 0) <= 8192));
    end if;
end;
$$;

-- Preserve existing profile/friends RPC signatures for installed app versions.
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
        select p.user_id, p.display_name, p.username, g.city_ids, g.study_seconds, g.virtual_km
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

notify pgrst, 'reload schema';
commit;
