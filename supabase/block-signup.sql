-- Optional extra lock: refuse to create a login for an email that is not on
-- the allowed list. Run this after schema.sql.
-- The table rules in schema.sql already stop that person from opening quotations
-- even if this file reports an error.

create or replace function public.enforce_signup_allowlist()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.email is null or length(btrim(new.email)) = 0 or not exists (
    select 1 from public.allowed_emails e
    where lower(e.email) = lower(btrim(new.email))
  ) then
    raise exception 'This email is not on the allowed list';
  end if;
  return new;
end;
$$;

drop trigger if exists enforce_quote_builder_allowlist on auth.users;
create trigger enforce_quote_builder_allowlist
  before insert on auth.users
  for each row execute function public.enforce_signup_allowlist();
