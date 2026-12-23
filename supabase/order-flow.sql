-- Order flow: a new online booking creates an order in stage "Заявка" (new).
-- When a master accepts it, the order moves to "Диагностика" (diag).
-- Run once in Supabase SQL Editor AFTER roles.sql.

-- 1. Link each order to its booking (one order per booking)
alter table deals add column if not exists booking_id uuid references bookings(id) on delete set null;
create unique index if not exists deals_booking_id_key on deals(booking_id);

-- 2. New booking -> order in "Заявка"
create or replace function make_order_from_booking() returns trigger
language plpgsql security definer set search_path = public as $$
declare cid text;
begin
  -- reuse the client if this business already has a contact with the same phone
  select id into cid from contacts where business = new.business and phone = new.client_phone limit 1;
  if cid is null then
    cid := gen_random_uuid()::text;
    insert into contacts (id, name, phone, business) values (cid, new.client_name, new.client_phone, new.business);
  end if;
  insert into deals (id, title, contact_id, stage, vehicle, scheduled_at, business, booking_id)
  values (gen_random_uuid()::text, new.service_name, cid, 'new', new.car, new.starts_at, new.business, new.id)
  on conflict (booking_id) do nothing;
  return new;
end $$;

drop trigger if exists booking_to_order on bookings;
create trigger booking_to_order after insert on bookings
  for each row execute function make_order_from_booking();

-- 3. Accepting a booking also moves its order to "Диагностика"
create or replace function accept_booking(p_id uuid) returns bookings
language plpgsql security definer set search_path = public as $$
declare b bookings;
begin
  if not is_staff() then raise exception 'not_staff'; end if;
  update bookings set assigned_to = auth.uid(), status = 'confirmed'
   where id = p_id and status = 'new' and assigned_to is null
   returning * into b;
  if not found then raise exception 'already_taken'; end if;
  update deals set stage = 'diag' where booking_id = p_id and stage = 'new';
  return b;
end $$;
