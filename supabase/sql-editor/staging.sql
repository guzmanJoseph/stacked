-- STAGING ONLY. Requires the original schema and all four December 15 migrations.
-- Run the entire file once in Supabase SQL Editor. Do not combine with db push.
-- This changes group write permissions, signup, session validation and privacy policies.
begin;
set local lock_timeout = '5s';
do $$
begin
 if to_regprocedure('public.stacked_social_read(text,jsonb)') is null
 or to_regprocedure('public.stacked_save_post(jsonb)') is null
 or to_regprocedure('public.stacked_ranking_preferences(boolean)') is null then
  raise exception 'Missing December 15 prerequisites. Stop and review check.sql results.';
 end if;
 if to_regclass('public.stacked_pairs') is not null
 or to_regprocedure('public.stacked_community(text,jsonb)') is not null
 or to_regclass('public.stacked_links') is not null
 or to_regclass('public.stacked_snapshots') is not null
 or to_regclass('public.stacked_devices') is not null then
  raise exception 'Some December 17 changes already exist. Do not replay this bundle.';
 end if;
end $$;

do $$
begin
 if to_regclass('public.stacked_social_settings') is null or to_regclass('public.group_members') is null
 then raise exception 'Missing baseline';end if;
 if exists(select from public.group_members group by group_id,user_id having count(*)>1)
 then raise exception 'Resolve duplicate memberships without deleting user data';end if;
 if exists(select from public.groups g where
  exists(select from public.group_members member_row where member_row.group_id=g.id)
  and not exists(select from public.group_members m where g.id=m.group_id and g.owner_id=m.user_id and m.role='owner'))
 then raise exception 'Ownership mismatch';end if;
 if exists(select from public.group_members m join public.groups g on g.id=m.group_id where role='owner' and g.owner_id is distinct from m.user_id)
 then raise exception 'Owner role mismatch';end if;
 if not exists(select from information_schema.columns where table_schema='public' and table_name='groups' and column_name='id' and data_type='uuid')
 or not exists(select from information_schema.columns where table_schema='public' and table_name='poker_sessions' and column_name='date' and data_type in ('text','date'))
 or not exists(select from information_schema.columns where table_schema='public' and table_name='poker_sessions' and column_name='pnl' and is_generated='NEVER')
 then raise exception 'Review UUID group identifiers, date semantics and writable P&L before migrating';end if;
 if not exists(select from information_schema.columns where table_schema='public' and table_name='groups' and column_name='description' and data_type='text')
 or not exists(select from information_schema.columns where table_schema='public' and table_name='poker_sessions' and column_name='location' and data_type='text')
 then raise exception 'Expected existing group description and session location columns';end if;
 begin
  if exists(select from public.poker_sessions where date is null or date::text !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   or to_char(date::date,'YYYY-MM-DD')<>date::text) then raise exception 'Review missing or non-ISO session dates before migration';end if;
 exception when invalid_datetime_format or datetime_field_overflow then
  raise exception 'Review invalid session dates before migration';
 end;
 if exists(select from public.poker_sessions where buyin is null or cashout is null or buyin<0 or hours<0
  or abs(pnl-(cashout-buyin))>=0.005) then raise exception 'Reconcile session semantics before applying the validation trigger';end if;
end $$;

-- 20261217000100_community.sql
-- User requested default public aggregate leaderboard participation for current and future accounts.
alter table public.stacked_social_settings
 add column contact_match boolean not null default false,
 add column friend_stats boolean not null default false,
 add column public_rank boolean not null default true;

-- Enroll existing accounts, including accounts that do not yet have a social settings row.
-- This enables aggregate leaderboard visibility. Users can opt out in Settings → Privacy.
insert into public.stacked_social_settings(user_id,leaderboard_opt_in,public_rank)
select id,true,true from auth.users
on conflict(user_id) do update set leaderboard_opt_in=true,public_rank=true;

create function public.stacked_enroll() returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.stacked_social_settings(user_id,leaderboard_opt_in,public_rank)
 values(new.id,true,true) on conflict do nothing;
 return new;
end $$;
revoke all on function public.stacked_enroll() from public,anon,authenticated;
create trigger stacked_new_account after insert on auth.users for each row execute function public.stacked_enroll();

-- Do not substitute email addresses or auth metadata for a missing social handle.
create function public.stacked_handle(handle text,player uuid) returns text language sql immutable set search_path='' as $$
 select case when handle ~ '^[A-Za-z0-9_][A-Za-z0-9_.-]{2,23}$' then handle else 'Player_'||left(player::text,8) end;
$$;
create function public.stacked_privacy(changes jsonb default '{}') returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid(); prefs jsonb;
begin
 if me is null then raise exception 'Sign in first'; end if;
 if changes <> '{}' then
  insert into public.stacked_social_settings(user_id) values(me) on conflict do nothing;
  update public.stacked_social_settings set
   leaderboard_opt_in=coalesce((changes->>'enabled')::boolean,leaderboard_opt_in),
   public_rank=coalesce((changes->>'enabled')::boolean,public_rank),
   contact_match=coalesce((changes->>'contacts')::boolean,contact_match),
   friend_stats=coalesce((changes->>'stats')::boolean,friend_stats)
  where user_id=me;
 end if;
 select jsonb_build_object('enabled',leaderboard_opt_in,'contacts',contact_match,'stats',friend_stats,
 'restricted',leaderboard_opt_in and is_private and not public_rank) into prefs
 from public.stacked_social_settings where user_id=me;
 return coalesce(prefs,'{}');
end $$;

create table public.stacked_pairs(
 sender uuid references auth.users on delete cascade, receiver uuid references auth.users on delete cascade,
 accepted boolean not null default false, created_at timestamptz not null default now(),
 primary key(sender,receiver),check(sender<>receiver));
create unique index stacked_one_pair on public.stacked_pairs(least(sender,receiver),greatest(sender,receiver));
create index stacked_received on public.stacked_pairs(receiver);
alter table public.stacked_pairs enable row level security;
revoke all on public.stacked_pairs from public,anon,authenticated;
create function public.stacked_friends(a uuid,b uuid) returns boolean language sql stable security definer set search_path='' as $$
 select not public.stacked_social_blocked(a,b) and exists(select from public.stacked_pairs where accepted and
 ((sender=a and receiver=b) or (sender=b and receiver=a)));
$$;
revoke all on function public.stacked_friends(uuid,uuid) from public,anon,authenticated;

create function public.stacked_since(period text) returns date language sql stable set search_path='' as $$
 select case when period='all' then '-infinity'::date when period in ('week','month','year')
 then date_trunc(period,timezone('America/New_York',now()))::date end;
