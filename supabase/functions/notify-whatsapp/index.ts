// Called in three ways:
// - Database Webhook on INSERT into `bookings` (new booking: owner + client),
// - the same webhook on UPDATE (status becomes `confirmed`: client gets a confirmation),
// - pg_cron once a day at 19:00 Almaty (`mode: "reminders"`: tomorrow's visits).
// Secrets (`supabase secrets set ...`): WHATSAPP_TOKEN, WHATSAPP_PHONE_ID, WEBHOOK_SECRET.
// Templates must be approved in Meta Business Manager before they can be sent.
import { createClient } from "npm:@supabase/supabase-js@2";

const WA_TOKEN = Deno.env.get("WHATSAPP_TOKEN")!;
const WA_PHONE_ID = Deno.env.get("WHATSAPP_PHONE_ID")!;
const WEBHOOK_SECRET = Deno.env.get("WEBHOOK_SECRET")!;
const sb = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, // server-side only, bypasses RLS
);

const ALMATY_OFFSET_MS = 5 * 3600 * 1000; // Asia/Almaty is UTC+5 all year

// WhatsApp wants digits only, with country code: 8 701 ... -> 7701 ...
const normPhone = (p: string) => {
  let d = p.replace(/\D/g, "");
  if (d.length === 11 && d[0] === "8") d = "7" + d.slice(1);
  return d;
};

const summaryOf = (record: any) => {
  const when = new Date(record.starts_at).toLocaleString("ru-RU", {
    timeZone: "Asia/Almaty",
    day: "numeric",
    month: "long",
    hour: "2-digit",
    minute: "2-digit",
  });
  return `${record.service_name}, ${when}`;
};

async function sendTemplate(to: string, template: string, params: string[]): Promise<boolean> {
  const res = await fetch(`https://graph.facebook.com/v21.0/${WA_PHONE_ID}/messages`, {
    method: "POST",
    headers: { Authorization: `Bearer ${WA_TOKEN}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      messaging_product: "whatsapp",
      to,
      type: "template",
      template: {
        name: template,
        language: { code: "ru" },
        components: [{ type: "body", parameters: params.map((text) => ({ type: "text", text })) }],
      },
    }),
  });
  if (!res.ok) console.error("WhatsApp error", template, await res.text());
  return res.ok;
}

async function sendReminders(): Promise<Response> {
  // Visits from 00:00 to 24:00 Almaty time tomorrow, not reminded yet.
  const nowAlm = Date.now() + ALMATY_OFFSET_MS;
  const tomorrowStart = (Math.floor(nowAlm / 86400000) + 1) * 86400000 - ALMATY_OFFSET_MS;
  const { data: rows, error } = await sb
    .from("bookings")
    .select("*")
    .eq("status", "confirmed")
    .is("reminder_sent_at", null)
    .gte("starts_at", new Date(tomorrowStart).toISOString())
    .lt("starts_at", new Date(tomorrowStart + 86400000).toISOString());
  if (error) return new Response("query failed: " + error.message, { status: 500 });

  let sent = 0;
  for (const r of rows ?? []) {
    const ok = await sendTemplate(normPhone(r.client_phone), "booking_reminder_client", [
      r.client_name,
      summaryOf(r),
      r.car || "не указано",
    ]);
    if (ok) {
      await sb.from("bookings").update({ reminder_sent_at: new Date().toISOString() }).eq("id", r.id);
      sent++;
    }
  }
  return new Response(`reminders sent: ${sent} of ${rows?.length ?? 0}`);
}

Deno.serve(async (req) => {
  const body = await req.json();

  // Reminders and status changes come from our own database and cron, so they need the shared secret.
  if (body.mode === "reminders" || body.type === "UPDATE") {
    if (req.headers.get("x-webhook-secret") !== WEBHOOK_SECRET) {
      return new Response("unauthorized", { status: 401 });
    }
  }
  if (body.mode === "reminders") return sendReminders();

  if (body.type === "UPDATE") {
    const { record, old_record } = body;
    if (record.status === "confirmed" && old_record?.status !== "confirmed") {
      await sendTemplate(normPhone(record.client_phone), "booking_confirmed_client", [
        record.client_name,
        summaryOf(record),
        record.car || "не указано",
      ]);
    }
    return new Response("ok");
  }

  // INSERT: new booking, notify the owner and the client (unchanged behaviour)
  const record = body.record; // webhook payload: the new booking row
  const { data: contact } = await sb
    .from("business_contacts")
    .select("owner_phone")
    .eq("business", record.business)
    .single();

  if (contact?.owner_phone) {
    await sendTemplate(normPhone(contact.owner_phone), "new_booking_owner", [
      record.client_name,
      record.client_phone,
      summaryOf(record),
      record.car || "не указано",
    ]);
  }
  await sendTemplate(normPhone(record.client_phone), "booking_received_client", [
    record.client_name,
    summaryOf(record),
  ]);

  return new Response("ok");
});
