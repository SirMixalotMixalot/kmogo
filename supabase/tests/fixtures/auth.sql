-- Disposable CI database only. This models the Supabase auth boundary needed by
-- SQL/RLS regression tests; it is not an implementation of Supabase Auth.
create role anon nologin;
create role authenticated nologin;
create schema auth;
create table auth.users (
    id uuid primary key, aud text, role text, email text,
    raw_app_meta_data jsonb, raw_user_meta_data jsonb,
    created_at timestamptz, updated_at timestamptz
);
create function auth.uid() returns uuid language sql stable as $$
    select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;
grant usage on schema auth to anon, authenticated;
grant execute on function auth.uid() to anon, authenticated;
