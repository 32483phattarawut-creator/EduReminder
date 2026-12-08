import webpush from "npm:web-push@3.6.7";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-secret",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  const publicKey = Deno.env.get("VAPID_PUBLIC_KEY") || "";
  if (req.method === "GET") {
    return Response.json({ publicKey }, { headers: corsHeaders });
  }

  const cronSecret = Deno.env.get("GROUP_PUSH_CRON_SECRET") || Deno.env.get("CRON_SECRET") || "";
  if (!cronSecret || req.headers.get("x-cron-secret") !== cronSecret) {
    return Response.json({ error: "Unauthorized" }, { status: 401, headers: corsHeaders });
  }

  const privateKey = Deno.env.get("VAPID_PRIVATE_KEY") || "";
  const subject = Deno.env.get("VAPID_SUBJECT") || "";
  const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  const missing = [
    !publicKey && "VAPID_PUBLIC_KEY",
    !privateKey && "VAPID_PRIVATE_KEY",
    !subject && "VAPID_SUBJECT",
    !supabaseUrl && "SUPABASE_URL",
    !serviceRoleKey && "SUPABASE_SERVICE_ROLE_KEY",
  ].filter(Boolean);
  if (missing.length) {
    return Response.json({ error: "Push sender is not configured", missing }, { status: 500, headers: corsHeaders });
  }

  webpush.setVapidDetails(subject, publicKey, privateKey);
  const db = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });

  const [taskResult, chatResult] = await Promise.all([
    db.from("study_group_notifications")
      .select("id,recipient_user_id,title,message,group_id,created_at")
      .is("push_sent_at", null)
      .order("created_at", { ascending: true })
      .limit(100),
    db.from("study_group_chat_notifications")
      .select("id,recipient_user_id,title,message,group_id,created_at")
      .is("push_sent_at", null)
      .order("created_at", { ascending: true })
      .limit(100),
  ]);

  if (taskResult.error) {
    return Response.json({ error: taskResult.error.message }, { status: 500, headers: corsHeaders });
  }
  if (chatResult.error) {
    return Response.json({ error: chatResult.error.message }, { status: 500, headers: corsHeaders });
  }

  const queue = [
    ...(taskResult.data || []).map(item => ({ ...item, source: "study_group_notifications" })),
    ...(chatResult.data || []).map(item => ({ ...item, source: "study_group_chat_notifications" })),
  ].sort((a, b) => Date.parse(a.created_at || "") - Date.parse(b.created_at || ""));

  let sent = 0;
  let failed = 0;
  let removed = 0;
  let processed = 0;

  for (const item of queue) {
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
          console.error("Web Push delivery failed", status || "", err?.body || err?.message || err);
        }
      }
    }

    if (!itemFailed) {
      const { error: markError } = await db
        .from(item.source)
        .update({ push_sent_at: new Date().toISOString() })
        .eq("id", item.id)
        .is("push_sent_at", null);

      if (markError) {
        failed++;
        console.error("Could not mark push as processed", markError.message);
      } else {
        processed++;
      }
    }
  }

  return Response.json({
    success: true,
    processed,
    queued: queue.length,
    sent,
    failed,
    removed
  }, { headers: corsHeaders });
});
