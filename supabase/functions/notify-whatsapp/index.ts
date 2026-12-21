// Called by a Supabase Database Webhook on INSERT into `bookings`.
// Secrets (set with `supabase secrets set ...`): WHATSAPP_TOKEN, WHATSAPP_PHONE_ID.
// Templates must be approved in Meta Business Manager before they can be sent.
import { createClient } from "npm:@supabase/supabase-js@2";

const WA_TOKEN = Deno.env.get("WHATSAPP_TOKEN")!;
const WA_PHONE_ID = Deno.env.get("WHATSAPP_PHONE_ID")!;
const sb = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, // server-side only, bypasses RLS
);

// WhatsApp wants digits only, with country code: 8 701 ... -> 7701 ...
const normPhone = (p: string) => {
  let d = p.replace(/\D/g, "");
  if (d.length === 11 && d[0] === "8") d = "7" + d.slice(1);
  return d;
};

async function sendTemplate(to: string, template: string, params: string[]) {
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
}

Deno.serve(async (req) => {
  const { record } = await req.json(); // webhook payload: the new booking row

  const { data: contact } = await sb
    .from("business_contacts")
    .select("owner_phone")
    .eq("business", record.business)
    .single();

  const when = new Date(record.starts_at).toLocaleString("ru-RU", {
    timeZone: "Asia/Almaty",
    day: "numeric",
    month: "long",
    hour: "2-digit",
    minute: "2-digit",
  });
  const summary = `${record.service_name}, ${when}`;

  // 1. Owner: new booking to handle
  if (contact?.owner_phone) {
    await sendTemplate(normPhone(contact.owner_phone), "new_booking_owner", [
      record.client_name,
      record.client_phone,
      summary,
      record.car || "не указано",
    ]);
  }

  // 2. Client: booking received
  await sendTemplate(normPhone(record.client_phone), "booking_received_client", [
    record.client_name,
    summary,
  ]);

  return new Response("ok");
});
