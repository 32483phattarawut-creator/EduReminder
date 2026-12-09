-- Group chat messaging enhancements: edit, reactions, per-user hide, and guarded updates.
alter table public.study_group_messages
  add column if not exists edited_at timestamptz;

create table if not exists public.study_group_message_reactions (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.study_groups(id) on delete cascade,
  message_id uuid not null references public.study_group_messages(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  emoji text not null check (emoji in ('👍','❤️','😂','😮','😢','🙏')),
  created_at timestamptz not null default now(),
  unique (message_id, user_id, emoji)
);
alter table public.study_group_message_reactions enable row level security;

drop policy if exists "Group members can view message reactions" on public.study_group_message_reactions;
create policy "Group members can view message reactions"
on public.study_group_message_reactions for select to authenticated
using (private.is_group_member(group_id));

drop policy if exists "Members can add own message reactions" on public.study_group_message_reactions;
create policy "Members can add own message reactions"
on public.study_group_message_reactions for insert to authenticated
with check (
  user_id = (select auth.uid())
  and private.is_group_member(study_group_message_reactions.group_id)
  and exists (
    select 1 from public.study_group_messages m
    where m.id = study_group_message_reactions.message_id
      and m.group_id = study_group_message_reactions.group_id
      and m.deleted_at is null
  )
);

drop policy if exists "Members can remove own message reactions" on public.study_group_message_reactions;
create policy "Members can remove own message reactions"
on public.study_group_message_reactions for delete to authenticated
using (user_id = (select auth.uid()) and private.is_group_member(group_id));

create table if not exists public.study_group_hidden_messages (
  group_id uuid not null references public.study_groups(id) on delete cascade,
  message_id uuid not null references public.study_group_messages(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  hidden_at timestamptz not null default now(),
  primary key (message_id, user_id)
);
alter table public.study_group_hidden_messages enable row level security;

drop policy if exists "Users can view their hidden group messages" on public.study_group_hidden_messages;
create policy "Users can view their hidden group messages"
on public.study_group_hidden_messages for select to authenticated
using (user_id = (select auth.uid()) and private.is_group_member(group_id));

drop policy if exists "Users can hide group messages for themselves" on public.study_group_hidden_messages;
create policy "Users can hide group messages for themselves"
on public.study_group_hidden_messages for insert to authenticated
with check (
  user_id = (select auth.uid())
  and private.is_group_member(study_group_hidden_messages.group_id)
  and exists (
    select 1 from public.study_group_messages m
    where m.id = study_group_hidden_messages.message_id
      and m.group_id = study_group_hidden_messages.group_id
  )
);

drop policy if exists "Users can unhide their group messages" on public.study_group_hidden_messages;
create policy "Users can unhide their group messages"
on public.study_group_hidden_messages for delete to authenticated
using (user_id = (select auth.uid()) and private.is_group_member(group_id));

drop policy if exists "Sender can edit own active chat messages" on public.study_group_messages;
create policy "Sender can edit own active chat messages"
on public.study_group_messages for update to authenticated
using (sender_id = (select auth.uid()) and deleted_at is null)
with check (sender_id = (select auth.uid()) and deleted_at is null);

create or replace function private.guard_group_chat_message_updates()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.id is distinct from old.id
     or new.group_id is distinct from old.group_id
     or new.sender_id is distinct from old.sender_id
     or new.sender_name is distinct from old.sender_name
     or new.created_at is distinct from old.created_at
     or new.reply_to_message_id is distinct from old.reply_to_message_id then
    raise exception 'Message identity fields cannot be changed';
  end if;

  if old.deleted_at is null and new.deleted_at is null then
    if new.deleted_by is distinct from old.deleted_by then
      raise exception 'Recall fields cannot be changed while editing';
    end if;
    if new.body is not distinct from old.body then
      raise exception 'No message content change';
    end if;
    if new.edited_at is null then
      raise exception 'Edited timestamp is required';
    end if;
  elsif old.deleted_at is null and new.deleted_at is not null then
    if new.body is distinct from old.body
       or new.deleted_by is distinct from auth.uid() then
      raise exception 'Invalid message recall';
    end if;
  else
    raise exception 'Recalled messages cannot be changed';
  end if;
  return new;
end;
$$;

drop trigger if exists guard_group_chat_message_updates on public.study_group_messages;
create trigger guard_group_chat_message_updates
before update on public.study_group_messages
for each row execute function private.guard_group_chat_message_updates();

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'study_group_message_reactions'
  ) then
    alter publication supabase_realtime add table public.study_group_message_reactions;
  end if;
end $$;
