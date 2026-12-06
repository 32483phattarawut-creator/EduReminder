-- Group-task notification schedule and per-member in-app inbox.
-- Apply this migration to the Supabase project before deploying the frontend.

alter table public.study_group_tasks
  add column if not exists notify_at timestamptz,
  add column if not exists notification_sent_at timestamptz;

create table if not exists public.study_group_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_user_id uuid not null references auth.users(id) on delete cascade,
  group_id uuid not null references public.study_groups(id) on delete cascade,
  task_id uuid not null references public.study_group_tasks(id) on delete cascade,
  notification_type text not null default 'task_reminder',
  title text not null,
  message text not null,
  created_at timestamptz not null default now(),
  read_at timestamptz,
  constraint study_group_notifications_unique unique (recipient_user_id, task_id, notification_type)
);

create index if not exists study_group_notifications_recipient_created_idx
  on public.study_group_notifications (recipient_user_id, created_at desc);

alter table public.study_group_notifications enable row level security;

drop policy if exists "Users can read their own group notifications" on public.study_group_notifications;
create policy "Users can read their own group notifications"
  on public.study_group_notifications
  for select to authenticated
  using (recipient_user_id = (select auth.uid()));

drop policy if exists "Users can mark their own group notifications read" on public.study_group_notifications;
create policy "Users can mark their own group notifications read"
  on public.study_group_notifications
  for update to authenticated
  using (recipient_user_id = (select auth.uid()))
  with check (recipient_user_id = (select auth.uid()));

grant select on public.study_group_notifications to authenticated;
grant update (read_at) on public.study_group_notifications to authenticated;

create or replace function public.process_due_study_group_notifications()
returns integer
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_inserted integer := 0;
begin
  with due_tasks as (
    update public.study_group_tasks t
       set notification_sent_at = now(),
           updated_at = now()
     where t.notify_at is not null
       and t.notify_at <= now()
       and t.notification_sent_at is null
       and t.status <> 'completed'
     returning t.id, t.group_id, t.title, t.subject, t.due_at
  ),
  created as (
    insert into public.study_group_notifications
      (recipient_user_id, group_id, task_id, notification_type, title, message)
    select
      m.user_id,
      d.group_id,
      d.id,
      'task_reminder',
      'แจ้งเตือนงานกลุ่ม: ' || d.title,
      concat(
        'ถึงเวลาแจ้งเตือนงาน', case when nullif(d.subject, '') is not null then ' วิชา' || d.subject else '' end,
        case when d.due_at is not null then ' · กำหนดส่ง ' || to_char(d.due_at at time zone 'Asia/Bangkok', 'DD/MM/YYYY HH24:MI') else '' end
      )
    from due_tasks d
    join public.study_group_members m on m.group_id = d.group_id
    on conflict (recipient_user_id, task_id, notification_type) do nothing
    returning id
  )
  select count(*) into v_inserted from created;

  return v_inserted;
end;
$$;

-- A completed task must never send its pending group reminder later.
create or replace function public.cancel_completed_group_task_notification()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if new.status = 'completed' and old.status is distinct from new.status then
    new.notify_at := null;
    new.notification_sent_at := coalesce(new.notification_sent_at, now());
  end if;
  return new;
end;
$$;

drop trigger if exists cancel_completed_group_task_notification
  on public.study_group_tasks;
create trigger cancel_completed_group_task_notification
  before update of status on public.study_group_tasks
  for each row
  execute function public.cancel_completed_group_task_notification();

-- Expose only the notification table to authenticated clients; RLS limits rows.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
     where pubname = 'supabase_realtime'
       and schemaname = 'public'
       and tablename = 'study_group_notifications'
  ) then
    alter publication supabase_realtime add table public.study_group_notifications;
  end if;
end;
$$;

-- Supabase projects in this app already use pg_cron for minute-level jobs.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid)
      from cron.job
     where jobname = 'edureminder-process-group-notifications';

    perform cron.schedule(
      'edureminder-process-group-notifications',
      '* * * * *',
      $job$select public.process_due_study_group_notifications();$job$
    );
  end if;
end;
$$;