$$;
create function public.stacked_totals(player uuid,period text,gid text)
returns table(total_profit numeric,sessions bigint,hours numeric,win_rate numeric,hourly numeric)
language sql stable security definer set search_path='' as $$
 select sum(pnl::numeric),count(*),sum(hours::numeric),
  100.0*count(*) filter(where pnl>0)/nullif(count(*),0),
  case when count(*)=count(*) filter(where hours>0) then sum(pnl::numeric)/nullif(sum(hours::numeric),0) end
 from public.poker_sessions s where s.user_id=player and s.date::date between public.stacked_since(period)
 and timezone('America/New_York',now())::date and (gid is null or s.group_id::text=gid)
 having count(*)>0;
$$;
revoke all on function public.stacked_totals(uuid,text,text) from public,anon,authenticated;

create function public.stacked_board(scope text,group_key text,period text,metric text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=auth.uid(); result jsonb;
begin
 if me is null or public.stacked_since(period) is null or scope is null or scope not in ('groups','friends','everyone')
 or metric is null or metric not in ('total_profit','hourly','win_rate') then raise exception 'Invalid ranking'; end if;
 if scope='groups' and not exists(select from public.group_members where user_id=me and group_id::text=group_key)
 then raise exception 'Membership required'; end if;
 with eligible as (
 select s.user_id,public.stacked_handle(p.username,s.user_id) username,s.avatar_url,t.*,
 case metric when 'hourly' then hourly when 'win_rate' then win_rate else total_profit end score
 from public.stacked_social_settings s left join public.profiles p on p.id=s.user_id
 cross join lateral public.stacked_totals(s.user_id,period,case when scope='groups' then group_key end) t
 where s.leaderboard_opt_in and not public.stacked_social_blocked(me,s.user_id)
 and case scope when 'everyone' then s.public_rank or not s.is_private
 when 'friends' then me=s.user_id or public.stacked_friends(me,s.user_id)
 else exists(select from public.group_members m where m.user_id=s.user_id and m.group_id::text=group_key) end
 ), ranked as (
 select e.*,case when score is not null then rank() over(order by score desc nulls last) end rank,
 row_number() over(order by score desc nulls last,user_id) pos from eligible e)
 select coalesce(jsonb_agg(to_jsonb(r)-'pos'-'score' order by pos),'[]') into result from ranked r where pos<=100 or user_id=me;
 return result;
end $$;
create or replace function public.stacked_rankings(scope text,group_key text default null,period text default 'all')
returns jsonb language sql stable security definer set search_path='' as $$
 select public.stacked_board(scope,group_key,period,'total_profit');
$$;
revoke all on function public.stacked_board(text,text,text,text),public.stacked_privacy(jsonb) from public,anon;
grant execute on function public.stacked_board(text,text,text,text),public.stacked_privacy(jsonb) to authenticated;

-- 20261217000200_connections.sql
create or replace function public.stacked_social_person(viewer uuid,target uuid) returns jsonb
 language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',s.user_id,'username',public.stacked_handle(p.username,s.user_id),
 'display_name',case when p.display_name not like '%@%' then p.display_name end,
 'bio',case when public.stacked_social_can_view(viewer,target) then s.bio else '' end,
 'avatar_url',s.avatar_url,'is_private',s.is_private,
 'relationship',coalesce((select f.status from public.stacked_follows f where f.follower_id=viewer and f.followed_id=target),'none'),
 'followers',case when public.stacked_social_can_view(viewer,target) then (select count(*) from public.stacked_follows f where f.followed_id=target and f.status='accepted' and not public.stacked_social_blocked(viewer,f.follower_id)) end,
 'following',case when public.stacked_social_can_view(viewer,target) then (select count(*) from public.stacked_follows f where f.follower_id=target and f.status='accepted' and not public.stacked_social_blocked(viewer,f.followed_id)) end)
 from public.stacked_social_settings s left join public.profiles p on s.user_id=p.id
 where s.user_id=target and viewer is not null and not public.stacked_social_blocked(viewer,target);
