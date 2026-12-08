create or replace function public.dispatch_group_task_web_push()
returns void
language plpgsql
set search_path = public, vault, net, pg_temp
as $$
declare
  v_cron_secret text;
  v_project_url text := 'https://fghgjkyanoyfjbtdnipm.supabase.co';
begin
  select decrypted_secret into v_cron_secret
    from vault.decrypted_secrets
   where name = 'edureminder_cron_secret'
   limit 1;

  if coalesce(v_cron_secret, '') = '' then
    raise warning 'Group Web Push dispatch skipped: edureminder_cron_secret is missing';
    return;
  end if;

  perform net.http_post(
    url := v_project_url || '/functions/v1/group-push',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', v_cron_secret
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 10000
  );
end;
$$;

revoke all on function public.dispatch_group_task_web_push() from public, anon, authenticated;
