-- Proves the access rules, using the same anon / authenticated roles the
-- Supabase API uses. Fails the script with an exception if a check is wrong.

insert into public.allowed_emails (email, role)
values ('owner@example.com', 'owner'), ('member@example.com', 'member')
on conflict (email) do update set role = excluded.role;

grant usage on schema auth to qb_nonsuper;
grant select, insert on auth.users to qb_nonsuper;

create or replace function public._qb_fail(msg text)
returns void
language plpgsql
as $$
begin
  raise exception 'ACCESS CHECK FAILED: %', msg;
end;
$$;

do $$
declare listed boolean; cap bigint; mime_ok boolean;
begin
  select b.public = false, b.file_size_limit, 'image/jpeg' = any(b.allowed_mime_types)
    into listed, cap, mime_ok
  from storage.buckets b where b.id = 'quote-photos';
  if listed is not true then perform public._qb_fail('photo bucket is public or missing'); end if;
  if cap is distinct from 409600 then perform public._qb_fail('photo bucket cap is ' || coalesce(cap::text, 'null')); end if;
  if mime_ok is not true then perform public._qb_fail('photo bucket accepts more than JPEG'); end if;
end $$;

-- Session user must not be a superuser, or the last-owner trigger steps aside.
set session authorization qb_nonsuper;

-- ---------- anonymous (no login) ----------
set role anon;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', '', false);

do $$
declare n int;
begin
  if public.my_access() is not null then
    perform public._qb_fail('anon my_access should be null');
  end if;
  if public.is_allowed() then
    perform public._qb_fail('anon is_allowed should be false');
  end if;
  select count(*) into n from public.quotes;
  if n <> 0 then perform public._qb_fail('anon can read quotes'); end if;
  select count(*) into n from public.allowed_emails;
  if n <> 0 then perform public._qb_fail('anon can read the allowlist'); end if;
  select count(*) into n from public.line_items;
  if n <> 0 then perform public._qb_fail('anon can read line items'); end if;
  select count(*) into n from public.counters;
  if n <> 0 then perform public._qb_fail('anon can read counters'); end if;
  select count(*) into n from storage.objects;
  if n <> 0 then perform public._qb_fail('anon can read photo files'); end if;
  begin
    perform public.save_quote_body('anon-quote', '{"docNo":"X"}'::jsonb);
    perform public._qb_fail('anon save_quote_body was allowed');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
  end;
  begin
    perform public.increment_counter('docno_month_202611');
    perform public._qb_fail('anon increment_counter was allowed');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
    if sqlerrm not ilike '%not allowed%' then
      perform public._qb_fail('anon increment error was: ' || sqlerrm);
    end if;
  end;
  begin
    insert into storage.objects (bucket_id, name) values ('quote-photos', 'anon/p.jpg');
    perform public._qb_fail('anon photo upload was allowed');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
  end;
  begin
    insert into public.quotes (id, body) values ('anon-direct', '{}'::jsonb);
    perform public._qb_fail('anon direct quote insert was allowed');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
  end;
end $$;

-- ---------- signed in, email not on the list ----------
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111","email":"stranger@example.com","role":"authenticated"}', false);
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);

do $$
declare n int;
begin
  if public.my_access() is not null then
    perform public._qb_fail('stranger my_access should be null');
  end if;
  if public.is_allowed() then
    perform public._qb_fail('stranger is_allowed should be false');
  end if;
  select count(*) into n from public.quotes;
  if n <> 0 then perform public._qb_fail('stranger can read quotes'); end if;
  begin
    perform public.save_quote_body('stranger-quote', '{"docNo":"X","items":[]}'::jsonb);
    perform public._qb_fail('stranger save_quote_body was allowed');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
  end;
  begin
    perform public.increment_counter('docno_month_202611');
    perform public._qb_fail('stranger increment_counter was allowed');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
    if sqlerrm not ilike '%not allowed%' then
      perform public._qb_fail('stranger increment error was: ' || sqlerrm);
    end if;
  end;
  begin
    insert into storage.objects (bucket_id, name) values ('quote-photos', 'stranger/p.jpg');
    perform public._qb_fail('stranger photo upload was allowed');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
  end;
  begin
    insert into public.allowed_emails (email, role) values ('evil@example.com', 'owner');
    perform public._qb_fail('stranger added themselves to the allowlist');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
  end;
end $$;

-- ---------- owner can write, photos stay out of the database ----------
select set_config('request.jwt.claims', '{"sub":"22222222-2222-2222-2222-222222222222","email":"owner@example.com","role":"authenticated"}', false);
select set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222222', false);

do $$
declare
  n int;
  body_text text;
  photos text[];
  updated bigint;
