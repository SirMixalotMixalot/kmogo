begin;

-- Read-only attendance for actual members, including people who left. No invite
-- token is persisted in personal history or needed by this narrow RPC.
create or replace function public.roam_group_history(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
    if auth.uid() is null or not exists (
        select 1 from public.roam_group_members m
        join public.roam_group_sessions s on s.id = m.session_id
        where m.session_id = p_id and m.user_id = auth.uid()
            and s.ends_at >= now() - interval '7 days'
    ) then
        raise exception 'Group unavailable' using errcode = '42501';
    end if;
    return public.roam_group_snapshot(p_id);
end;
$$;
revoke all on function public.roam_group_history(uuid) from public, anon;
grant execute on function public.roam_group_history(uuid) to authenticated;
notify pgrst, 'reload schema';
commit;
