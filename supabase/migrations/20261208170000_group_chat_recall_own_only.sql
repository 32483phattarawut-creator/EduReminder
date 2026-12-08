-- Restrict group chat message recall to the original sender only.
drop policy if exists "Sender or group admin can recall chat messages" on public.study_group_messages;
drop policy if exists "Sender can recall own chat messages" on public.study_group_messages;

create policy "Sender can recall own chat messages"
on public.study_group_messages
for update to authenticated
using (sender_id = (select auth.uid()))
with check (
  sender_id = (select auth.uid())
  and deleted_at is not null
  and deleted_by = (select auth.uid())
);

revoke update on public.study_group_messages from anon, authenticated;
grant update (deleted_at, deleted_by) on public.study_group_messages to authenticated;
