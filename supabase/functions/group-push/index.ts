import webpush from "npm:web-push@3.6.7";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  const publicKey = Deno.env.get("VAPID_PUBLIC_KEY") || "";
  if (req.method === "GET") {
    return Response.json({ publicKey }, { headers: corsHeaders });
  }

  const cronSecret = Deno.env.get("GROUP_PUSH_CRON_SECRET") || "";
  if (!cronSecret || req.headers.get("x-cron-secret") !== cronSecret) {
    return Response.json({ error: "Unauthorized" }, { status: 401, headers: corsHeaders });
  }

  const privateKey = Deno.env.get("VAPID_PRIVATE_KEY") || "";
  const subject = Deno.env.get("VAPID_SUBJECT") || "";
  const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  if (!publicKey || !privateKey || !subject || !supabaseUrl || !serviceRoleKey) {
    return Response.json({ error: "Push sender is not configured" }, { status: 500, headers: corsHeaders });
  }

  webpush.setVapidDetails(subject, publicKey, privateKey);
  const db = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });

  const { data: notifications, error } = await db
    .from("study_group_notifications")
    .select("id,recipient_user_id,title,message,group_id")
    .is("push_sent_at", null)
    .order("created_at", { ascending: true })
    .limit(100);
  if (error) return Response.json({ error: error.message }, { status: 500, headers: corsHeaders });

  let sent = 0;
  let failed = 0;
  let removed = 0;
  for (const item of notifications || []) {
    const { data: subscriptions, error: subError } = await db
      .from("study_group_push_subscriptions")
      .select("endpoint,subscription")
      .eq("user_id", item.recipient_user_id);
    if (subError) { failed++; continue; }
    let itemFailed = false;

    for (const sub of subscriptions || []) {
      try {
        await webpush.sendNotification(sub.subscription, JSON.stringify({
          title: item.title,
          body: item.message,
          tag: item.id,
          url: "./?page=groups"
        }));
        sent++;
      } catch (err) {
        const status = err?.statusCode;
        if (status === 404 || status === 410) {
          await db.from("study_group_push_subscriptions").delete().eq("endpoint", sub.endpoint);
          removed++;
        } else {
          failed++;
          itemFailed = true;
          console.error("Web Push delivery failed", status || "", err?.message || err);
        }
      }
    }

    if (!itemFailed) {
      const { error: markError } = await db
        .from("study_group_notifications")
        .update({ push_sent_at: new Date().toISOString() })
        .eq("id", item.id)
        .is("push_sent_at", null);
      if (markError) { failed++; console.error("Could not mark push as processed", markError.message); }
    }
  }

  return Response.json({ success: true, processed: notifications?.length || 0, sent, failed, removed }, { headers: corsHeaders });
});
