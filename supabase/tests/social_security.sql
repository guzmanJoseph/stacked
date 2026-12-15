-- STAGING ONLY. Run after migration, using disposable existing auth users and
-- owned fixture sessions. Example:
-- psql "$STAGING_DB_URL" -v a=UUID -v b=UUID -v c=UUID -v a_session=ID -v b_session=ID -f supabase/tests/social_security.sql
\set ON_ERROR_STOP on
begin;
select set_config('stacked.test.a', :'a', true), set_config('stacked.test.b', :'b', true), set_config('stacked.test.c', :'c', true),
 set_config('stacked.test.a_session', :'a_session', true),set_config('stacked.test.b_session', :'b_session', true);
do $$
begin
 if current_setting('stacked.test.a')=current_setting('stacked.test.b') or current_setting('stacked.test.a')=current_setting('stacked.test.c') or current_setting('stacked.test.b')=current_setting('stacked.test.c') then raise exception 'Use three distinct disposable users'; end if;
 if not exists(select 1 from public.poker_sessions where user_id=current_setting('stacked.test.a')::uuid and id::text=current_setting('stacked.test.a_session')) then raise exception 'A fixture missing'; end if;
 if not exists(select 1 from public.poker_sessions where user_id=current_setting('stacked.test.b')::uuid and id::text=current_setting('stacked.test.b_session')) then raise exception 'B fixture missing'; end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub',current_setting('stacked.test.a'),true);
select public.stacked_social_write('settings',jsonb_build_object('username','testa_'||left(replace(current_setting('stacked.test.a'),'-',''),12),'is_private',true,'share_stats',true));
select public.stacked_social_write('publish',jsonb_build_object('session_id',current_setting('stacked.test.a_session'),'share_profit',false));
select set_config('request.jwt.claim.sub',current_setting('stacked.test.b'),true);
select public.stacked_social_write('settings',jsonb_build_object('username','testb_'||left(replace(current_setting('stacked.test.b'),'-',''),12),'is_private',false,'share_stats',true));
do $$
declare a uuid:=current_setting('stacked.test.a')::uuid; p jsonb;
begin
 if exists(select 1 from public.poker_sessions where user_id=a) then raise exception 'Raw private session leak'; end if;
 p:=public.stacked_social_read('profile',jsonb_build_object('user_id',a));
 if (p->>'can_view')::boolean or jsonb_array_length(p->'posts')<>0 then raise exception 'Private profile leak'; end if;
 begin
  perform public.stacked_social_write('publish',jsonb_build_object('session_id',current_setting('stacked.test.a_session'),'share_profit',true));
  raise exception 'Unauthorized publication succeeded' using errcode='XX000';
 exception when raise_exception then null; end;
 perform public.stacked_social_write('follow',jsonb_build_object('user_id',a));
 p:=public.stacked_social_read('profile',jsonb_build_object('user_id',a));
 if p->'profile'->>'relationship'<>'pending' or (p->>'can_view')::boolean then raise exception 'Pending request gained access'; end if;
end $$;
select set_config('request.jwt.claim.sub',current_setting('stacked.test.a'),true);
select public.stacked_social_write('accept',jsonb_build_object('user_id',current_setting('stacked.test.b')));
select set_config('request.jwt.claim.sub',current_setting('stacked.test.b'),true);
do $$
declare a uuid:=current_setting('stacked.test.a')::uuid; p jsonb; post uuid;
begin
 p:=public.stacked_social_read('profile',jsonb_build_object('user_id',a));
 if not (p->>'can_view')::boolean or jsonb_array_length(p->'posts')=0 then raise exception 'Approved follower cannot view'; end if;
 if p->'posts'->0->'pnl'<>'null'::jsonb then raise exception 'Financial result leak'; end if;
 post:=(p->'posts'->0->>'id')::uuid;
 perform public.stacked_social_write('like',jsonb_build_object('post_id',post));
 perform public.stacked_social_write('like',jsonb_build_object('post_id',post));
 p:=public.stacked_social_read('profile',jsonb_build_object('user_id',a));
 if (p->'posts'->0->>'likes')::integer<>1 then raise exception 'Duplicate like'; end if;
 perform public.stacked_social_write('comment',jsonb_build_object('post_id',post,'body','Test comment'));
 if jsonb_array_length(public.stacked_social_read('comments',jsonb_build_object('post_id',post)))<>1 then raise exception 'Comment missing'; end if;
end $$;
select set_config('request.jwt.claim.sub',current_setting('stacked.test.c'),true);
select public.stacked_social_write('settings',jsonb_build_object('username','testc_'||left(replace(current_setting('stacked.test.c'),'-',''),12),'is_private',true));
do $$
begin
 if (public.stacked_social_read('profile',jsonb_build_object('user_id',current_setting('stacked.test.a')))->>'can_view')::boolean then raise exception 'Unrelated account gained access'; end if;
 if has_table_privilege(current_user,'public.stacked_social_posts','SELECT') then raise exception 'Direct table grant'; end if;
 if has_function_privilege(current_user,'public.stacked_social_post_json(uuid,uuid)','EXECUTE') then raise exception 'Helper execute grant'; end if;
end $$;
select set_config('request.jwt.claim.sub',current_setting('stacked.test.a'),true);
select public.stacked_social_write('publish',jsonb_build_object('session_id',current_setting('stacked.test.a_session'),'share_profit',true));
select set_config('request.jwt.claim.sub',current_setting('stacked.test.b'),true);
do $$
begin
 if not exists(select 1 from jsonb_array_elements(public.stacked_rankings('friends',null,'all')) r where r->>'user_id'=current_setting('stacked.test.a')) then raise exception 'Opt-in rank missing'; end if;
end $$;
select set_config('request.jwt.claim.sub',current_setting('stacked.test.a'),true);
select public.stacked_social_write('block',jsonb_build_object('user_id',current_setting('stacked.test.b')));
select set_config('request.jwt.claim.sub',current_setting('stacked.test.b'),true);
do $$
begin
 if (public.stacked_social_read('profile',jsonb_build_object('user_id',current_setting('stacked.test.a')))->'profile')<>'null'::jsonb then raise exception 'Blocked profile visible'; end if;
 if exists(select 1 from jsonb_array_elements(public.stacked_rankings('friends',null,'all')) r where r->>'user_id'=current_setting('stacked.test.a')) then raise exception 'Blocked rank visible'; end if;
end $$;
rollback;
