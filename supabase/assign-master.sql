-- Accepting a request: a master accepts it for himself; the owner gives it to a chosen master.
-- Also moves the order to "Диагностика". Run once in Supabase SQL Editor (safe to re-run).

-- 1. Replace the old one-argument version
drop function if exists accept_booking(uuid);

create or replace function accept_booking(p_id uuid, p_master uuid default null) returns bookings
language plpgsql security definer set search_path = public as $$
declare b bookings; who uuid;
begin
  if not is_staff() then raise exception 'not_staff'; end if;
  who := auth.uid();
  if p_master is not null then
    if not is_owner() then raise exception 'owner_only'; end if;
    if not exists (select 1 from staff where user_id = p_master and role = 'master') then
      raise exception 'not_a_master';
    end if;
    who := p_master;
  end if;
  update bookings set assigned_to = who, status = 'confirmed'
   where id = p_id and status = 'new' and assigned_to is null
   returning * into b;
  if not found then raise exception 'already_taken'; end if;
  update deals set stage = 'diag' where booking_id = p_id and stage = 'new';
  return b;
end $$;

revoke execute on function accept_booking(uuid, uuid) from public;
grant execute on function accept_booking(uuid, uuid) to authenticated;

-- 2. Orders of requests that were already accepted but stayed in "Заявка"
update deals set stage = 'diag'
where stage = 'new' and booking_id in (select id from bookings where status = 'confirmed');
