# EduReminder group-task background Web Push

This feature is additive to the existing `feature/group-task-web-notifications` work. It is not active on GitHub Pages or Supabase until the PR is reviewed, merged, and the deployment steps below are completed.

## Supported devices

- Android: install/use a current browser that supports the Push API and grant notification permission.
- iPhone/iPad: iOS/iPadOS 16.4 or newer; add the site to the Home Screen, launch it from that icon, then grant permission.
- The site must be served over HTTPS.

## 1. Apply database migration

Apply `supabase/migrations/20261206210000_group_task_web_push.sql` only after the earlier group-notification migration `20261206194700_group_task_notifications.sql` has been applied.

The migration creates per-user/device subscriptions, RLS policies, a push delivery marker, and a one-minute pg_cron dispatcher. It expects pg_cron, pg_net, and Vault to be available.

## 2. Generate VAPID keys

Generate a VAPID key pair in a trusted local environment (do not paste the private key into GitHub or chat):

```bash
npx web-push generate-vapid-keys
```

In Supabase Dashboard → Edge Functions → Secrets, set:

- `VAPID_PUBLIC_KEY` = generated public key
- `VAPID_PRIVATE_KEY` = generated private key
- `VAPID_SUBJECT` = a valid contact URI, e.g. `mailto:YOUR_REAL_CONTACT_EMAIL`
- `GROUP_PUSH_CRON_SECRET` = a long random secret

The public key is returned to authenticated clients by the Edge Function. The private key and cron secret must remain server-side.

## 3. Store dispatcher credentials in Vault

In Supabase SQL Editor, create two Vault secrets. Replace the placeholders locally in the SQL editor; never commit actual values:

```sql
select vault.create_secret(
  'PASTE_YOUR_PROJECT_SERVICE_ROLE_KEY_HERE',
  'edureminder_supabase_service_role_key'
);

select vault.create_secret(
  'PASTE_THE_SAME_GROUP_PUSH_CRON_SECRET_HERE',
  'edureminder_group_push_cron_secret'
);
```

Do not put the service-role key in the website frontend, GitHub, or chat.

## 4. Deploy the Edge Function

From the repository root after linking the correct Supabase project:

```bash
supabase functions deploy group-push
```

Keep JWT verification enabled. The browser's authenticated request to read the public VAPID key carries the user's access token; the scheduled dispatcher sends the service-role JWT plus the separate cron secret.

## 5. Enable client subscriptions

After the database migration, function deployment, and GitHub Pages deployment are complete, each member must sign in and click **เปิดแจ้งเตือนบนอุปกรณ์** on every device they want to receive notifications on. iPhone/iPad users must first add the site to the Home Screen and launch it from there.

## 6. Verify before calling it complete

1. Confirm the service worker is registered at `/EduReminder/sw.js` and has scope `/EduReminder/`.
2. Confirm a row is created in `study_group_push_subscriptions` for each subscribed device.
3. Create a future group task reminder and ensure it creates rows in `study_group_notifications`.
4. Confirm the cron job `edureminder-send-group-web-push` runs and Edge Function logs show successful delivery.
5. Test Android and iPhone separately with the app closed.
6. Complete a task before its scheduled reminder and confirm no notification is delivered.

The current code has not been deployed or end-to-end tested on physical devices. Push delivery also depends on browser/OS settings, network availability, and platform support.