$$;
create or replace function public.stacked_social_read(action text, args jsonb default '{}'::jsonb) returns jsonb
 language plpgsql stable security definer set search_path='' as $$
 declare me uuid:=auth.uid(); target uuid; post uuid; result jsonb; q text;
 begin
 if me is null then raise exception 'Authentication required'; end if;
 if action='me' then
  return jsonb_build_object('profile',public.stacked_social_person(me,me),'settings',
   (select to_jsonb(s)-'user_id' from public.stacked_social_settings s where s.user_id=me),
   'username',(select username from public.profiles where id=me),
   'unread',(select count(*) from public.stacked_social_notifications n where n.recipient_id=me and n.read_at is null and not public.stacked_social_blocked(me,n.actor_id) and (n.post_id is null or public.stacked_social_can_post(me,n.post_id))));
 elsif action='search' then
  q:=left(trim(coalesce(args->>'query','')),80);
  select coalesce(jsonb_agg(x.person),'[]'::jsonb) into result from
   (select public.stacked_social_person(me,s.user_id) person from public.stacked_social_settings s left join public.profiles p on s.user_id=p.id
   where s.user_id<>me and not public.stacked_social_blocked(me,s.user_id)
   and (q='' or strpos(lower(public.stacked_handle(p.username,s.user_id)),lower(q))>0 or strpos(lower(case when p.display_name not like '%@%' then p.display_name else '' end),lower(q))>0)
   order by p.username,s.user_id limit 50) x;
 elsif action in ('following','followers','requests') then
  target:=coalesce((args->>'user_id')::uuid,me);
  if action='requests' and target<>me then raise exception 'Not authorized'; end if;
  if not public.stacked_social_can_view(me,target) then return '[]'::jsonb; end if;
  select coalesce(jsonb_agg(x.person),'[]'::jsonb) into result from
  (select public.stacked_social_person(me,case when action='following' then f.followed_id else f.follower_id end) person
   from public.stacked_follows f where
   ((action='following' and f.follower_id=target) or (action<>'following' and f.followed_id=target))
   and f.status=case when action='requests' then 'pending' else 'accepted' end
   order by f.created_at desc limit 100) x where x.person is not null;
 elsif action in ('feed','profile') then
  target:=coalesce((args->>'user_id')::uuid,me);
  select coalesce(jsonb_agg(x.item),'[]'::jsonb) into result from
   (select public.stacked_social_post_json(me,p.id) item from public.stacked_social_posts p
   where public.stacked_social_can_post(me,p.id)
   and not exists(select 1 from public.stacked_social_hidden h where h.user_id=me and h.post_id=p.id)
   and ((action='profile' and p.author_id=target) or (action='feed' and
    (p.author_id=me or public.stacked_friends(me,p.author_id) or exists(select 1 from public.stacked_follows f where f.follower_id=me and f.followed_id=p.author_id and f.status='accepted'))))
   order by p.created_at desc,p.id desc limit 50 offset greatest(0,least(10000,coalesce((args->>'offset')::integer,0)))) x;
  if action='profile' then
   return jsonb_build_object('profile',public.stacked_social_person(me,target),'can_view',public.stacked_social_can_view(me,target),'posts',result,
   'stats',(select jsonb_build_object('profit',coalesce(sum(s.pnl),0),'hours',case when count(*)=count(*) filter(where s.hours>0) then sum(s.hours) end,'sessions',count(*),
    'win_rate',coalesce(round(100.0*count(*) filter(where s.pnl>0)/nullif(count(*),0),1),0),
    'history',coalesce(jsonb_agg(jsonb_build_object('date',s.date,'pnl',s.pnl) order by s.date,p.id),'[]'::jsonb))
    from public.stacked_social_posts p join public.poker_sessions s on s.id::text=p.session_id and s.user_id=p.author_id
    where p.author_id=target and p.share_profit
    having public.stacked_social_can_view(me,target) and exists(select 1 from public.stacked_social_settings ss where ss.user_id=target and ss.share_stats)));
  end if;
 elsif action='comments' then
  post:=(args->>'post_id')::uuid;
  if not public.stacked_social_can_post(me,post) then raise exception 'Post not available'; end if;
  select coalesce(jsonb_agg(x.item),'[]'::jsonb) into result from
  (select jsonb_build_object('id',c.id,'author',public.stacked_social_person(me,c.user_id),'body',c.body,'created_at',c.created_at) item
   from public.stacked_social_comments c join public.stacked_social_posts p on p.id=c.post_id
   where c.post_id=post and not public.stacked_social_blocked(me,c.user_id) and not public.stacked_social_blocked(p.author_id,c.user_id)
   order by c.created_at,c.id limit 100) x;
 elsif action='notifications' then
  select coalesce(jsonb_agg(x.item),'[]'::jsonb) into result from
  (select jsonb_build_object('id',n.id,'actor',public.stacked_social_person(me,n.actor_id),'kind',n.kind,'post_id',n.post_id,'created_at',n.created_at,'read_at',n.read_at) item
   from public.stacked_social_notifications n where n.recipient_id=me and not public.stacked_social_blocked(me,n.actor_id)
   and (n.post_id is null or public.stacked_social_can_post(me,n.post_id))
   order by n.created_at desc limit 100) x;
 elsif action='blocked' then
  select coalesce(jsonb_agg(jsonb_build_object('id',b.blocked_id,'username',public.stacked_handle(p.username,b.blocked_id))),'[]'::jsonb) into result
  from public.stacked_blocks b left join public.profiles p on p.id=b.blocked_id where b.blocker_id=me;
 else raise exception 'Unknown social read';
 end if;
 return result;
 end $$;

create table public.stacked_limits(
 actor uuid references auth.users on delete cascade,category text,started timestamptz default now(),used int default 1,
 primary key(actor,category));
create table public.stacked_flags(
 reporter uuid references auth.users on delete cascade,subject uuid references auth.users on delete cascade,
 reason text not null check(length(reason) between 1 and 500),created_at timestamptz default now(),
 primary key(reporter,subject));
create table public.stacked_badges(
 player uuid references auth.users on delete cascade,badge text,earned timestamptz default now(),primary key(player,badge));
alter table public.stacked_limits enable row level security;
alter table public.stacked_flags enable row level security;
alter table public.stacked_badges enable row level security;
revoke all on public.stacked_flags,public.stacked_limits,public.stacked_badges from public,anon,authenticated;
alter table public.stacked_social_notifications drop constraint stacked_social_notifications_kind_check,
 add constraint stacked_social_notifications_kind_check check(kind in ('follow','request','accepted','like','comment','friend','connected','chat','event','cancel','rsvp','member','invite'));
create function public.stacked_limit_action(category_key text,maximum int) returns void language plpgsql security definer set search_path='' as $$
declare n int;
begin
 insert into public.stacked_limits as l(actor,category) values(auth.uid(),category_key)
 on conflict(actor,category) do update set
 used=case when l.started<=now()-interval '1 hour' then 1 else l.used+1 end,
 started=case when l.started<=now()-interval '1 hour' then now() else l.started end returning used into n;
 if n>maximum then raise exception 'Hourly limit reached'; end if;
end $$;
create function public.stacked_break_pair() returns trigger language plpgsql security definer set search_path='' as $$
begin
 delete from public.stacked_pairs where (sender=new.blocker_id and receiver=new.blocked_id)
 or (sender=new.blocked_id and receiver=new.blocker_id);
 return new;
end $$;
create trigger stacked_block_pair after insert on public.stacked_blocks for each row execute function public.stacked_break_pair();
create function public.stacked_performance(player uuid,period text)
returns jsonb language sql stable security definer set search_path='' as $$
 select to_jsonb(t)||jsonb_build_object('trend',(
 select jsonb_object_agg(bucket,net) from (
 select to_char(s.date::date,case when period in ('all','year') then 'YYYY-MM' else 'YYYY-MM-DD' end) bucket,
 sum(s.pnl) net from public.poker_sessions s where user_id=player and s.date::date between public.stacked_since(period)
 and timezone('America/New_York',now())::date group by 1) points))
 from public.stacked_totals(player,period,null) t;
$$;
revoke all on function public.stacked_limit_action(text,int),public.stacked_break_pair(),public.stacked_performance(uuid,text) from public,anon,authenticated;

