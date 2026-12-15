-- Public profile photos, private write access. Apply to staging first.
begin;
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('stacked-avatars', 'stacked-avatars', true, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = excluded.public,
 file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists stacked_avatar_insert_own on storage.objects;
create policy stacked_avatar_insert_own on storage.objects for insert to authenticated
with check (bucket_id = 'stacked-avatars'
 and (storage.foldername(name))[1] = (select auth.uid())::text
 and array_length(storage.foldername(name),1) = 1
 and storage.filename(name) ~ '^[a-f0-9]{32}\.(jpg|png|webp)$');

drop policy if exists stacked_avatar_select_own on storage.objects;
create policy stacked_avatar_select_own on storage.objects for select to authenticated
using (bucket_id = 'stacked-avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists stacked_avatar_delete_own on storage.objects;
create policy stacked_avatar_delete_own on storage.objects for delete to authenticated
using (bucket_id = 'stacked-avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);

-- Restrictive policies also prevent pre-existing broad Storage policies from
-- granting cross-account writes to this bucket. Other buckets are unaffected.
drop policy if exists stacked_avatar_insert_boundary on storage.objects;
create policy stacked_avatar_insert_boundary on storage.objects as restrictive for insert to public
with check (bucket_id <> 'stacked-avatars' or (
 (select auth.uid()) is not null and (storage.foldername(name))[1] = (select auth.uid())::text
 and array_length(storage.foldername(name),1) = 1
 and storage.filename(name) ~ '^[a-f0-9]{32}\.(jpg|png|webp)$'));

drop policy if exists stacked_avatar_update_boundary on storage.objects;
create policy stacked_avatar_update_boundary on storage.objects as restrictive for update to public
using (bucket_id <> 'stacked-avatars') with check (bucket_id <> 'stacked-avatars');

drop policy if exists stacked_avatar_delete_boundary on storage.objects;
create policy stacked_avatar_delete_boundary on storage.objects as restrictive for delete to public
using (bucket_id <> 'stacked-avatars' or (
 (select auth.uid()) is not null and (storage.foldername(name))[1] = (select auth.uid())::text));
commit;
