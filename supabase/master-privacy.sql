-- A master sees only his own work; the owner sees everything (unchanged).
-- Run once in Supabase SQL Editor AFTER staff-rules.sql (safe to re-run).

-- Orders: only the ones assigned to him
drop policy if exists "staff read deals" on deals;
create policy "master read own deals" on deals for select to authenticated using (
  exists (select 1 from bookings b where b.id = deals.booking_id and b.assigned_to = auth.uid())
);

-- Bookings: new requests (to accept them) and his own; no other masters' work and no prices of others
drop policy if exists "staff read bookings" on bookings;
create policy "master read new or own bookings" on bookings for select to authenticated using (
  status = 'new' or assigned_to = auth.uid()
);

-- Contacts: only clients of his own orders
drop policy if exists "staff read contacts" on contacts;
create policy "master read own clients" on contacts for select to authenticated using (
  exists (
    select 1 from deals d join bookings b on b.id = d.booking_id
    where d.contact_id::text = contacts.id::text and b.assigned_to = auth.uid()
  )
);

-- Tasks: masters do not see them at all
drop policy if exists "staff read tasks" on tasks;
