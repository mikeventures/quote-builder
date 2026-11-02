-- RenoHaus Quote Builder — run this once in the Supabase SQL editor.
-- It creates the shared tables, the photo bucket, and the access rules.
-- Safe to run again: existing tables are left in place and rules are replaced.

-- Who may sign in. The owner adds teammates from the website after signing in.
-- Add the first owner yourself (see SETUP.md) before anyone creates an account.
create table if not exists public.allowed_emails (
  email text primary key,
  role text not null default 'member' check (role in ('owner', 'member')),
  added_at timestamptz not null default now()
);

-- One row per quotation or invoice. The body holds the text, layout, and line-item
-- content. Photo pixels are not stored here.
create table if not exists public.quotes (
  id text primary key,
  doc_no text not null default '',
  doc_type text not null default 'quotation',
  client text not null default '',
  doc_date text not null default '',
  result text not null default '',
  total text not null default '',
  updated_at bigint not null default 0,
  deleted_at bigint,
  created_by text,
  body jsonb not null default '{}'::jsonb
);

create index if not exists quotes_updated_at_idx on public.quotes (updated_at desc);

-- Line items copied out of the quotation body on every save, so they are real rows
-- and not only a blob inside the quotation.
create table if not exists public.line_items (
  id bigint generated always as identity primary key,
  quote_id text not null references public.quotes (id) on delete cascade,
  position int not null,
  item_id text,
  qty text,
  price text,
  total text,
  descriptions jsonb not null default '[]'::jsonb,
  photo_ids text[] not null default '{}'
);

create index if not exists line_items_quote_id_idx on public.line_items (quote_id);

-- Shared M/RQ and M/IV running numbers. Only the functions below may change these.
create table if not exists public.counters (
  key text primary key,
  value bigint not null
);

-- ---------------------------------------------------------------------------
-- Helpers. security definer so the check can read the allowlist even when the
-- signed-in person is not allowed to list every email.
-- ---------------------------------------------------------------------------

create or replace function public.current_email()
returns text
language sql
stable
security invoker
set search_path = public
as $$
  select nullif(lower(btrim(coalesce(
    auth.jwt() ->> 'email',
    auth.jwt() -> 'user_metadata' ->> 'email',
    ''
  ))), '');
$$;

create or replace function public.is_allowed()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.allowed_emails e
    where lower(e.email) = public.current_email()
  );
$$;

create or replace function public.is_owner()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.allowed_emails e
    where lower(e.email) = public.current_email()
      and e.role = 'owner'
  );
$$;

-- Returns 'owner', 'member', or null. Used by the sign-in screen.
create or replace function public.my_access()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select e.role
  from public.allowed_emails e
  where lower(e.email) = public.current_email()
  limit 1;
$$;

-- Remove inline photo bytes if a client sends them. Pixels belong in Storage.
create or replace function public.strip_photo_binaries(p_body jsonb)
returns jsonb
language sql
immutable
set search_path = public
as $$
  select case
    when p_body is null then '{}'::jsonb
    when jsonb_typeof(p_body -> 'items') is distinct from 'array' then p_body
    else jsonb_set(
      p_body,
      '{items}',
      coalesce((
        select jsonb_agg(
          case
            when jsonb_typeof(item -> 'photos') = 'array' then
              jsonb_set(
                item,
                '{photos}',
                coalesce((
                  select jsonb_agg(ph - 'original' order by pord)
                  from jsonb_array_elements(item -> 'photos') with ordinality as pp(ph, pord)
                ), '[]'::jsonb)
              )
            else item
          end
          order by ord
        )
        from jsonb_array_elements(p_body -> 'items') with ordinality as t(item, ord)
      ), '[]'::jsonb)
    )
  end;
$$;

