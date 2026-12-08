-- Reply-to and soft recall for study group chat messages.
alter table public.study_group_messages
  add column if not exists reply_to_message_id uuid,
  add column if not exists deleted_at timestamptz,
  add column if not exists deleted_by uuid references auth.users(id) on delete set null;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'study_group_messages_reply_to_fkey'
      and conrelid = 'public.study_group_messages'::regclass
  ) then
    alter table public.study_group_messages
      add constraint study_group_messages_reply_to_fkey
      foreign key (reply_to_message_id)
      references public.study_group_messages(id)
      on delete set null;
  end if;
end;
$$;

create or replace function public.validate_group_chat_reply_target()
returns trigger
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
begin
  if new.reply_to_message_id is not null and not exists (
    select 1
    from public.study_group_messages original
    where original.id = new.reply_to_message_id
      and original.group_id = new.group_id
  ) then
    raise exception 'ข้อความที่ตอบกลับต้องอยู่ในกลุ่มเดียวกัน';
  end if;
  return new;
end;
$$;

drop trigger if exists validate_group_chat_reply_target on public.study_group_messages;
create trigger validate_group_chat_reply_target
before insert or update of reply_to_message_id, group_id
on public.study_group_messages
for each row execute function public.validate_group_chat_reply_target();

drop policy if exists "Sender or group admin can recall chat messages" on public.study_group_messages;
create policy "Sender or group admin can recall chat messages"
on public.study_group_messages
for update to authenticated
using (
  sender_id = (select auth.uid())
  or private.is_group_admin(group_id)
)
with check (
  (sender_id = (select auth.uid()) or private.is_group_admin(group_id))
  and deleted_at is not null
  and deleted_by = (select auth.uid())
);

revoke update on public.study_group_messages from anon, authenticated;
grant update (deleted_at, deleted_by) on public.study_group_messages to authenticated;
