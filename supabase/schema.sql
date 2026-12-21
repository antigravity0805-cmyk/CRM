-- ============ 1. Businesses and services (readable by everyone) ============
create table if not exists businesses (
  slug text primary key,
  name text not null,
  address text default '',
  work_from int default 9,
  work_to int default 19,
  slot_minutes int default 60,
  days_ahead int default 7,
  closed_weekdays int[] default '{0}'
);

create table if not exists services (
  id text not null,
  business text not null references businesses(slug) on delete cascade,
  name text not null,
  description text default '',
  price numeric not null,
  duration int not null,
  active boolean default true,
  primary key (business, id)
);

-- Owner's phone for notifications: staff and the server function only, never public
create table if not exists business_contacts (
  business text primary key references businesses(slug) on delete cascade,
  owner_phone text not null
);

-- ============ 2. Bookings with client data (staff only) ============
create table if not exists bookings (
  id uuid primary key default gen_random_uuid(),
  business text not null references businesses(slug) on delete cascade,
  service_id text not null,
  service_name text not null,
  price numeric not null,
  starts_at timestamptz not null,
  client_name text not null,
  client_phone text not null,
  car text default '',
  comment text default '',
  status text default 'new',
  created_at timestamptz default now()
);

-- ============ 3. Busy times: only the start time, no personal data ============
create table if not exists slot_locks (
  business text not null references businesses(slug) on delete cascade,
  starts_at timestamptz not null,
  primary key (business, starts_at)
);

-- ============ Access rules ============
alter table businesses enable row level security;
alter table services enable row level security;
alter table business_contacts enable row level security;
alter table bookings enable row level security;
alter table slot_locks enable row level security;

create policy "public read businesses" on businesses for select to anon, authenticated using (true);
create policy "public read services" on services for select to anon, authenticated using (true);
create policy "public read slot locks" on slot_locks for select to anon, authenticated using (true);

create policy "staff manage businesses" on businesses for all to authenticated using (true) with check (true);
create policy "staff manage services" on services for all to authenticated using (true) with check (true);
create policy "staff manage contacts" on business_contacts for all to authenticated using (true) with check (true);
create policy "staff manage bookings" on bookings for all to authenticated using (true) with check (true);
create policy "staff manage slot locks" on slot_locks for all to authenticated using (true) with check (true);

-- ============ 4. Booking function: checks and books in one step ============
-- If two people press the button at the same moment, the primary key on slot_locks lets only one through.
create or replace function book_slot(
  p_business text, p_service_id text, p_starts_at timestamptz,
  p_name text, p_phone text, p_car text default '', p_comment text default ''
) returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v_svc services%rowtype;
  v_id uuid;
begin
  if length(trim(p_name)) < 2 then raise exception 'invalid_name'; end if;
  if length(regexp_replace(p_phone, '\D', '', 'g')) < 10 then raise exception 'invalid_phone'; end if;
  if p_starts_at <= now() then raise exception 'in_past'; end if;

  select * into v_svc from services
    where id = p_service_id and business = p_business and active;
  if not found then raise exception 'unknown_service'; end if;

  insert into slot_locks (business, starts_at) values (p_business, p_starts_at);

  insert into bookings (business, service_id, service_name, price, starts_at,
                        client_name, client_phone, car, comment)
  values (p_business, v_svc.id, v_svc.name, v_svc.price, p_starts_at,
          trim(p_name), trim(p_phone), trim(p_car), trim(p_comment))
  returning id into v_id;

  return v_id;
exception when unique_violation then
  raise exception 'slot_taken';
end $$;

grant execute on function book_slot(text, text, timestamptz, text, text, text, text) to anon, authenticated;

-- ============ 5. Live updates for busy times ============
alter publication supabase_realtime add table slot_locks;

-- ============ 6. Demo data (replace the phone with yours) ============
insert into businesses (slug, name, address) values
  ('chistka', 'Чистый салон', 'Алматы, ул. Примерная, 1')
on conflict (slug) do nothing;

insert into services (id, business, name, description, price, duration) values
  ('salon',  'chistka', 'Химчистка салона',  'Сиденья, пол, потолок, ковры', 45000, 240),
  ('seats',  'chistka', 'Химчистка сидений', 'Кожа или ткань, пятна и запахи', 18000, 120),
  ('body',   'chistka', 'Мойка кузова',      'Бесконтактная мойка с воском', 6000, 60),
  ('polish', 'chistka', 'Полировка кузова',  'Удаление царапин и матовости', 60000, 360)
on conflict (business, id) do nothing;

insert into business_contacts (business, owner_phone) values
  ('chistka', '77010000000')
on conflict (business) do nothing;