create or replace function public.save_quote_body(p_id text, p_body jsonb)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_body jsonb;
begin
  if p_id is null or length(btrim(p_id)) = 0 then
    raise exception 'missing quote id';
  end if;
  v_body := public.strip_photo_binaries(coalesce(p_body, '{}'::jsonb));

  insert into public.quotes (id, body)
  values (p_id, v_body)
  on conflict (id) do update
    set body = excluded.body;

  if not exists (select 1 from public.quotes q where q.id = p_id) then
    raise exception 'not allowed';
  end if;

  update public.quotes q
  set
    doc_no = coalesce(nullif(v_body ->> 'docNo', ''), q.doc_no),
    doc_type = case
      when v_body ? 'docType' then
        case when v_body ->> 'docType' = 'invoice' then 'invoice' else 'quotation' end
      else q.doc_type
    end,
    doc_date = coalesce(v_body ->> 'docDate', q.doc_date),
    result = coalesce(v_body #>> '{tracking,trackResult}', q.result)
  where q.id = p_id;

  delete from public.line_items where quote_id = p_id;

  insert into public.line_items (quote_id, position, item_id, qty, price, total, descriptions, photo_ids)
  select
    p_id,
    (t.ord - 1)::int,
    t.item ->> 'id',
    t.item ->> 'qty',
    t.item ->> 'price',
    t.item ->> 'total',
    coalesce(t.item -> 'descriptions', '[]'::jsonb),
    case
      when jsonb_typeof(t.item -> 'photos') = 'array' then coalesce((
        select array_agg(ph ->> 'id' order by pord)
        from jsonb_array_elements(t.item -> 'photos') with ordinality as pp(ph, pord)
      ), '{}'::text[])
      else '{}'::text[]
    end
  from jsonb_array_elements(coalesce(v_body -> 'items', '[]'::jsonb)) with ordinality as t(item, ord);
end;
$$;

create or replace function public.increment_counter(p_key text)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v bigint;
begin
  if not public.is_allowed() then
    raise exception 'not allowed';
  end if;
  if p_key is null or p_key !~ '^(docno_month_|invno_month_)[0-9]{6}$' then
    raise exception 'invalid counter';
  end if;
  insert into public.counters as c (key, value)
  values (p_key, 1)
  on conflict (key) do update
    set value = c.value + 1
  returning value into v;
  return v;
end;
$$;

-- Never lowers a counter, so two devices cannot hand out the same number.
create or replace function public.raise_counter_at_least(p_key text, p_value bigint)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v bigint;
begin
  if not public.is_allowed() then
    raise exception 'not allowed';
  end if;
  if p_key is null or p_key !~ '^(docno_month_|invno_month_)[0-9]{6}$' then
    raise exception 'invalid counter';
  end if;
  if p_value is null or p_value < 1 then
    raise exception 'invalid counter value';
  end if;
  insert into public.counters as c (key, value)
  values (p_key, p_value)
  on conflict (key) do update
    set value = greatest(c.value, excluded.value)
  returning value into v;
  return v;
end;
$$;

create or replace function public.protect_allowed_emails()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  session_is_super boolean;
  other_owners int;
begin
  select r.rolsuper into session_is_super
  from pg_roles r
  where r.rolname = session_user;

  if tg_op = 'INSERT' or tg_op = 'UPDATE' then
    new.email := lower(btrim(new.email));
    if new.role is null then
      new.role := 'member';
    end if;
  end if;

  -- The SQL editor (a superuser) can repair a mistaken owner email.
  -- Signed-in users of the website are not superusers, so the checks below apply to them.
  if coalesce(session_is_super, false) then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if tg_op = 'DELETE' and old.role = 'owner' then
    select count(*) into other_owners
    from public.allowed_emails
    where role = 'owner' and lower(email) <> lower(old.email);
    if other_owners < 1 then
      raise exception 'The last owner cannot be removed';
    end if;
    return old;
  end if;

  if tg_op = 'UPDATE' and old.role = 'owner' and new.role is distinct from 'owner' then
    select count(*) into other_owners
    from public.allowed_emails
    where role = 'owner' and lower(email) <> lower(old.email);
    if other_owners < 1 then
      raise exception 'The last owner cannot be changed to a member';
    end if;
  end if;

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

drop trigger if exists protect_allowed_emails_trg on public.allowed_emails;
create trigger protect_allowed_emails_trg
  before insert or update or delete on public.allowed_emails
  for each row execute function public.protect_allowed_emails();

-- ---------------------------------------------------------------------------
-- Access rules. Grants below match what the Supabase API gives the anon and
-- authenticated roles. The policies are what actually allow or refuse a request.
-- ---------------------------------------------------------------------------

alter table public.allowed_emails enable row level security;
alter table public.quotes enable row level security;
alter table public.line_items enable row level security;
alter table public.counters enable row level security;

alter table public.allowed_emails force row level security;
alter table public.quotes force row level security;
alter table public.line_items force row level security;
alter table public.counters force row level security;

drop policy if exists allowed_emails_select on public.allowed_emails;
drop policy if exists allowed_emails_insert on public.allowed_emails;
drop policy if exists allowed_emails_update on public.allowed_emails;
drop policy if exists allowed_emails_delete on public.allowed_emails;

create policy allowed_emails_select on public.allowed_emails
  for select to authenticated
  using (public.is_owner());

create policy allowed_emails_insert on public.allowed_emails
  for insert to authenticated
  with check (public.is_owner());

create policy allowed_emails_update on public.allowed_emails
  for update to authenticated
  using (public.is_owner())
  with check (public.is_owner());

create policy allowed_emails_delete on public.allowed_emails
  for delete to authenticated
  using (public.is_owner());

drop policy if exists quotes_select on public.quotes;
drop policy if exists quotes_insert on public.quotes;
drop policy if exists quotes_update on public.quotes;
drop policy if exists quotes_delete on public.quotes;

create policy quotes_select on public.quotes
  for select to authenticated
  using (public.is_allowed());

create policy quotes_insert on public.quotes
  for insert to authenticated
  with check (public.is_allowed());

create policy quotes_update on public.quotes
  for update to authenticated
  using (public.is_allowed())
  with check (public.is_allowed());

create policy quotes_delete on public.quotes
  for delete to authenticated
  using (public.is_allowed());

drop policy if exists line_items_select on public.line_items;
drop policy if exists line_items_insert on public.line_items;
drop policy if exists line_items_update on public.line_items;
drop policy if exists line_items_delete on public.line_items;

create policy line_items_select on public.line_items
  for select to authenticated
  using (public.is_allowed());

create policy line_items_insert on public.line_items
  for insert to authenticated
  with check (public.is_allowed());

create policy line_items_update on public.line_items
  for update to authenticated
  using (public.is_allowed())
  with check (public.is_allowed());

create policy line_items_delete on public.line_items
  for delete to authenticated
  using (public.is_allowed());

-- Counters can be read by the team. Changes go through increment_counter /
-- raise_counter_at_least, which refuse anyone who is not on the allowlist.
drop policy if exists counters_select on public.counters;
create policy counters_select on public.counters
  for select to authenticated
  using (public.is_allowed());

grant usage on schema public to anon, authenticated;

grant select, insert, update, delete on public.allowed_emails to anon, authenticated;
grant select, insert, update, delete on public.quotes to anon, authenticated;
grant select, insert, update, delete on public.line_items to anon, authenticated;
grant select, insert, update, delete on public.counters to anon, authenticated;
grant usage, select on all sequences in schema public to anon, authenticated;

revoke all on function public.my_access() from public;
revoke all on function public.is_allowed() from public;
revoke all on function public.is_owner() from public;
revoke all on function public.current_email() from public;
revoke all on function public.strip_photo_binaries(jsonb) from public;
revoke all on function public.save_quote_body(text, jsonb) from public;
revoke all on function public.increment_counter(text) from public;
revoke all on function public.raise_counter_at_least(text, bigint) from public;

grant execute on function public.my_access() to anon, authenticated;
grant execute on function public.is_allowed() to anon, authenticated;
grant execute on function public.is_owner() to anon, authenticated;
grant execute on function public.current_email() to anon, authenticated;
grant execute on function public.strip_photo_binaries(jsonb) to anon, authenticated;
grant execute on function public.save_quote_body(text, jsonb) to anon, authenticated;
grant execute on function public.increment_counter(text) to anon, authenticated;
grant execute on function public.raise_counter_at_least(text, bigint) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Photo files. Private bucket, 400KB cap, JPEG only. The browser aims for ~200KB.
-- ---------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('quote-photos', 'quote-photos', false, 409600, array['image/jpeg']::text[])
on conflict (id) do update
set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

alter table storage.objects enable row level security;

drop policy if exists quote_photos_select on storage.objects;
drop policy if exists quote_photos_insert on storage.objects;
drop policy if exists quote_photos_update on storage.objects;
drop policy if exists quote_photos_delete on storage.objects;

create policy quote_photos_select on storage.objects
  for select to authenticated
  using (bucket_id = 'quote-photos' and public.is_allowed());

create policy quote_photos_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'quote-photos' and public.is_allowed());

create policy quote_photos_update on storage.objects
  for update to authenticated
  using (bucket_id = 'quote-photos' and public.is_allowed())
  with check (bucket_id = 'quote-photos' and public.is_allowed());

create policy quote_photos_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'quote-photos' and public.is_allowed());

grant usage on schema storage to anon, authenticated;
grant select on storage.buckets to anon, authenticated;
grant select, insert, update, delete on storage.objects to anon, authenticated;

-- Next, run supabase/block-signup.sql.
-- Then add the owner (use the real email address):
--   insert into public.allowed_emails (email, role) values ('you@example.com', 'owner');
