-- Adds editable, optional-session posts and private photo storage.
begin;
alter table public.stacked_social_posts alter column session_id drop not null;
alter table public.stacked_social_posts add column if not exists media_paths text[] not null default '{}',
 add column if not exists details jsonb not null default '{}'::jsonb,
 add column if not exists updated_at timestamptz;
alter table public.stacked_social_posts add constraint stacked_post_media_limit check(cardinality(media_paths)<=5);
alter table public.stacked_social_posts add constraint stacked_post_details_object check(jsonb_typeof(details)='object');

create or replace function public.stacked_social_can_post(viewer uuid,post uuid) returns boolean
 language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.stacked_social_posts p
 where p.id=post and public.stacked_social_can_view(viewer,p.author_id)
 and (p.session_id is null or exists(select 1 from public.poker_sessions s where s.id::text=p.session_id and s.user_id=p.author_id)));
$$;

create or replace function public.stacked_social_post_json(viewer uuid,post uuid) returns jsonb
 language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',p.id,'author',public.stacked_social_person(viewer,p.author_id),
 'created_at',p.created_at,'updated_at',p.updated_at,'date',s.date,'session_type',p.session_type,'hours',s.hours,
 'has_session',p.session_id is not null,'share_profit',p.share_profit,
 'session_id',case when viewer=p.author_id then p.session_id end,
 'pnl',case when p.share_profit then s.pnl end,'caption',p.caption,'media_paths',p.media_paths,'details',p.details,
 'liked',exists(select 1 from public.stacked_social_likes l where l.post_id=p.id and l.user_id=viewer),
 'likes',(select count(*) from public.stacked_social_likes l where l.post_id=p.id and not public.stacked_social_blocked(viewer,l.user_id) and not public.stacked_social_blocked(p.author_id,l.user_id)),
 'comments',(select count(*) from public.stacked_social_comments c where c.post_id=p.id and not public.stacked_social_blocked(viewer,c.user_id) and not public.stacked_social_blocked(p.author_id,c.user_id)))
 from public.stacked_social_posts p left join public.poker_sessions s on s.id::text=p.session_id and s.user_id=p.author_id
 where p.id=post and public.stacked_social_can_post(viewer,post);
$$;

-- Private bucket: only authorized viewers can request short-lived signed links.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('stacked-post-media','stacked-post-media',false,10485760,array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;

create function public.stacked_media_can_read(object_name text) returns boolean
 language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and (
  split_part(object_name,'/',1)=auth.uid()::text or exists(
   select 1 from public.stacked_social_posts p
   where object_name=any(p.media_paths) and public.stacked_social_can_post(auth.uid(),p.id)));
$$;
revoke all on function public.stacked_media_can_read(text) from public,anon,authenticated;
grant execute on function public.stacked_media_can_read(text) to authenticated,anon;

create policy stacked_post_media_select on storage.objects for select to authenticated
 using(bucket_id='stacked-post-media' and public.stacked_media_can_read(name));
create policy stacked_post_media_select_boundary on storage.objects as restrictive for select to public
 using(case when bucket_id='stacked-post-media' then case when auth.uid() is null then false else public.stacked_media_can_read(name) end else true end);
create policy stacked_post_media_insert on storage.objects for insert to authenticated
 with check(bucket_id='stacked-post-media' and (storage.foldername(name))[1]=auth.uid()::text and array_length(storage.foldername(name),1)=1
 and storage.filename(name) ~ '^[a-f0-9]{32}\.(jpg|png|webp)$');
create policy stacked_post_media_insert_boundary on storage.objects as restrictive for insert to public
 with check(bucket_id<>'stacked-post-media' or (auth.uid() is not null and (storage.foldername(name))[1]=auth.uid()::text and array_length(storage.foldername(name),1)=1 and storage.filename(name) ~ '^[a-f0-9]{32}\.(jpg|png|webp)$'));
create policy stacked_post_media_update_boundary on storage.objects as restrictive for update to public
 using(bucket_id<>'stacked-post-media') with check(bucket_id<>'stacked-post-media');
create policy stacked_post_media_delete on storage.objects for delete to authenticated
 using(bucket_id='stacked-post-media' and (storage.foldername(name))[1]=auth.uid()::text);
create policy stacked_post_media_delete_boundary on storage.objects as restrictive for delete to public
 using(bucket_id<>'stacked-post-media' or (auth.uid() is not null and (storage.foldername(name))[1]=auth.uid()::text));

-- Author-only create/edit. Existing post ID, comments, likes and original date are preserved.
create function public.stacked_save_post(args jsonb) returns jsonb
 language plpgsql security definer set search_path='' as $$
 declare me uuid:=auth.uid(); post uuid; session_key text; images text[]; extra jsonb; item text; title text; body text; show_profit boolean;
 begin
 if me is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.stacked_social_settings where user_id=me) then raise exception 'Create a social profile first'; end if;
 post:=nullif(args->>'post_id','')::uuid;
 session_key:=nullif(args->>'session_id','');
 body:=trim(coalesce(args->>'caption',''));
 title:=coalesce(nullif(trim(args->>'session_type'),''),'Poker session');
 show_profit:=coalesce((args->>'share_profit')::boolean,false) and session_key is not null;
 if char_length(body)>1000 or char_length(title)>80 then raise exception 'Post text is too long'; end if;
 if session_key is not null and not exists(select 1 from public.poker_sessions s where s.id::text=session_key and s.user_id=me) then raise exception 'Session not available'; end if;
 if jsonb_typeof(coalesce(args->'media_paths','[]'::jsonb))<>'array' then raise exception 'Invalid photos'; end if;
 select coalesce(array_agg(value),'{}'::text[]) into images from jsonb_array_elements_text(coalesce(args->'media_paths','[]'::jsonb));
 if cardinality(images)>5 or cardinality(images)<>(select count(distinct x) from unnest(images) x) then raise exception 'Choose up to five distinct photos'; end if;
 foreach item in array images loop
  if item is null or item !~ ('^'||me::text||'/[a-f0-9]{32}\.(jpg|png|webp)$') or not exists(select 1 from storage.objects o where o.bucket_id='stacked-post-media' and o.name=item) then raise exception 'Photo not available'; end if;
 end loop;
 extra:=coalesce(args->'details','{}'::jsonb);
 if jsonb_typeof(extra)<>'object' then raise exception 'Invalid details'; end if;
 if exists(select 1 from jsonb_each(extra) e where e.key not in ('location','game','stakes','format','highlight','mood') or jsonb_typeof(e.value)<>'string' or char_length(e.value#>>'{}')>300) then raise exception 'Invalid post details'; end if;
 if session_key is null and body='' and cardinality(images)=0 and extra='{}'::jsonb then raise exception 'Add a caption, photo, session or detail'; end if;
 if post is null then
  insert into public.stacked_social_posts(author_id,session_id,caption,session_type,share_profit,media_paths,details)
  values(me,session_key,body,title,show_profit,images,extra) returning id into post;
 else
  update public.stacked_social_posts p set session_id=session_key,caption=body,session_type=title,share_profit=show_profit,media_paths=images,details=extra,updated_at=now()
  where p.id=post and p.author_id=me;
  if not found then raise exception 'Post not available'; end if;
 end if;
 return public.stacked_social_post_json(me,post);
 exception when unique_violation then raise exception 'This session already has a post. Edit the existing post instead.';
 end $$;
revoke all on function public.stacked_save_post(jsonb) from public,anon,authenticated;
grant execute on function public.stacked_save_post(jsonb) to authenticated;
commit;
notify pgrst, 'reload schema';