create function public.stacked_community(action text,args jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid(); target uuid:=(args->>'id')::uuid; pair public.stacked_pairs; result jsonb;
 timeframe text:=coalesce(args->>'period','all'); allow_comparison boolean;
begin
 if me is null then raise exception 'Sign in required'; end if;
 if action='read' then
  update public.stacked_social_notifications set read_at=now() where id=target and recipient_id=me;
 elsif action='dismiss' then
  delete from public.stacked_social_notifications where id=target and recipient_id=me;
 elsif action='contact' then
  perform public.stacked_limit_action('contact',20);
  select public.stacked_social_person(me,u.id) into result from auth.users u
  join public.stacked_social_settings s on u.id=s.user_id and s.contact_match
  where u.id<>me and u.email_confirmed_at is not null and lower(u.email)=lower(trim(args->>'email'))
  and u.deleted_at is null and not public.stacked_social_blocked(me,u.id) limit 1;
  return result;
 elsif action='list' then
  select coalesce(jsonb_agg(public.stacked_social_person(me,other)||jsonb_build_object('state',state)),'[]') into result from (
   select case when sender=me then receiver else sender end other,
   case when accepted then 'friends' when sender=me then 'outgoing' else 'incoming' end state
   from public.stacked_pairs where sender=me or receiver=me order by created_at desc limit 200
  ) q where public.stacked_social_person(me,other) is not null;
  return result;
 elsif action='badges' then
  select coalesce(jsonb_agg(badge order by earned desc),'[]') into result from public.stacked_badges
  where player=target and (target=me or public.stacked_friends(me,target));
  return result;
 else
  if target is null or me=target or public.stacked_social_person(me,target) is null then raise exception 'Player unavailable'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(least(me::text,target::text)||greatest(me::text,target::text),0));
  if public.stacked_social_blocked(me,target) then raise exception 'Player unavailable'; end if;
  select * into pair from public.stacked_pairs where (sender=me and receiver=target) or (sender=target and receiver=me);
  if action='report' then
   insert into public.stacked_flags(reporter,subject,reason) values(me,target,trim(args->>'reason')) on conflict do nothing;
  elsif action='mutual' then
   if not coalesce(pair.accepted,false) then return null;end if;
   return jsonb_build_object(
    'friends',(select count(*) from public.stacked_pairs f where f.accepted and me in(f.sender,f.receiver)
     and public.stacked_friends(target,case when f.sender=me then f.receiver else f.sender end)),
    'groups',(select count(*) from public.group_members m join public.group_members t using(group_id) where m.user_id=me and t.user_id=target));
  elsif action in ('profile','compare') then
   if not coalesce(pair.accepted,false) or public.stacked_since(timeframe) is null or
    not exists(select from public.stacked_social_settings where user_id=target and friend_stats) then return null; end if;
   allow_comparison:=action='compare' and exists(select from public.stacked_social_settings where user_id=me and friend_stats);
   if action='compare' and not allow_comparison then return null; end if;
   result:=jsonb_build_object('friend',public.stacked_performance(target,timeframe),
    'self',case when allow_comparison then public.stacked_performance(me,timeframe) end);
   if allow_comparison and result->'self'<>'null' and result->'friend'<>'null' then
    insert into public.stacked_badges(player,badge) values(me,'Friendly Rivalry') on conflict do nothing;
   end if;
   return result;
  elsif action='send' and pair.sender is null then
   if public.stacked_social_person(me,me) is null then raise exception 'Choose a username first'; end if;
   perform public.stacked_limit_action('friend',15);
   insert into public.stacked_pairs(sender,receiver) values(me,target);
   perform public.stacked_social_notify(target,me,'friend');
  elsif action in ('send','accept') and pair.receiver=me and not pair.accepted then
   update public.stacked_pairs set accepted=true where sender=target and receiver=me;
   insert into public.stacked_badges(player,badge) values(me,'Connected'),(target,'Connected') on conflict do nothing;
   perform public.stacked_social_notify(target,me,'connected');
  elsif (action='decline' and pair.receiver=me and not pair.accepted)
   or (action='cancel' and pair.sender=me and not pair.accepted) or (action='remove' and pair.accepted) then
   delete from public.stacked_pairs where sender=pair.sender and receiver=pair.receiver;
  elsif action is distinct from 'send' then raise exception 'Request has changed'; end if;
 end if;
 return '{}';
end $$;
revoke all on function public.stacked_community(text,jsonb) from public,anon;
grant execute on function public.stacked_community(text,jsonb) to authenticated;

-- 20261217000300_clubs.sql
-- Requires UUID groups.id and text-compatible roles. Verify original FKs before rollout.
alter table public.stacked_social_notifications add column context_id uuid;
alter table public.groups add column archived_at timestamptz,add column invite_description text check(length(invite_description)<=500),
 add column portrait text check(portrait like 'https://%' and length(portrait)<2048),
 add column member_invites boolean not null default false;
create unique index stacked_unique_membership on public.group_members(group_id,user_id);
revoke insert,update,delete,truncate on public.groups,public.group_members from public,anon,authenticated;
alter table public.group_members enable row level security;
alter table public.groups enable row level security;
alter table public.profiles enable row level security;
create policy stacked_self_profile on public.profiles as restrictive for all using(id=auth.uid()) with check(id=auth.uid());
create policy stacked_self_membership on public.group_members as restrictive for select using(user_id=auth.uid());
create policy stacked_group_boundary on public.groups as restrictive for select using(archived_at is null and
 exists(select from public.group_members m where m.user_id=auth.uid() and m.group_id=groups.id));
create table public.stacked_removed(
 club uuid references public.groups on delete cascade,player uuid references auth.users on delete cascade,primary key(club,player));
alter table public.stacked_removed enable row level security;
revoke all on public.stacked_removed from public,anon,authenticated;
create table public.stacked_links(
 token text primary key default replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''),
 club uuid references public.groups on delete cascade, recipient uuid references auth.users on delete cascade, creator uuid references auth.users on delete cascade,
 expires timestamptz not null default now()+interval '7 days',revoked boolean default false);
create index stacked_active_links on public.stacked_links(club) where not revoked;
create table public.stacked_chat(
 id bigint generated always as identity primary key, club uuid not null references public.groups on delete cascade,
 author uuid not null references auth.users on delete cascade, body text not null check(length(trim(body)) between 1 and 2000),
 reply bigint references public.stacked_chat on delete set null, sent timestamptz default now());
create index stacked_chat_page on public.stacked_chat(club,id desc);
create table public.stacked_events(
 id uuid primary key default gen_random_uuid(),club uuid not null references public.groups on delete cascade,
 organizer uuid references auth.users on delete set null,title text not null check(length(trim(title)) between 1 and 100),
 starts timestamptz not null,ends timestamptz check(ends>starts),place text check(length(place)<=300),
 details text check(length(details)<=2000),capacity int check(capacity between 1 and 500),cancelled boolean default false);
create index stacked_event_list on public.stacked_events(club,starts);
create table public.stacked_attendance(
 event_id uuid references public.stacked_events on delete cascade,player uuid references auth.users on delete cascade,
 response text not null check(response in ('Going','Maybe','Not going')),primary key(event_id,player));
create table public.stacked_mutes(
 club uuid references public.groups on delete cascade, player uuid references auth.users on delete cascade,primary key(club,player));
alter table public.stacked_links enable row level security;
alter table public.stacked_chat enable row level security;
alter table public.stacked_events enable row level security;
alter table public.stacked_attendance enable row level security;
alter table public.stacked_mutes enable row level security;
revoke all on public.stacked_links,public.stacked_chat,public.stacked_events,public.stacked_attendance,public.stacked_mutes from public,anon,authenticated;

