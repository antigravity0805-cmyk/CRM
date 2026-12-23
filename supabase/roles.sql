-- Roles: owner (admin) and master. Run once in Supabase SQL Editor AFTER schema.sql.
-- Login is by username: the app turns "masha" into "masha@crm.app" (no real mail is sent).

-- 1. Who can use the CRM and with which role
create table if not exists staff (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('owner', 'master')),
  display_name text not null,
  created_at timestamptz not null default now()
);
alter table staff enable row level security;

create or replace function is_staff() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from staff where user_id = auth.uid());
$$;
create or replace function is_owner() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from staff where user_id = auth.uid() and role = 'owner');
$$;

create policy "staff read staff" on staff for select to authenticated using (is_staff());
create policy "owner manage staff" on staff for all to authenticated using (is_owner()) with check (is_owner());

-- 2. Bookings: who took the order and whether the master has seen a cancellation
alter table bookings add column if not exists assigned_to uuid references auth.users(id);
alter table bookings add column if not exists cancel_ack_at timestamptz;

-- 3. Business settings and services: owner only
drop policy if exists "staff manage businesses" on businesses;
drop policy if exists "staff manage services" on services;
drop policy if exists "staff manage contacts" on business_contacts;
drop policy if exists "staff manage bookings" on bookings;
create policy "owner manage businesses" on businesses for all to authenticated using (is_owner()) with check (is_owner());
create policy "owner manage services" on services for all to authenticated using (is_owner()) with check (is_owner());
create policy "owner manage contacts" on business_contacts for all to authenticated using (is_owner()) with check (is_owner());
create policy "owner manage bookings" on bookings for all to authenticated using (is_owner()) with check (is_owner());
-- masters may read all bookings (to see the whole picture), but change them only through the functions below
create policy "staff read bookings" on bookings for select to authenticated using (is_staff());
-- slot locks: any staff can block a time (lunch, sick day)
-- (the existing "staff manage slot locks" policy stays)

-- 4. Actions a master can take, checked on the server
create or replace function accept_booking(p_id uuid) returns bookings
language plpgsql security definer set search_path = public as $$
declare b bookings;
begin
  if not is_staff() then raise exception 'not_staff'; end if;
  update bookings set assigned_to = auth.uid(), status = 'confirmed'
   where id = p_id and status = 'new' and assigned_to is null
   returning * into b;
  if not found then raise exception 'already_taken'; end if;
  return b;
end $$;

create or replace function master_set_status(p_id uuid, p_status text) returns bookings
language plpgsql security definer set search_path = public as $$
declare b bookings;
begin
  if not is_staff() then raise exception 'not_staff'; end if;
  -- statuses a master may set; check this list against the statuses the CRM really uses
  if p_status not in ('confirmed', 'in_progress', 'ready', 'done') then raise exception 'status_not_allowed'; end if;
  update bookings set status = p_status
   where id = p_id and assigned_to = auth.uid() and status <> 'cancelled'
   returning * into b;
  if not found then raise exception 'not_your_booking'; end if;
  return b;
end $$;

create or replace function master_ack_cancel(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_staff() then raise exception 'not_staff'; end if;
  update bookings set cancel_ack_at = now()
   where id = p_id and assigned_to = auth.uid() and status = 'cancelled' and cancel_ack_at is null;
end $$;

revoke execute on function accept_booking(uuid) from public;
revoke execute on function master_set_status(uuid, text) from public;
revoke execute on function master_ack_cancel(uuid) from public;
grant execute on function accept_booking(uuid) to authenticated;
grant execute on function master_set_status(uuid, text) to authenticated;
grant execute on function master_ack_cancel(uuid) to authenticated;

-- 5. Accounts (do this in the dashboard and SQL, not in the app):
--    Authentication -> Users -> Add user: email "masha@crm.app", password, tick "Auto Confirm User".
--    Then link the account to a role:
--    insert into staff (user_id, role, display_name)
--      select id, 'master', 'Мария' from auth.users where email = 'masha@crm.app';
--    The owner's existing account gets role 'owner' the same way.
--    Also turn OFF "Confirm email" in Authentication -> Providers -> Email.
