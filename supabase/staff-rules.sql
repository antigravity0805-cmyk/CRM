-- Staff rules: one-time password for new masters, and who may move an order.
-- Run once in Supabase SQL Editor AFTER roles.sql and order-flow.sql (safe to re-run).

-- 1. A new master must change the password given by the owner at first login
alter table staff add column if not exists must_change_password boolean not null default false;

create or replace function finish_password_change() returns void
language sql security definer set search_path = public as $$
  update staff set must_change_password = false where user_id = auth.uid();
$$;
revoke execute on function finish_password_change() from public;
grant execute on function finish_password_change() to authenticated;

-- 2. Move an order to another stage: owner - any order, master - only his own
create or replace function set_deal_stage(p_deal text, p_stage text) returns void
language plpgsql security definer set search_path = public as $$
declare ok boolean := false;
begin
  if not is_staff() then raise exception 'not_staff'; end if;
  if p_stage not in ('new', 'diag', 'approve', 'repair', 'ready', 'done') then
    raise exception 'bad_stage';
  end if;
  if is_owner() then
    ok := true;
  else
    select exists (
      select 1 from deals d join bookings b on b.id = d.booking_id
      where d.id::text = p_deal and b.assigned_to = auth.uid()
    ) into ok;
  end if;
  if not ok then raise exception 'not_your_order'; end if;
  update deals set stage = p_stage where id::text = p_deal;
end $$;
revoke execute on function set_deal_stage(text, text) from public;
grant execute on function set_deal_stage(text, text) to authenticated;
