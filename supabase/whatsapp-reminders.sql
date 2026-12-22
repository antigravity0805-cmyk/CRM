-- Run once in Supabase SQL Editor AFTER schema.sql.
-- Replace <PROJECT_REF> with your project id (the part before .supabase.co)
-- and <WEBHOOK_SECRET> with the same long random value you set as the function secret WEBHOOK_SECRET.
-- Do not commit the real secret to the repository.

-- 1. Remember when the reminder was sent (so it is never sent twice)
alter table bookings add column if not exists reminder_sent_at timestamptz;

-- 2. Make the secret available to database functions
alter database postgres set app.webhook_secret = '<WEBHOOK_SECRET>';

-- 3. Call the function when a booking becomes confirmed
create extension if not exists pg_net;

create or replace function notify_booking_confirmed() returns trigger
language plpgsql security definer as $$
begin
  if new.status = 'confirmed' and old.status is distinct from 'confirmed' then
    perform net.http_post(
      url := 'https://<PROJECT_REF>.supabase.co/functions/v1/notify-whatsapp',
      headers := jsonb_build_object('Content-Type', 'application/json',
                                    'x-webhook-secret', current_setting('app.webhook_secret', true)),
      body := jsonb_build_object('type', 'UPDATE', 'record', to_jsonb(new), 'old_record', to_jsonb(old))
    );
  end if;
  return new;
end $$;

drop trigger if exists booking_confirmed on bookings;
create trigger booking_confirmed after update on bookings
  for each row execute function notify_booking_confirmed();

-- 4. Daily reminders at 19:00 Almaty time (UTC+5 = 14:00 UTC)
create extension if not exists pg_cron;
select cron.schedule(
  'whatsapp-reminders',
  '0 14 * * *',
  $$select net.http_post(
      url := 'https://<PROJECT_REF>.supabase.co/functions/v1/notify-whatsapp',
      headers := jsonb_build_object('Content-Type', 'application/json',
                                    'x-webhook-secret', current_setting('app.webhook_secret', true)),
      body := '{"mode":"reminders"}'::jsonb)$$
);