begin
  if public.my_access() is distinct from 'owner' then
    perform public._qb_fail('owner my_access returned ' || coalesce(public.my_access(), 'null'));
  end if;
  perform public.save_quote_body(
    'q-roof',
    jsonb_build_object(
      'docNo', 'M/RQ261101',
      'docType', 'quotation',
      'docDate', '2026-11-01',
      'tracking', jsonb_build_object('trackResult', 'Pending'),
      'items', jsonb_build_array(jsonb_build_object(
        'id', 'it1',
        'qty', '2',
        'price', '100',
        'total', '200',
        'descriptions', jsonb_build_array(jsonb_build_object('html', 'Roof waterproofing')),
        'photos', jsonb_build_array(jsonb_build_object(
          'id', 'ph1',
          'original', 'data:image/jpeg;base64,AAAA',
          'marks', jsonb_build_array()
        ))
      ))
    )
  );
  select count(*) into n from public.quotes where id = 'q-roof';
  if n <> 1 then perform public._qb_fail('owner quote was not saved'); end if;
  select q.body::text, q.updated_at into body_text, updated from public.quotes q where q.id = 'q-roof';
  if body_text ilike '%original%' then
    perform public._qb_fail('photo bytes were stored in the database');
  end if;
  if body_text not ilike '%ph1%' then
    perform public._qb_fail('photo id was dropped from the quotation');
  end if;
  if updated <> 0 then
    perform public._qb_fail('saving the body changed updated_at');
  end if;
  select li.photo_ids into photos from public.line_items li where li.quote_id = 'q-roof';
  if photos is distinct from array['ph1']::text[] then
    perform public._qb_fail('line item photo id was not stored');
  end if;
  select count(*) into n from public.line_items where quote_id = 'q-roof' and descriptions::text ilike '%Roof waterproofing%';
  if n <> 1 then perform public._qb_fail('line item description was not stored'); end if;

  update public.quotes set total = 'RM 200.00', updated_at = 1000, client = 'Ada' where id = 'q-roof';
  insert into storage.objects (bucket_id, name) values ('quote-photos', 'q-roof/ph1.jpg');
  select count(*) into n from storage.objects where name = 'q-roof/ph1.jpg';
  if n <> 1 then perform public._qb_fail('owner could not store a photo file'); end if;

  insert into public.allowed_emails (email, role) values ('newteammate@example.com', 'member');
  select count(*) into n from public.allowed_emails where email = 'newteammate@example.com';
  if n <> 1 then perform public._qb_fail('owner could not add an email'); end if;
end $$;

-- ---------- a teammate sees the same quotation and the same photo ----------
select set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333333","email":"member@example.com","role":"authenticated"}', false);

do $$
declare n int; seq bigint;
begin
  if public.my_access() is distinct from 'member' then
    perform public._qb_fail('member my_access returned ' || coalesce(public.my_access(), 'null'));
  end if;
  select count(*) into n from public.quotes where id = 'q-roof' and client = 'Ada';
  if n <> 1 then perform public._qb_fail('member cannot read the shared quotation'); end if;
  select count(*) into n from public.line_items where quote_id = 'q-roof';
  if n <> 1 then perform public._qb_fail('member cannot read line items'); end if;
  select count(*) into n from storage.objects where name = 'q-roof/ph1.jpg';
  if n <> 1 then perform public._qb_fail('member cannot read the photo file'); end if;
  select count(*) into n from public.allowed_emails;
  if n <> 0 then perform public._qb_fail('member can read the allowlist'); end if;
  begin
    insert into public.allowed_emails (email, role) values ('sneak@example.com', 'member');
    perform public._qb_fail('member added an email');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
  end;
  -- A hidden row is simply not deleted. This must not raise, and must not stick.
  delete from public.allowed_emails where email = 'owner@example.com';
  if public.my_access() is distinct from 'member' then
    perform public._qb_fail('member access changed after the delete attempt');
  end if;

  seq := public.increment_counter('docno_month_202611');
  if seq <> 1 then perform public._qb_fail('first counter value was ' || seq); end if;
  seq := public.increment_counter('docno_month_202611');
  if seq <> 2 then perform public._qb_fail('second counter value was ' || seq); end if;
  seq := public.raise_counter_at_least('docno_month_202611', 1);
  if seq <> 2 then perform public._qb_fail('counter was lowered to ' || seq); end if;
  begin
    update public.counters set value = 0 where key = 'docno_month_202611';
    if found then perform public._qb_fail('member updated the counter directly'); end if;
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
  end;
  select value into seq from public.counters where key = 'docno_month_202611';
  if seq <> 2 then perform public._qb_fail('counter is ' || coalesce(seq::text, 'null') || ' after a direct write'); end if;

  update public.quotes set result = 'Follow up' where id = 'q-roof';
  select count(*) into n from public.quotes where id = 'q-roof' and result = 'Follow up';
  if n <> 1 then perform public._qb_fail('member could not update the shared quotation'); end if;
end $$;

