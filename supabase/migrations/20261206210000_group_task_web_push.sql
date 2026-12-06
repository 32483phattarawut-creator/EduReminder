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