create function public.stacked_member_exit() returns trigger language plpgsql security definer set search_path='' as $$
begin
 delete from public.stacked_attendance a using public.stacked_events e
 where e.id=a.event_id and e.club=old.group_id and a.player=old.user_id and e.starts>now();
 delete from public.stacked_social_notifications where recipient_id=old.user_id and context_id=old.group_id;
 update public.stacked_links set revoked=true where club=old.group_id and (creator=old.user_id or recipient=old.user_id);
 return old;
end $$;
revoke all on function public.stacked_member_exit() from public,anon,authenticated;
create trigger stacked_member_exit after delete on public.group_members for each row execute function public.stacked_member_exit();
create function public.stacked_club(action text,args jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid(); gid uuid:=(args->>'group')::uuid; target uuid:=(args->>'target')::uuid;
 g public.groups; invitation public.stacked_links; my_role text; admin boolean; result jsonb; kind_key text;
 night public.stacked_events; event_key uuid:=(args->>'event')::uuid; person uuid;
begin
 if me is null then raise exception 'Sign in required'; end if;
 if action='pending' then
  select coalesce(jsonb_agg(jsonb_build_object('token',l.token,'name',gr.name,'expires',l.expires)),'[]') into result
  from public.stacked_links l join public.groups gr on gr.id=l.club and gr.archived_at is null
  join public.group_members m on m.group_id=l.club and m.user_id=l.creator
  where l.recipient=me and not l.revoked and l.expires>now() and not public.stacked_social_blocked(me,l.creator)
  and (m.role in ('owner','admin') or gr.member_invites)
  and not exists(select from public.group_members mine where mine.group_id=l.club and mine.user_id=me);
  return result;
 end if;
 if action='decline' then
  update public.stacked_links set revoked=true where token=args->>'token' and recipient=me;
  return '{}';
 end if;
 if action='create' then
  if args->>'name' is null or length(trim(args->>'name')) not between 1 and 80 then raise exception 'Enter a group name'; end if;
  insert into public.groups(name,owner_id) values(trim(args->>'name'),me) returning id into gid;
  insert into public.group_members(group_id,user_id,role) values(gid,me,'owner') on conflict(group_id,user_id) do nothing;
  insert into public.stacked_badges(player,badge) values(me,'Founding Member') on conflict do nothing;
  return jsonb_build_object('id',gid);
 end if;
 if action in ('preview','join') and args ? 'token' then
  select club into gid from public.stacked_links where token=args->>'token';
 end if;
 select * into g from public.groups where id=gid and archived_at is null for update;
 -- Legacy groups with no members must remain inaccessible even by code.
 if not found or not exists(select from public.group_members m
    where m.group_id=gid and m.user_id=g.owner_id and m.role='owner')
 then raise exception 'Group or invitation unavailable'; end if;
 select role into my_role from public.group_members where group_id=gid and user_id=me;
 admin:=coalesce(g.owner_id=me or my_role='admin',false);
 if action in ('preview','join') then
  if args ? 'token' then
   select l.* into invitation from public.stacked_links l join public.group_members m on m.user_id=l.creator and m.group_id=gid
    where l.club=gid and l.token=args->>'token' and not l.revoked and l.expires>clock_timestamp() and (l.recipient is null or l.recipient=me)
    and (m.role in ('admin','owner') or g.member_invites);
   if not found then raise exception 'Invitation expired or revoked'; end if;
  else invitation.creator:=g.owner_id; end if;
  if public.stacked_social_blocked(me,invitation.creator) or public.stacked_social_blocked(me,g.owner_id)
   then raise exception 'Invitation unavailable'; end if;
  if exists(select from public.stacked_removed where club=gid and player=me)
   and (invitation.recipient is distinct from me or invitation.creator is distinct from g.owner_id)
   then raise exception 'An invitation from the owner is required';end if;
  if action='preview' then
   return jsonb_build_object('name',g.name,'portrait',g.portrait,'description',g.invite_description,
    'inviter',(select coalesce(case when display_name not like '%@%' then display_name end,public.stacked_handle(username,id)) from public.profiles where id=invitation.creator),
    'count',(select count(*) from public.group_members where group_id=gid),'member',my_role is not null);
  end if;
  delete from public.stacked_removed where club=gid and player=me;
  insert into public.group_members(group_id,user_id,role) values(gid,me,'member') on conflict(group_id,user_id) do nothing;
  if found then kind_key:='member'; end if;
 elsif my_role is null then raise exception 'Membership required';
 elsif action='info' then
  select jsonb_build_object('description',g.description,'invite_description',g.invite_description,'portrait',g.portrait,'member_invites',g.member_invites,
   'unread',(select count(*) from public.stacked_social_notifications where recipient_id=me and context_id=gid and read_at is null and not public.stacked_social_blocked(me,actor_id)),
   'next',(select min(starts) from public.stacked_events where club=gid and not cancelled and starts>now() and not public.stacked_social_blocked(me,organizer)),
   'muted',exists(select from public.stacked_mutes where club=gid and player=me),
   'members',jsonb_agg(jsonb_build_object('id',m.user_id,'role',m.role,'name',public.stacked_handle(p.username,m.user_id),'avatar',s.avatar_url) order by m.user_id))
   into result from public.group_members m left join public.profiles p on p.id=m.user_id
   left join public.stacked_social_settings s on s.user_id=m.user_id
   where m.group_id=gid and not public.stacked_social_blocked(me,m.user_id);
  return result;
 elsif action='mute' then
  if (args->>'enabled')::boolean then insert into public.stacked_mutes values(gid,me) on conflict do nothing;
  else delete from public.stacked_mutes where club=gid and player=me; end if;
 elsif action='archive' and me=g.owner_id then
  update public.groups set archived_at=now() where id=gid;
  update public.stacked_links set revoked=true where club=gid;
  delete from public.group_members where group_id=gid;
 elsif action='invite' and (admin or g.member_invites) then
  if not public.stacked_friends(me,target) or exists(select from public.group_members where group_id=gid and user_id=target)
   then raise exception 'Choose a friend outside this group';end if;
  perform public.stacked_limit_action('invites',15);
  if exists(select from public.stacked_links where club=gid and recipient=target and expires>now() and not revoked)
   then raise exception 'Invitation already pending';end if;
  insert into public.stacked_links(club,creator,recipient) values(gid,me,target);
  perform public.stacked_social_notify(target,me,'invite');
 elsif action='link' and (admin or g.member_invites) then
  perform public.stacked_limit_action('links',30);
  insert into public.stacked_links(club,creator) values(gid,me) returning jsonb_build_object('token',token) into result;
  return result;
 elsif action='revoke' and admin then
  update public.stacked_links set revoked=true where club=gid;
 elsif action='settings' and admin then
  if not (args->>'member_invites')::boolean then
   update public.stacked_links l set revoked=true where l.club=gid and exists(
    select from public.group_members m where m.group_id=gid and m.user_id=l.creator and m.role='member');
  end if;
  update public.groups set description=coalesce(args->>'description',description),invite_description=args->>'invite_description',portrait=nullif(args->>'portrait',''),
   member_invites=(args->>'member_invites')::boolean where id=gid;
 elsif action='leave' and g.owner_id<>me then
  delete from public.group_members where group_id=gid and user_id=me;
  update public.stacked_links set revoked=true where club=gid and creator=me;
 elsif action in ('promote','demote','transfer','remove') and me=g.owner_id and target<>me then
  if not exists(select from public.group_members where user_id=target and group_id=gid) then raise exception 'Member unavailable'; end if;
  if action='remove' then
   insert into public.stacked_removed values(gid,target) on conflict do nothing;
   delete from public.group_members where group_id=gid and user_id=target;
  else
   if action='transfer' then
    update public.groups set owner_id=target where id=gid;
    update public.group_members set role='member' where group_id=gid and user_id=me;
   end if;
   update public.group_members set role=case action when 'transfer' then 'owner' when 'promote' then 'admin' else 'member' end
   where group_id=gid and user_id=target;
  end if;
  update public.stacked_links set revoked=true where club=gid and creator in (me,target);
 elsif action='messages' then
  select coalesce(jsonb_agg(to_jsonb(q) order by q.id),'[]') into result from (
   select c.id,c.author,c.body,c.sent,c.reply,public.stacked_handle(p.username,c.author) username,s.avatar_url from public.stacked_chat c
   left join public.profiles p on p.id=c.author left join public.stacked_social_settings s on s.user_id=c.author
   where c.club=gid and c.id<coalesce((args->>'before')::bigint,9223372036854775807) and not public.stacked_social_blocked(me,c.author)
   order by c.id desc limit 40) q;
  return result;
 elsif action='message' then
  perform public.stacked_limit_action('messages',180);
  if args->>'reply' is not null and not exists(select from public.stacked_chat where club=gid and id=(args->>'reply')::bigint
    and not public.stacked_social_blocked(me,author)) then raise exception 'Reply unavailable'; end if;
  insert into public.stacked_chat(club,author,body,reply) values(gid,me,trim(args->>'body'),(args->>'reply')::bigint);
  kind_key:='chat';
 elsif action='delete_message' then
  delete from public.stacked_chat where id=(args->>'id')::bigint and club=gid and (author=me or admin);
  if not found then raise exception 'Message unavailable'; end if;
 elsif action='events' then
  select coalesce(jsonb_agg(to_jsonb(e)||jsonb_build_object(
    'going',(select count(*) from public.stacked_attendance where event_id=e.id and response='Going'),
    'attendance',(select jsonb_agg(jsonb_build_object('id',a.player,'name',public.stacked_handle(p.username,a.player),'response',a.response))
    from public.stacked_attendance a left join public.profiles p on p.id=a.player where event_id=e.id and not public.stacked_social_blocked(me,a.player)))
    order by starts),'[]') into result from public.stacked_events e where club=gid and not cancelled and starts>=now()
    and (organizer is null or not public.stacked_social_blocked(me,organizer));
  return result;
 elsif action='schedule' and admin then
  if event_key is not null and not exists(select from public.stacked_events where id=event_key and club=gid and not cancelled)
   then raise exception 'Event unavailable';end if;
  perform public.stacked_limit_action('schedule',30);
  if (args->>'starts')::timestamptz<=now() then raise exception 'Choose a future time'; end if;
  insert into public.stacked_events(id,club,organizer,title,starts,ends,place,details,capacity)
   values(coalesce(event_key,gen_random_uuid()),gid,me,args->>'title',(args->>'starts')::timestamptz,
    (args->>'ends')::timestamptz,args->>'place',args->>'details',(args->>'capacity')::int)
   on conflict(id) do update set title=excluded.title,starts=excluded.starts,ends=excluded.ends,place=excluded.place,
   details=excluded.details,capacity=excluded.capacity where stacked_events.club=gid and not stacked_events.cancelled
   and (excluded.capacity is null or excluded.capacity>=(select count(*) from public.stacked_attendance where event_id=event_key and response='Going'));
  if not found then raise exception 'Check event capacity'; end if;
  if event_key is null then insert into public.stacked_badges(player,badge) values(me,'Host') on conflict do nothing; end if;
  kind_key:='event';
 elsif action='cancel' and admin then
  update public.stacked_events set cancelled=true where id=event_key and club=gid and not cancelled;
  if found then kind_key:='cancel'; end if;
 elsif action='rsvp' then
  select * into night from public.stacked_events where id=event_key and club=gid and not cancelled and starts>now() for update;
  if not found then raise exception 'Event unavailable'; end if;
  if public.stacked_social_blocked(me,night.organizer) then raise exception 'Event unavailable';end if;
  if (select response from public.stacked_attendance where event_id=event_key and player=me) is not distinct from args->>'response' then return '{}';end if;
  perform public.stacked_limit_action('rsvp',40);
  delete from public.stacked_attendance where event_id=event_key and player=me;
  if args->>'response' is not null then
   if args->>'response'='Going' and night.capacity<=(select count(*) from public.stacked_attendance where event_id=event_key and response='Going')
    then raise exception 'Event full'; end if;
   insert into public.stacked_attendance values(event_key,me,args->>'response');
   if night.organizer<>me then insert into public.stacked_badges(player,badge) values(night.organizer,'Organized') on conflict do nothing; end if;
  end if;
  kind_key:='rsvp';
 else raise exception 'Action not permitted'; end if;
 if kind_key is not null then
  for person in select user_id from public.group_members where group_id=gid and user_id<>me
    and not exists(select from public.stacked_mutes where club=gid and player=user_id) loop
   if not public.stacked_social_blocked(person,me) then
    insert into public.stacked_social_notifications(recipient_id,actor_id,kind,context_id) values(person,me,kind_key,gid);
   end if;
  end loop;
 end if;
 return jsonb_build_object('id',gid);
end $$;
revoke all on function public.stacked_club(text,jsonb) from public,anon;
grant execute on function public.stacked_club(text,jsonb) to authenticated;

-- 20261217000400_activity.sql
alter table public.poker_sessions add column play_mode text check(play_mode in ('Online','Live'));
create index stacked_session_range on public.poker_sessions(user_id,date);
create function public.stacked_check_log() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.buyin is null or new.cashout is null or new.buyin<0 or new.hours<0
 or new.buyin::text in ('NaN','Infinity') or new.cashout::text in ('NaN','Infinity') or new.hours::text in ('NaN','Infinity')
 then raise exception 'Invalid session values'; end if;
 if new.date is null or new.date::text !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 or to_char(new.date::date,'YYYY-MM-DD')<>new.date::text then raise exception 'Use YYYY-MM-DD for the session date'; end if;
 new.pnl:=new.cashout-new.buyin;
 if new.group_id is not null and (tg_op='INSERT' or new.group_id is distinct from old.group_id) and
 not exists(select from public.group_members where user_id=new.user_id and group_id=new.group_id)
 then raise exception 'Membership required'; end if;
 return new;
end $$;
create trigger stacked_validate_session before insert or update on public.poker_sessions for each row execute function public.stacked_check_log();

create function public.stacked_recorded() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.hours>0 and new.play_mode is not null and new.date is not null and new.date::date<=timezone('America/New_York',now())::date then
  insert into public.stacked_badges(player,badge) values(new.user_id,'Record Keeper') on conflict do nothing;
 end if;
 return new;
end $$;
create trigger stacked_log_badge after insert or update on public.poker_sessions for each row execute function public.stacked_recorded();

alter table public.stacked_social_settings add column muted_categories text[] not null default '{}';
alter table public.stacked_social_notifications drop constraint stacked_social_notifications_kind_check,
 drop constraint stacked_social_notifications_check,
 add constraint stacked_notification_actor check(recipient_id<>actor_id or kind in ('achievement','champion','reminder')),
 add constraint stacked_notification_types check(kind in ('follow','request','accepted','like','comment','friend','connected','chat','event','cancel','rsvp','member','invite','achievement','champion','reminder')),
 add column label text;
create function public.stacked_categories(muted text[] default null) returns text[]
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 if muted is not null then
  if cardinality(muted)>6 or not muted<@array['Friends','Feed','Groups','Chat','Events','Achievements'] then raise exception 'Unknown category'; end if;
  insert into public.stacked_social_settings(user_id,muted_categories) values(auth.uid(),muted)
   on conflict(user_id) do update set muted_categories=excluded.muted_categories;
 end if;
 return coalesce((select muted_categories from public.stacked_social_settings where user_id=auth.uid()),'{}');
end $$;
create function public.stacked_notice_filter() returns trigger language plpgsql security definer set search_path='' as $$
declare category text;
begin
 category:=case when new.kind in ('friend','connected','request','accepted','follow') then 'Friends'
 when new.kind in ('like','comment') then 'Feed' when new.kind='chat' then 'Chat'
 when new.kind in ('member','invite') then 'Groups'
 when new.kind in ('achievement','champion') then 'Achievements' else 'Events' end;
 if exists(select from public.stacked_social_settings where user_id=new.recipient_id and category=any(muted_categories)) then return null; end if;
 if new.kind in ('like','friend','request','chat','rsvp','follow','connected') then
  perform pg_advisory_xact_lock(hashtextextended(new.recipient_id::text||new.actor_id::text||new.kind,17));
  if exists(select from public.stacked_social_notifications n where recipient_id=new.recipient_id and actor_id=new.actor_id
   and n.kind=new.kind and n.post_id is not distinct from new.post_id and n.context_id is not distinct from new.context_id
   and n.read_at is null and n.created_at>now()-interval '5 minutes') then return null; end if;
 end if;
 return new;
end $$;
create trigger stacked_filter before insert on public.stacked_social_notifications for each row execute function public.stacked_notice_filter();
create function public.stacked_unlock() returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.stacked_social_notifications(recipient_id,actor_id,kind,label) values(new.player,new.player,'achievement',new.badge);
 return new;
end $$;
create trigger stacked_achievement after insert on public.stacked_badges for each row execute function public.stacked_unlock();

-- Private, viewer-relative daily samples. No client-submitted scores or historical player identities in responses.
create table public.stacked_snapshots(
 viewer uuid references auth.users on delete cascade,scope_key text,subject uuid references auth.users on delete cascade,
 sampled date,position bigint not null,primary key(viewer,scope_key,sampled,subject));
alter table public.stacked_snapshots enable row level security;
revoke all on public.stacked_snapshots from public,anon,authenticated;
create function public.stacked_standings(scope text,group_key text,period text,metric text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid(); rows_data jsonb; key_name text; day_key date:=timezone('America/New_York',now())::date;
begin
 rows_data:=public.stacked_board(scope,group_key,period,metric);
 key_name:=concat_ws('/',scope,case when scope='groups' then group_key end,metric,period,public.stacked_since(period));
 insert into public.stacked_snapshots(viewer,scope_key,subject,sampled,position)
 select me,key_name,(value->>'user_id')::uuid,day_key,(value->>'rank')::bigint from jsonb_array_elements(rows_data)
 where value->>'rank' is not null on conflict do nothing;
 return (select coalesce(jsonb_agg(r.value||jsonb_build_object('movement',h.position-(r.value->>'rank')::bigint) order by r.ord),'[]')
 from jsonb_array_elements(rows_data) with ordinality r(value,ord) left join public.stacked_snapshots h on
 h.viewer=me and h.scope_key=key_name and h.subject=(r.value->>'user_id')::uuid and h.sampled=day_key-1);
end $$;

create table public.stacked_reminded(
 night uuid references public.stacked_events on delete cascade,player uuid references auth.users on delete cascade,
 start_time timestamptz,primary key(night,player,start_time));
create table public.stacked_winners(
 club uuid references public.groups on delete cascade,player uuid references auth.users on delete cascade,
 month_key date,primary key(club,player,month_key));
alter table public.stacked_reminded enable row level security;
alter table public.stacked_winners enable row level security;
revoke all on public.stacked_reminded,public.stacked_winners from public,anon,authenticated;
create function public.stacked_crowns(gid uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(public.stacked_handle(p.username,w.player)),'[]') from public.stacked_winners w
 join public.stacked_social_settings ss on ss.user_id=w.player and ss.leaderboard_opt_in
 join public.group_members gm on gm.user_id=w.player and gm.group_id=w.club
 left join public.profiles p on p.id=w.player
 where w.club=gid and w.month_key=(date_trunc('month',timezone('America/New_York',now()))-interval '1 month')::date
 and exists(select from public.group_members where group_id=gid and user_id=auth.uid())
 and not public.stacked_social_blocked(auth.uid(),w.player);
$$;
revoke all on function public.stacked_crowns(uuid) from public,anon;
grant execute on function public.stacked_crowns(uuid) to authenticated;

create function public.stacked_activity_job() returns void language plpgsql security definer set search_path='' as $$
declare today_et date:=timezone('America/New_York',now())::date;
begin
 delete from public.stacked_snapshots where sampled<today_et-2;
 with due as (
 insert into public.stacked_reminded(night,player,start_time)
 select e.id,a.player,e.starts from public.stacked_events e join public.stacked_attendance a on e.id=a.event_id
 join public.group_members m on m.group_id=e.club and m.user_id=a.player
 where a.response='Going' and not e.cancelled and e.starts between now() and now()+interval '1 hour'
 and not public.stacked_social_blocked(a.player,e.organizer)
 and not exists(select from public.stacked_mutes where club=e.club and player=a.player)
 on conflict do nothing returning *)
 insert into public.stacked_social_notifications(recipient_id,actor_id,kind,context_id)
 select player,player,'reminder',e.club from due join public.stacked_events e on e.id=night;
 if extract(day from today_et)=1 then
  with scores as (
   select m.group_id,m.user_id,rank() over(partition by m.group_id order by sum(s.pnl) desc) place,
    count(*) over(partition by m.group_id) participants
   from public.group_members m join public.stacked_social_settings ss on ss.user_id=m.user_id and ss.leaderboard_opt_in
   join public.poker_sessions s on s.user_id=m.user_id and s.group_id=m.group_id
   where s.date::date>=today_et-interval '1 month' and s.date::date<today_et
   group by m.group_id,m.user_id
  ), winners as (
   insert into public.stacked_winners select group_id,user_id,today_et-interval '1 month' from scores
   where place=1 and participants>=2 and not exists(select from public.stacked_winners where club=group_id and month_key=today_et-interval '1 month')
   on conflict do nothing returning *
  ), awards as (
   insert into public.stacked_badges(player,badge) select player,'Group Champion' from winners on conflict do nothing
  )
  insert into public.stacked_social_notifications(recipient_id,actor_id,kind,context_id)
  select m.user_id,w.player,'champion',w.club from winners w join public.group_members m on m.group_id=w.club
  where not public.stacked_social_blocked(m.user_id,w.player) and not exists(select from public.stacked_mutes where club=w.club and player=m.user_id);
 end if;
end $$;
revoke all on function public.stacked_check_log(),public.stacked_recorded(),public.stacked_notice_filter(),public.stacked_unlock(),
 public.stacked_activity_job(),public.stacked_categories(text[]),public.stacked_standings(text,text,text,text) from public,anon,authenticated;
grant execute on function public.stacked_categories(text[]),public.stacked_standings(text,text,text,text) to authenticated;

-- 20261217000500_inbox.sql
create table public.stacked_devices(
 token text primary key check(token~'^[0-9a-f]{32,512}$'),player uuid not null references auth.users on delete cascade,
 registered timestamptz default now());
alter table public.stacked_devices enable row level security;
revoke all on public.stacked_devices from public,anon,authenticated;
create index stacked_device_owner on public.stacked_devices(player);
create table public.stacked_delivery(
 notice uuid references public.stacked_social_notifications on delete cascade,
 token text references public.stacked_devices on delete cascade, claimed timestamptz default now(),primary key(notice,token));
alter table public.stacked_delivery enable row level security;
revoke all on public.stacked_delivery from public,anon,authenticated;
create function public.stacked_device(device_token text,enabled boolean) returns void
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 if enabled then
  perform public.stacked_limit_action('device',20);
  insert into public.stacked_devices(token,player) values(device_token,auth.uid())
  on conflict(token) do update set player=auth.uid(),registered=now();
 else delete from public.stacked_devices where token=device_token and player=auth.uid(); end if;
end $$;
-- Explicit sandbox recipient and notification only. Never broadcast.
create function public.stacked_claim_push(recipient uuid,notice_id uuid) returns table(device text)
language sql security definer set search_path='' as $$
 insert into public.stacked_delivery(notice,token)
 select n.id,d.token from public.stacked_social_notifications n join public.stacked_devices d on d.player=n.recipient_id
 where n.id=notice_id and n.recipient_id=recipient and n.read_at is null and d.registered<=n.created_at
 and not public.stacked_social_blocked(recipient,n.actor_id)
 and (n.post_id is null or public.stacked_social_can_post(recipient,n.post_id))
 and (n.context_id is null or (exists(select from public.group_members m where m.group_id=n.context_id and m.user_id=recipient)
 and not exists(select from public.stacked_mutes where club=n.context_id and player=recipient)))
 on conflict do nothing returning token;
$$;
revoke all on function public.stacked_claim_push(uuid,uuid),public.stacked_device(text,boolean) from public,anon,authenticated;
grant execute on function public.stacked_claim_push(uuid,uuid) to service_role;
grant execute on function public.stacked_device(text,boolean) to authenticated;

create function public.stacked_inbox() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(item order by stamp desc),'[]') from (
 select jsonb_build_object('id',n.id,'kind',n.kind,'actor',public.stacked_social_person(auth.uid(),n.actor_id),
 'post_id',n.post_id,'created_at',n.created_at,'read_at',n.read_at,'group',n.context_id,'label',n.label) item,n.created_at stamp
 from public.stacked_social_notifications n where n.recipient_id=auth.uid()
 and not public.stacked_social_blocked(auth.uid(),n.actor_id)
 and (n.post_id is null or public.stacked_social_can_post(auth.uid(),n.post_id))
 and (n.context_id is null or exists(select from public.group_members where user_id=auth.uid() and group_id=n.context_id))
 order by n.created_at desc limit 100) notices;
$$;
create function public.stacked_report_month(month_key date) returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or month_key is null or extract(day from month_key)<>1 then raise exception 'Invalid month'; end if;
 select jsonb_build_object('sessions',count(*),'profit',sum(pnl),'wins',count(*) filter(where pnl>0)) into result
 from public.poker_sessions where user_id=auth.uid() and date::date>=month_key and date::date<month_key+interval '1 month';
 if (result->>'sessions')::int>0 then
  insert into public.stacked_badges(player,badge) values(auth.uid(),'Analyst') on conflict do nothing;
 end if;
 return result;
end $$;
revoke all on function public.stacked_inbox(),public.stacked_report_month(date) from public,anon;
grant execute on function public.stacked_inbox(),public.stacked_report_month(date) to authenticated;

notify pgrst, 'reload schema';
commit;

-- Metadata only. No customer rows or account information.
select signature, p.oid is not null as installed,
       pg_get_function_arguments(p.oid) as parameters,
       has_function_privilege('authenticated',p.oid,'execute') as callable
from (values
 ('public.stacked_social_read(text,jsonb)'),
 ('public.stacked_save_post(jsonb)'),
 ('public.stacked_ranking_preferences(boolean)'),
 ('public.stacked_privacy(jsonb)'),
 ('public.stacked_community(text,jsonb)'),
 ('public.stacked_club(text,jsonb)'),
 ('public.stacked_standings(text,text,text,text)'),
 ('public.stacked_inbox()')
) as expected(signature)
left join pg_proc p on p.oid=to_regprocedure(signature);