-- stranger still sees nothing after the team has saved data
select set_config('request.jwt.claims', '{"email":"stranger@example.com","role":"authenticated"}', false);
do $$
declare n int;
begin
  select count(*) into n from public.quotes;
  if n <> 0 then perform public._qb_fail('stranger can read quotes that exist'); end if;
  select count(*) into n from storage.objects;
  if n <> 0 then perform public._qb_fail('stranger can read photo files that exist'); end if;
  update public.quotes set total = 'HACKED' where id = 'q-roof';
  if found then perform public._qb_fail('stranger update matched a quotation'); end if;
  delete from public.quotes where id = 'q-roof';
  if found then perform public._qb_fail('stranger delete matched a quotation'); end if;
  delete from storage.objects where name = 'q-roof/ph1.jpg';
  if found then perform public._qb_fail('stranger delete matched a photo'); end if;
end $$;

set role anon;
do $$
declare n int;
begin
  select count(*) into n from public.quotes;
  if n <> 0 then perform public._qb_fail('anon can read quotes that exist'); end if;
  select count(*) into n from storage.objects;
  if n <> 0 then perform public._qb_fail('anon can read photo files that exist'); end if;
  update public.quotes set client = 'HACKED' where id = 'q-roof';
  if found then perform public._qb_fail('anon update matched a quotation'); end if;
end $$;

-- ---------- removing someone cuts off access that their old login still has ----------
set role authenticated;
select set_config('request.jwt.claims', '{"email":"owner@example.com","role":"authenticated"}', false);
delete from public.allowed_emails where email = 'member@example.com';
select set_config('request.jwt.claims', '{"email":"member@example.com","role":"authenticated"}', false);
do $$
declare n int;
begin
  if public.is_allowed() then perform public._qb_fail('removed member is still allowed'); end if;
  select count(*) into n from public.quotes;
  if n <> 0 then perform public._qb_fail('removed member can still read quotes'); end if;
  begin
    perform public.save_quote_body('q-after-removal', '{"docNo":"NO"}'::jsonb);
    perform public._qb_fail('removed member saved a quotation');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
  end;
end $$;

-- confirm the stranger update did not stick, using the owner's login
select set_config('request.jwt.claims', '{"email":"owner@example.com","role":"authenticated"}', false);
do $$
declare total_text text; n int;
begin
  select total into total_text from public.quotes where id = 'q-roof';
  if total_text is distinct from 'RM 200.00' then
    perform public._qb_fail('quotation total changed to ' || coalesce(total_text, 'null'));
  end if;
  select count(*) into n from public.quotes where id = 'q-roof';
  if n <> 1 then perform public._qb_fail('quotation was deleted by someone outside the list'); end if;
  select count(*) into n from storage.objects where name = 'q-roof/ph1.jpg';
  if n <> 1 then perform public._qb_fail('photo was deleted by someone outside the list'); end if;
end $$;

-- ---------- last owner cannot be removed or demoted ----------
do $$
begin
  begin
    delete from public.allowed_emails where email = 'owner@example.com';
    perform public._qb_fail('sole owner was removed');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
    if sqlerrm not ilike '%last owner%' then
      perform public._qb_fail('sole-owner delete error was: ' || sqlerrm);
    end if;
  end;
  begin
    update public.allowed_emails set role = 'member' where email = 'owner@example.com';
    perform public._qb_fail('sole owner was demoted');
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
    if sqlerrm not ilike '%last owner%' then
      perform public._qb_fail('sole-owner demote error was: ' || sqlerrm);
    end if;
  end;
end $$;

-- A second owner can be removed. The original owner remains.
insert into public.allowed_emails (email, role) values ('second@example.com', 'owner');
delete from public.allowed_emails where email = 'second@example.com';
do $$
declare n int;
begin
  select count(*) into n from public.allowed_emails where email = 'second@example.com';
  if n <> 0 then perform public._qb_fail('second owner could not be removed'); end if;
  select count(*) into n from public.allowed_emails where email = 'owner@example.com' and role = 'owner';
  if n <> 1 then perform public._qb_fail('original owner is missing'); end if;
end $$;

-- ---------- signup trigger ----------
reset role;
do $$
begin
  begin
    insert into auth.users (id, email)
    values ('44444444-4444-4444-4444-444444444444', 'nobody@example.com');
    raise exception 'ACCESS CHECK FAILED: signup for an unlisted email was allowed';
  exception when others then
    if sqlerrm ilike '%ACCESS CHECK FAILED%' then raise; end if;
    if sqlerrm not ilike '%not on the allowed list%' then
      raise exception 'ACCESS CHECK FAILED: signup error was: %', sqlerrm;
    end if;
  end;
  insert into auth.users (id, email)
  values ('55555555-5555-5555-5555-555555555555', 'Owner@Example.com');
end $$;

do $$
declare n int;
begin
  select count(*) into n from auth.users where email = 'nobody@example.com';
  if n <> 0 then perform public._qb_fail('unlisted user row exists'); end if;
  select count(*) into n from auth.users where email = 'Owner@Example.com';
  if n <> 1 then perform public._qb_fail('allowlisted signup did not create a user'); end if;
end $$;

select 'all access checks passed' as result;
