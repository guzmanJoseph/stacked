begin;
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
commit;
