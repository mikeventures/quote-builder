-- Local stand-in for the Supabase roles, auth schema, and storage tables.
-- The production schema (supabase/schema.sql) expects these to already exist.
-- Do not run this file in the Supabase SQL editor.

create schema if not exists auth;

create or replace function auth.jwt()
returns jsonb
language sql
stable
as $$
  select case
    when coalesce(current_setting('request.jwt.claims', true), '') = '' then null
    else current_setting('request.jwt.claims', true)::jsonb
  end;
$$;

create or replace function auth.uid()
returns uuid
language sql
stable
as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;

create table if not exists auth.users (
  id uuid primary key default gen_random_uuid(),
  email text
);

do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'qb_nonsuper') then
    create role qb_nonsuper nologin nosuperuser;
  end if;
end $$;

grant anon to qb_nonsuper;
grant authenticated to qb_nonsuper;
grant qb_nonsuper to current_user;

create schema if not exists storage;

create table if not exists storage.buckets (
  id text primary key,
  name text not null,
  public boolean default false,
  file_size_limit bigint,
  allowed_mime_types text[]
);

create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text,
  name text,
  owner uuid,
  unique (bucket_id, name)
);

alter table storage.objects enable row level security;
