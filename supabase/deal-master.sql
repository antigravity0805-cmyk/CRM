-- Owner changes the master of an order (only orders that come from an online booking).
-- Run once in Supabase SQL Editor AFTER staff-rules.sql (safe to re-run).
create or replace function set_deal_master(p_deal text, p_master uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'owner_only'; end if;
  if not exists (select 1 from staff where user_id = p_master and role = 'master') then
    raise exception 'not_a_master';
  end if;
  update bookings b set assigned_to = p_master
    from deals d
   where d.id::text = p_deal and d.booking_id = b.id;
  if not found then raise exception 'no_booking_for_order'; end if;
end $$;
revoke execute on function set_deal_master(text, uuid) from public;
grant execute on function set_deal_master(text, uuid) to authenticated;
