-- Background Web Push for study-group task notifications.
-- Apply after 20261206194700_group_task_notifications.sql.

alter table public.study_group_notifications
  add column if not exists push_sent_at timestamptz;

create table if not exists public.study_group_push_subscriptions (
  endpoint text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  subscription jsonb not null,
  user_agent text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists study_group_push_subscriptions_user_idx
  on public.study_group_push_subscriptions(user_id);

alter table public.study_group_push_subscriptions enable row level security;

drop policy if exists "Users manage their own group push subscriptions"
  on public.study_group_push_subscriptions;
create policy "Users manage their own group push subscriptions"
  on public.study_group_push_subscriptions
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

grant select, insert, update, delete
  on public.study_group_push_subscriptions to authenticated;

-- Dispatch unsent inbox rows to the Edge Function once per minute.
-- Store the two Vault secrets before enabling this job:
--   edureminder_supabase_service_role_key
--   edureminder_group_push_cron_secret
create or replace function public.dispatch_group_task_web_push()
returns void
language plpgsql
set search_path = public, vault, net, pg_temp
as $$
declare
  v_service_role_key text;
  v_cron_secret text;
  v_project_url text := 'https://fghgjkyanoyfjbtdnipm.supabase.co';
begin
  select decrypted_secret into v_service_role_key
    from vault.decrypted_secrets
   where name = 'edureminder_supabase_service_role_key'
   limit 1;
  select decrypted_secret into v_cron_secret
    from vault.decrypted_secrets
   where name = 'edureminder_group_push_cron_secret'
   limit 1;

  if coalesce(v_service_role_key, '') = '' or coalesce(v_cron_secret, '') = '' then
    raise warning 'Group Web Push dispatch skipped: required Vault secrets are missing';
    return;
  end if;

  perform net.http_post(
    url := v_project_url || '/functions/v1/group-push',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'apikey', v_service_role_key,
      'Authorization', 'Bearer ' || v_service_role_key,
      'x-cron-secret', v_cron_secret
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 10000
  );
end;
$$;

revoke all on function public.dispatch_group_task_web_push() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid)
      from cron.job
     where jobname = 'edureminder-send-group-web-push';

    perform cron.schedule(
      'edureminder-send-group-web-push',
      '* * * * *',
      'select public.dispatch_group_task_web_push();'
    );
  end if;
end;
$$;
