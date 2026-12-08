-- Background Web Push queue for new study-group chat messages.
-- Requires the existing group chat and group Web Push subscription tables.

create table if not exists public.study_group_chat_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_user_id uuid not null references auth.users(id) on delete cascade,
  group_id uuid not null references public.study_groups(id) on delete cascade,
  message_id uuid not null references public.study_group_messages(id) on delete cascade,
  title text not null,
  message text not null,
  created_at timestamptz not null default now(),
  push_sent_at timestamptz,
  constraint study_group_chat_notifications_unique unique (recipient_user_id, message_id)
);

create index if not exists study_group_chat_notifications_pending_idx
  on public.study_group_chat_notifications (created_at)
  where push_sent_at is null;

alter table public.study_group_chat_notifications enable row level security;
revoke all on public.study_group_chat_notifications from anon, authenticated;

create or replace function public.enqueue_study_group_chat_web_push()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_preview text;
begin
  if not exists (
    select 1 from public.study_group_members
    where group_id = new.group_id and user_id = new.sender_id
  ) then
    return new;
  end if;

  v_preview := case
    when left(new.body, 4) = 'GIF:' then 'ส่ง GIF มาในแชต'
    else left(regexp_replace(new.body, '[[:space:]]+', ' ', 'g'), 140)
  end;

  insert into public.study_group_chat_notifications
    (recipient_user_id, group_id, message_id, title, message)
  select
    member.user_id,
    new.group_id,
    new.id,
    'ข้อความใหม่จาก ' || coalesce(nullif(new.sender_name, ''), 'สมาชิกในกลุ่ม'),
    coalesce(nullif(v_preview, ''), 'ส่งข้อความใหม่ในกลุ่ม')
  from public.study_group_members member
  where member.group_id = new.group_id
    and member.user_id <> new.sender_id
  on conflict (recipient_user_id, message_id) do nothing;

  return new;
end;
$$;

revoke all on function public.enqueue_study_group_chat_web_push() from public, anon, authenticated;

drop trigger if exists enqueue_study_group_chat_web_push on public.study_group_messages;
create trigger enqueue_study_group_chat_web_push
after insert on public.study_group_messages
for each row execute function public.enqueue_study_group_chat_web_push();
