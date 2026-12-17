-- Disposable isolated database ONLY. Three fresh, confirmed synthetic users without sessions.
\set ON_ERROR_STOP on
begin;
select set_config('test.a',:'a',true),set_config('test.b',:'b',true),set_config('test.c',:'c',true);
do $$
declare a uuid:=current_setting('test.a')::uuid;b uuid:=current_setting('test.b')::uuid;c uuid:=current_setting('test.c')::uuid;
empty_id uuid;
begin
 if (select count(*) from auth.users where id in(a,b,c) and email_confirmed_at is not null)<>3
 or exists(select from public.poker_sessions where user_id in(a,b,c)) then raise exception 'Three fresh verified fixtures required'; end if;
 if not exists(select from public.stacked_social_settings where user_id=a and leaderboard_opt_in and public_rank)
 then raise exception 'A must be created via disclosed signup after migration'; end if;
 if exists(select from public.stacked_social_settings where user_id=b and leaderboard_opt_in)
 then raise exception 'B must be an opted-out legacy account'; end if;
 insert into public.groups(name,owner_id) values('Empty fixture',a) returning id into empty_id;
 delete from public.group_members where group_id=empty_id;
 perform set_config('test.empty',empty_id::text,true);
 perform set_config('test.email',(select email from auth.users where id=b),true);
end $$;
set local role authenticated;
do $$
declare
 a uuid:=current_setting('test.a')::uuid;b uuid:=current_setting('test.b')::uuid;c uuid:=current_setting('test.c')::uuid;
 aa jsonb:=jsonb_build_object('id',a);bb jsonb:=jsonb_build_object('id',b);
 operation text; person uuid; gid jsonb; token jsonb; event_args jsonb; rows_data jsonb; date_key date:=timezone('America/New_York',now())::date;
begin
 foreach person in array array[a,b,c] loop
  perform set_config('request.jwt.claim.sub',person::text,true);
  perform public.stacked_social_write('settings',jsonb_build_object('username','fixture_'||left(person::text,8),'is_private',true));
 end loop;
 perform set_config('request.jwt.claim.sub',a::text,true);
 foreach operation in array array['preview','join'] loop
  begin
   perform public.stacked_club(operation,jsonb_build_object('group',current_setting('test.empty')));
   raise exception 'Empty group accessible';
  exception when raise_exception then
   if sqlerrm <> 'Group or invitation unavailable' then raise; end if;
  end;
 end loop;
 if public.stacked_community('contact',jsonb_build_object('email',current_setting('test.email'))) is not null then raise exception 'Hidden match';end if;
 perform public.stacked_community('send',bb);
 perform public.stacked_community('send',bb);
 if jsonb_array_length(public.stacked_community('list'))<>1 then raise exception 'Duplicate request';end if;
 perform set_config('request.jwt.claim.sub',b::text,true);
 if jsonb_array_length(public.stacked_inbox())<>1 then raise exception 'Notice duplication';end if;
 perform public.stacked_community('accept',aa);
 if public.stacked_community('list')->0->>'state' is distinct from 'friends' then raise exception 'Acceptance failed';end if;
 if public.stacked_community('badges',bb)<> '["Connected"]' then raise exception 'Badge failed';end if;
 if public.stacked_community('compare',aa) is not null then raise exception 'Private comparison';end if;
 perform public.stacked_privacy('{"contacts":true,"enabled":true,"stats":true}');
 insert into public.poker_sessions(user_id,buyin,cashout,pnl,hours,date,opp) values(b,30,10,100,0,date_key,'private');
 perform set_config('request.jwt.claim.sub',a::text,true);
 if public.stacked_community('contact',jsonb_build_object('email',current_setting('test.email')))->>'id' is distinct from b::text then raise exception 'No verified match';end if;
 perform public.stacked_privacy('{"stats":true}');
 insert into public.poker_sessions(user_id,buyin,cashout,pnl,hours,date,opp) values(a,30,10,0,2,date_key,'private'),(a,10,100,0,1,date_key-400,'private');
 rows_data:=public.stacked_standings('friends',null,'week','total_profit');
 if jsonb_array_length(rows_data)<>2 or exists(select from jsonb_array_elements(rows_data) r where (r->>'rank')::int<>1 or (r->>'total_profit')::numeric<>-20 or r ?| array['email','opp','buyin','cashout','location','notes','stakes','game_type']) then raise exception 'Tie, period or projection failed';end if;
 if public.stacked_community('compare',bb)->'friend'->>'hourly' is not null then raise exception 'Unknown hours';end if;
 gid:=jsonb_build_object('group',public.stacked_club('create','{"name":"Test club"}')->>'id');
 token:=public.stacked_club('link',gid);
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform public.stacked_club('preview',token);
 begin
  perform public.stacked_club('messages',gid);
  raise exception 'Preview granted access' using errcode='XX000';
 exception when raise_exception then null;end;
 perform public.stacked_club('join',token);
 perform public.stacked_club('join',token);
 if jsonb_array_length(public.stacked_club('info',gid)->'members')<>2 then raise exception 'Duplicate member';end if;
 begin
  perform public.stacked_club('promote',gid||jsonb_build_object('target',b));
  raise exception 'Self promotion' using errcode='XX000';
 exception when raise_exception then null;end;
 perform public.stacked_privacy('{"enabled":false}');
 perform set_config('request.jwt.claim.sub',a::text,true);
 if jsonb_array_length(public.stacked_board('friends',null,'all','total_profit'))<>1 then raise exception 'Opt-out ignored';end if;
 perform public.stacked_club('schedule',gid||jsonb_build_object('title','Test','starts',now()+interval '2 days','capacity',1));
 event_args:=gid||jsonb_build_object('event',public.stacked_club('events',gid)->0->>'id');
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform public.stacked_club('rsvp',event_args||'{"response":"Maybe"}'::jsonb);
 perform public.stacked_club('rsvp',event_args||'{"response":"Going"}'::jsonb);
 if public.stacked_club('events',gid)->0->>'going'<>'1' then raise exception 'Attendance failed';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform public.stacked_club('revoke',gid);
 perform public.stacked_club('remove',gid||jsonb_build_object('target',b));
 perform public.stacked_social_write('block',jsonb_build_object('user_id',b));
 perform set_config('request.jwt.claim.sub',b::text,true);
 begin
  perform public.stacked_club('join',token);
  raise exception 'Revoked invitation accepted' using errcode='XX000';
 exception when raise_exception then null;end;
 begin
  perform public.stacked_club('messages',gid);
  raise exception 'Removed member read' using errcode='XX000';
 exception when raise_exception then null;end;
 begin
  perform public.stacked_community('send',aa);
  raise exception 'Blocked request' using errcode='XX000';
 exception when raise_exception then null;end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('test.token',public.stacked_club('link',gid)->>'token',true);
end $$;
reset role;
update public.stacked_links set expires=now()-interval '1 minute' where token=current_setting('test.token');
set local role authenticated;
select set_config('request.jwt.claim.sub',current_setting('test.c'),true);
do $$
begin
 perform public.stacked_club('preview',jsonb_build_object('token',current_setting('test.token')));
 raise exception 'Expired invitation' using errcode='XX000';
exception when raise_exception then null;end $$;
rollback;
