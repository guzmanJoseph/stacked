-- Stacked social: additive tables, opt-in sharing, restricted raw sessions.
-- Apply only after checking staging schema and existing policies (see docs/social.md).
begin;
create table public.stacked_social_settings (
 user_id uuid primary key references auth.users(id) on delete cascade,
 bio text not null default '' check (char_length(bio)<=300),
 avatar_url text check (char_length(avatar_url)<=2048 and avatar_url ~ '^https://'),
 is_private boolean not null default true,
 share_stats boolean not null default false
);
create table public.stacked_follows (
 follower_id uuid references auth.users(id) on delete cascade,
 followed_id uuid references auth.users(id) on delete cascade,
 status text not null check(status in ('pending','accepted')),
 created_at timestamptz not null default now(),
 primary key(follower_id,followed_id), check(follower_id<>followed_id)
);
create index stacked_follows_reverse on public.stacked_follows(followed_id,status);
create table public.stacked_blocks (
 blocker_id uuid references auth.users(id) on delete cascade,
 blocked_id uuid references auth.users(id) on delete cascade,
 primary key(blocker_id,blocked_id), check(blocker_id<>blocked_id)
);
create table public.stacked_social_posts (
 id uuid primary key default gen_random_uuid(),
 author_id uuid not null references auth.users(id) on delete cascade,
 session_id text not null,
 caption text not null default '' check(char_length(caption)<=1000),
 session_type text not null default 'Poker session' check(char_length(session_type)<=80),
 share_profit boolean not null default false,
 created_at timestamptz not null default now(),
 unique(author_id,session_id)
);
create index stacked_social_posts_author on public.stacked_social_posts(author_id,created_at desc);
create table public.stacked_social_likes (
 post_id uuid references public.stacked_social_posts(id) on delete cascade,
 user_id uuid references auth.users(id) on delete cascade,
 primary key(post_id,user_id)
);
create table public.stacked_social_comments (
 id uuid primary key default gen_random_uuid(),
 post_id uuid not null references public.stacked_social_posts(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 body text not null check(char_length(trim(body)) between 1 and 1000),
 created_at timestamptz not null default now()
);
create table public.stacked_social_hidden (
 user_id uuid references auth.users(id) on delete cascade,
 post_id uuid references public.stacked_social_posts(id) on delete cascade,
 primary key(user_id,post_id)
);
create table public.stacked_social_reports (
 user_id uuid references auth.users(id) on delete cascade,
 post_id uuid references public.stacked_social_posts(id) on delete cascade,
 reason text not null check(char_length(trim(reason)) between 1 and 500),
 created_at timestamptz not null default now(),
 primary key(user_id,post_id)
);
create table public.stacked_social_notifications (
 id uuid primary key default gen_random_uuid(),
 recipient_id uuid not null references auth.users(id) on delete cascade,
 actor_id uuid not null references auth.users(id) on delete cascade,
 kind text not null check(kind in ('follow','request','accepted','like','comment')),
 post_id uuid references public.stacked_social_posts(id) on delete cascade,
 created_at timestamptz not null default now(),
 read_at timestamptz,
 check(recipient_id<>actor_id)
);
create index stacked_social_notifications_inbox on public.stacked_social_notifications(recipient_id,created_at desc);

-- No direct client access to the social tables. All reads/writes pass through
-- the explicitly authorized RPCs below. The definer must be the migration owner.
do $$
declare t text;
begin
 foreach t in array array['stacked_social_settings','stacked_follows','stacked_blocks','stacked_social_posts','stacked_social_likes','stacked_social_comments','stacked_social_hidden','stacked_social_reports','stacked_social_notifications'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public, anon, authenticated',t);
 end loop;
end $$;

-- Existing profiles are the canonical username source. Do not silently rename users.
create unique index if not exists stacked_profiles_username_ci on public.profiles(lower(username)) where username is not null;
alter table public.poker_sessions enable row level security;
-- Restrictive policy intersects with any existing permissive policies.
create policy stacked_session_owner_boundary on public.poker_sessions as restrictive for all to public
 using (auth.uid()=user_id) with check(auth.uid()=user_id);
create policy stacked_session_owner_access on public.poker_sessions for all to authenticated
 using (auth.uid()=user_id) with check(auth.uid()=user_id);

create function public.stacked_social_blocked(a uuid,b uuid) returns boolean
 language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.stacked_blocks where (blocker_id=a and blocked_id=b) or (blocker_id=b and blocked_id=a));
$$;
create function public.stacked_social_can_view(viewer uuid,target uuid) returns boolean
 language sql stable security definer set search_path='' as $$
 select viewer is not null and not public.stacked_social_blocked(viewer,target)
 and exists(select 1 from public.stacked_social_settings s where s.user_id=target and
 (viewer=target or not s.is_private or exists(select 1 from public.stacked_follows f where f.follower_id=viewer and f.followed_id=target and f.status='accepted')));
$$;
create function public.stacked_social_person(viewer uuid,target uuid) returns jsonb
 language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',p.id,'username',p.username,'display_name',p.display_name,
 'bio',case when public.stacked_social_can_view(viewer,target) then s.bio else '' end,
 'avatar_url',s.avatar_url,'is_private',s.is_private,
 'relationship',coalesce((select f.status from public.stacked_follows f where f.follower_id=viewer and f.followed_id=target),'none'),
 'followers',case when public.stacked_social_can_view(viewer,target) then (select count(*) from public.stacked_follows f where f.followed_id=target and f.status='accepted' and not public.stacked_social_blocked(viewer,f.follower_id)) end,
 'following',case when public.stacked_social_can_view(viewer,target) then (select count(*) from public.stacked_follows f where f.follower_id=target and f.status='accepted' and not public.stacked_social_blocked(viewer,f.followed_id)) end)
 from public.profiles p join public.stacked_social_settings s on s.user_id=p.id
 where p.id=target and viewer is not null and not public.stacked_social_blocked(viewer,target);
$$;
create function public.stacked_social_can_post(viewer uuid,post uuid) returns boolean
 language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.stacked_social_posts p join public.poker_sessions s
 on s.id::text=p.session_id and s.user_id=p.author_id
 where p.id=post and public.stacked_social_can_view(viewer,p.author_id));
$$;
create function public.stacked_social_post_json(viewer uuid,post uuid) returns jsonb
 language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',p.id,'author',public.stacked_social_person(viewer,p.author_id),
 'created_at',p.created_at,'date',s.date,'session_type',p.session_type,'hours',s.hours,
 'pnl',case when p.share_profit then s.pnl end,'caption',p.caption,
 'liked',exists(select 1 from public.stacked_social_likes l where l.post_id=p.id and l.user_id=viewer),
 'likes',(select count(*) from public.stacked_social_likes l where l.post_id=p.id and not public.stacked_social_blocked(viewer,l.user_id) and not public.stacked_social_blocked(p.author_id,l.user_id)),
 'comments',(select count(*) from public.stacked_social_comments c where c.post_id=p.id and not public.stacked_social_blocked(viewer,c.user_id) and not public.stacked_social_blocked(p.author_id,c.user_id)))
 from public.stacked_social_posts p join public.poker_sessions s on s.id::text=p.session_id and s.user_id=p.author_id
 where p.id=post and public.stacked_social_can_post(viewer,post);
$$;
create function public.stacked_social_notify(recipient uuid,actor uuid,event text,post uuid default null) returns void
 language plpgsql security definer set search_path='' as $$
 begin
 if recipient<>actor and not public.stacked_social_blocked(recipient,actor) then
 insert into public.stacked_social_notifications(recipient_id,actor_id,kind,post_id) values(recipient,actor,event,post);
 end if;
 end $$;

-- Explicitly shared, financial-opt-in sessions only; no private source records.
create function public.stacked_social_read(action text, args jsonb default '{}'::jsonb) returns jsonb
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
   (select public.stacked_social_person(me,p.id) person from public.profiles p join public.stacked_social_settings s on s.user_id=p.id
   where p.id<>me and not public.stacked_social_blocked(me,p.id)
   and (q='' or strpos(lower(coalesce(p.username,'')),lower(q))>0 or strpos(lower(coalesce(p.display_name,'')),lower(q))>0)
   order by p.username,p.id limit 50) x;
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
    (p.author_id=me or exists(select 1 from public.stacked_follows f where f.follower_id=me and f.followed_id=p.author_id and f.status='accepted'))))
   order by p.created_at desc,p.id desc limit 50 offset greatest(0,least(10000,coalesce((args->>'offset')::integer,0)))) x;
  if action='profile' then
   return jsonb_build_object('profile',public.stacked_social_person(me,target),'can_view',public.stacked_social_can_view(me,target),'posts',result,
   'stats',(select jsonb_build_object('profit',coalesce(sum(s.pnl),0),'hours',coalesce(sum(s.hours),0),'sessions',count(*),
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
  select coalesce(jsonb_agg(jsonb_build_object('id',b.blocked_id,'username',p.username)),'[]'::jsonb) into result
  from public.stacked_blocks b left join public.profiles p on p.id=b.blocked_id where b.blocker_id=me;
 else raise exception 'Unknown social read';
 end if;
 return result;
 end $$;

create function public.stacked_social_write(action text, args jsonb default '{}'::jsonb) returns jsonb
 language plpgsql security definer set search_path='' as $$
 declare me uuid:=auth.uid(); target uuid; post uuid; owner_id uuid; changed integer; state text; handle text;
 begin
 if me is null then raise exception 'Authentication required'; end if;
 if action='settings' then
  handle:=trim(coalesce(args->>'username',''));
  if handle !~ '^[A-Za-z0-9_][A-Za-z0-9_.-]{2,23} letters, numbers, dots, dashes or underscores'; end if;
  insert into public.profiles(id,username,display_name,email)
  select me,handle,coalesce(nullif(left(trim(args->>'display_name'),80),''),handle),email from auth.users where id=me
  on conflict(id) do update set username=excluded.username,display_name=excluded.display_name;
  insert into public.stacked_social_settings(user_id,bio,avatar_url,is_private,share_stats)
  values(me,coalesce(args->>'bio',''),nullif(trim(args->>'avatar_url'),''),coalesce((args->>'is_private')::boolean,true),coalesce((args->>'share_stats')::boolean,false))
  on conflict(user_id) do update set bio=excluded.bio,avatar_url=excluded.avatar_url,is_private=excluded.is_private,share_stats=excluded.share_stats;
  return '{}'::jsonb;
 end if;
 if action='read_notifications' then
  update public.stacked_social_notifications set read_at=now() where recipient_id=me and read_at is null;
  return '{}'::jsonb;
 end if;
 if not exists(select 1 from public.stacked_social_settings where user_id=me) then raise exception 'Set up your social profile first'; end if;
 if action in ('follow','unfollow','accept','decline','remove_follower','block','unblock') then
  target:=(args->>'user_id')::uuid;
  if target is null or target=me then raise exception 'Invalid player'; end if;
  -- serialize relationship changes, including concurrent blocks and follow requests.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(least(me::text,target::text)||greatest(me::text,target::text),0));
  if action='block' then
   if not exists(select 1 from public.stacked_social_settings where user_id=target) then raise exception 'Player not available'; end if;
   insert into public.stacked_blocks values(me,target) on conflict do nothing;
   delete from public.stacked_follows where (follower_id=me and followed_id=target) or (follower_id=target and followed_id=me);
   delete from public.stacked_social_notifications where (recipient_id=me and actor_id=target) or (recipient_id=target and actor_id=me);
  elsif action='unblock' then delete from public.stacked_blocks where blocker_id=me and blocked_id=target;
  else
   if public.stacked_social_blocked(me,target) then raise exception 'Player not available'; end if;
   if action='follow' then
    select case when is_private then 'pending' else 'accepted' end into state from public.stacked_social_settings where user_id=target;
    if state is null then raise exception 'Player not available'; end if;
    insert into public.stacked_follows(follower_id,followed_id,status) values(me,target,state) on conflict do nothing;
    get diagnostics changed=row_count;
    if changed>0 then perform public.stacked_social_notify(target,me,case when state='pending' then 'request' else 'follow' end); end if;
   elsif action='unfollow' then delete from public.stacked_follows where follower_id=me and followed_id=target;
   elsif action='accept' then
    update public.stacked_follows set status='accepted' where follower_id=target and followed_id=me and status='pending';
    get diagnostics changed=row_count;
    if changed>0 then perform public.stacked_social_notify(target,me,'accepted'); end if;
   elsif action='decline' then delete from public.stacked_follows where follower_id=target and followed_id=me and status='pending';
   elsif action='remove_follower' then delete from public.stacked_follows where follower_id=target and followed_id=me;
   end if;
  end if;
 elsif action='publish' then
  if not exists(select 1 from public.poker_sessions where id::text=args->>'session_id' and user_id=me) then raise exception 'Session not available'; end if;
  insert into public.stacked_social_posts(author_id,session_id,caption,session_type,share_profit)
  values(me,args->>'session_id',coalesce(args->>'caption',''),coalesce(nullif(trim(args->>'session_type'),''),'Poker session'),coalesce((args->>'share_profit')::boolean,false))
  on conflict(author_id,session_id) do update set caption=excluded.caption,session_type=excluded.session_type,share_profit=excluded.share_profit;
 elsif action in ('delete','hide','report','like','unlike','comment','delete_comment') then
  post:=(args->>'post_id')::uuid;
  select author_id into owner_id from public.stacked_social_posts where id=post;
  if action='delete' then
   delete from public.stacked_social_posts where id=post and author_id=me;
  elsif action='delete_comment' then
   delete from public.stacked_social_comments where id=(args->>'comment_id')::uuid and post_id=post and (user_id=me or owner_id=me);
  else
   if not public.stacked_social_can_post(me,post) then raise exception 'Post not available'; end if;
   if action='hide' then insert into public.stacked_social_hidden values(me,post) on conflict do nothing;
   elsif action='report' then insert into public.stacked_social_reports(user_id,post_id,reason) values(me,post,args->>'reason') on conflict do nothing;
   elsif action='like' then
    insert into public.stacked_social_likes values(post,me) on conflict do nothing;
    get diagnostics changed=row_count;
    if changed>0 then perform public.stacked_social_notify(owner_id,me,'like',post); end if;
   elsif action='unlike' then delete from public.stacked_social_likes where post_id=post and user_id=me;
   elsif action='comment' then
    insert into public.stacked_social_comments(post_id,user_id,body) values(post,me,trim(args->>'body'));
    perform public.stacked_social_notify(owner_id,me,'comment',post);
   end if;
  end if;
 else raise exception 'Unknown social write';
 end if;
 return '{}'::jsonb;
 end $$;

-- Return aggregates only. Group membership is an existing sharing boundary;
-- Everyone and Friends use financial-opt-in shared posts only.
create function public.stacked_rankings(scope text, group_key text default null, period text default 'all') returns jsonb
 language plpgsql stable security definer set search_path='' as $$
 declare me uuid:=auth.uid(); since date; result jsonb;
 begin
 if me is null then raise exception 'Authentication required'; end if;
 since:=case period when 'week' then date_trunc('week',timezone('America/New_York',now()))::date when 'month' then date_trunc('month',timezone('America/New_York',now()))::date when 'year' then date_trunc('year',timezone('America/New_York',now()))::date when 'all' then '-infinity'::date else null end;
 if since is null or scope is null or scope not in ('everyone','friends','groups') then raise exception 'Invalid ranking filter'; end if;
 if scope='groups' and not exists(select 1 from public.group_members m where m.user_id=me and m.group_id::text=group_key) then raise exception 'Group membership required'; end if;
 select coalesce(jsonb_agg(to_jsonb(r) order by r.total_profit desc,r.user_id),'[]'::jsonb) into result from (
  select s.user_id,p.username,p.display_name,coalesce(sum(s.pnl),0) total_profit,count(*) sessions,coalesce(sum(s.hours),0) hours
  from public.poker_sessions s left join public.profiles p on p.id=s.user_id
  where s.date::date>=since and not public.stacked_social_blocked(me,s.user_id) and (
   (scope='groups' and s.group_id::text=group_key and exists(select 1 from public.group_members m where m.group_id::text=group_key and m.user_id=s.user_id))
   or (scope in ('everyone','friends') and exists(select 1 from public.stacked_social_posts sp join public.stacked_social_settings ss on ss.user_id=sp.author_id
    where sp.session_id=s.id::text and sp.author_id=s.user_id and sp.share_profit and ss.share_stats
    and public.stacked_social_can_view(me,s.user_id)
    and ((scope='everyone' and (not ss.is_private or s.user_id=me)) or (scope='friends' and (s.user_id=me or exists(select 1 from public.stacked_follows f where f.follower_id=me and f.followed_id=s.user_id and f.status='accepted')))))))
  group by s.user_id,p.username,p.display_name order by total_profit desc,s.user_id limit 100
 ) r;
 return result;
 end $$;

create function public.stacked_social_cleanup_session() returns trigger
 language plpgsql security definer set search_path='' as $$
 begin
 delete from public.stacked_social_posts where session_id=old.id::text and author_id=old.user_id;
 return old;
 end $$;
create trigger stacked_social_cleanup_session after delete on public.poker_sessions
 for each row execute function public.stacked_social_cleanup_session();

-- SECURITY DEFINER helpers must never be callable by clients.
revoke all on function public.stacked_social_blocked(uuid,uuid), public.stacked_social_can_view(uuid,uuid),
 public.stacked_social_person(uuid,uuid),public.stacked_social_can_post(uuid,uuid),
 public.stacked_social_post_json(uuid,uuid),public.stacked_social_notify(uuid,uuid,text,uuid),
 public.stacked_social_cleanup_session() from public,anon,authenticated;
revoke all on function public.stacked_social_read(text,jsonb),public.stacked_social_write(text,jsonb),public.stacked_rankings(text,text,text) from public,anon,authenticated;
grant execute on function public.stacked_social_read(text,jsonb),public.stacked_social_write(text,jsonb),public.stacked_rankings(text,text,text) to authenticated;
commit;
 then raise exception 'Username must be 3–24 letters, numbers, dots, dashes or underscores'; end if;
  insert into public.profiles(id,username,display_name,email)
  select me,handle,nullif(trim(args->>'display_name'),''),email from auth.users where id=me
  on conflict(id) do update set username=excluded.username,display_name=excluded.display_name;
  insert into public.stacked_social_settings(user_id,bio,avatar_url,is_private,share_stats)
  values(me,coalesce(args->>'bio',''),nullif(trim(args->>'avatar_url'),''),coalesce((args->>'is_private')::boolean,true),coalesce((args->>'share_stats')::boolean,false))
  on conflict(user_id) do update set bio=excluded.bio,avatar_url=excluded.avatar_url,is_private=excluded.is_private,share_stats=excluded.share_stats;
  return '{}'::jsonb;
 end if;
 if action='read_notifications' then
  update public.stacked_social_notifications set read_at=now() where recipient_id=me and read_at is null;
  return '{}'::jsonb;
 end if;
 if not exists(select 1 from public.stacked_social_settings where user_id=me) then raise exception 'Set up your social profile first'; end if;
 if action in ('follow','unfollow','accept','decline','remove_follower','block','unblock') then
  target:=(args->>'user_id')::uuid;
  if target is null or target=me then raise exception 'Invalid player'; end if;
  -- serialize relationship changes, including concurrent blocks and follow requests.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(least(me::text,target::text)||greatest(me::text,target::text),0));
  if action='block' then
   if not exists(select 1 from public.stacked_social_settings where user_id=target) then raise exception 'Player not available'; end if;
   insert into public.stacked_blocks values(me,target) on conflict do nothing;
   delete from public.stacked_follows where (follower_id=me and followed_id=target) or (follower_id=target and followed_id=me);
   delete from public.stacked_social_notifications where (recipient_id=me and actor_id=target) or (recipient_id=target and actor_id=me);
  elsif action='unblock' then delete from public.stacked_blocks where blocker_id=me and blocked_id=target;
  else
   if public.stacked_social_blocked(me,target) then raise exception 'Player not available'; end if;
   if action='follow' then
    select case when is_private then 'pending' else 'accepted' end into state from public.stacked_social_settings where user_id=target;
    if state is null then raise exception 'Player not available'; end if;
    insert into public.stacked_follows(follower_id,followed_id,status) values(me,target,state) on conflict do nothing;
    get diagnostics changed=row_count;
    if changed>0 then perform public.stacked_social_notify(target,me,case when state='pending' then 'request' else 'follow' end); end if;
   elsif action='unfollow' then delete from public.stacked_follows where follower_id=me and followed_id=target;
   elsif action='accept' then
    update public.stacked_follows set status='accepted' where follower_id=target and followed_id=me and status='pending';
    get diagnostics changed=row_count;
    if changed>0 then perform public.stacked_social_notify(target,me,'accepted'); end if;
   elsif action='decline' then delete from public.stacked_follows where follower_id=target and followed_id=me and status='pending';
   elsif action='remove_follower' then delete from public.stacked_follows where follower_id=target and followed_id=me;
   end if;
  end if;
 elsif action='publish' then
  if not exists(select 1 from public.poker_sessions where id::text=args->>'session_id' and user_id=me) then raise exception 'Session not available'; end if;
  insert into public.stacked_social_posts(author_id,session_id,caption,session_type,share_profit)
  values(me,args->>'session_id',coalesce(args->>'caption',''),coalesce(nullif(trim(args->>'session_type'),''),'Poker session'),coalesce((args->>'share_profit')::boolean,false))
  on conflict(author_id,session_id) do update set caption=excluded.caption,session_type=excluded.session_type,share_profit=excluded.share_profit;
 elsif action in ('delete','hide','report','like','unlike','comment','delete_comment') then
  post:=(args->>'post_id')::uuid;
  select author_id into owner_id from public.stacked_social_posts where id=post;
  if action='delete' then
   delete from public.stacked_social_posts where id=post and author_id=me;
  elsif action='delete_comment' then
   delete from public.stacked_social_comments where id=(args->>'comment_id')::uuid and post_id=post and (user_id=me or owner_id=me);
  else
   if not public.stacked_social_can_post(me,post) then raise exception 'Post not available'; end if;
   if action='hide' then insert into public.stacked_social_hidden values(me,post) on conflict do nothing;
   elsif action='report' then insert into public.stacked_social_reports(user_id,post_id,reason) values(me,post,args->>'reason') on conflict do nothing;
   elsif action='like' then
    insert into public.stacked_social_likes values(post,me) on conflict do nothing;
    get diagnostics changed=row_count;
    if changed>0 then perform public.stacked_social_notify(owner_id,me,'like',post); end if;
   elsif action='unlike' then delete from public.stacked_social_likes where post_id=post and user_id=me;
   elsif action='comment' then
    insert into public.stacked_social_comments(post_id,user_id,body) values(post,me,trim(args->>'body'));
    perform public.stacked_social_notify(owner_id,me,'comment',post);
   end if;
  end if;
 else raise exception 'Unknown social write';
 end if;
 return '{}'::jsonb;
 end $$;

-- Return aggregates only. Group membership is an existing sharing boundary;
-- Everyone and Friends use financial-opt-in shared posts only.
create function public.stacked_rankings(scope text, group_key text default null, period text default 'all') returns jsonb
 language plpgsql stable security definer set search_path='' as $$
 declare me uuid:=auth.uid(); since date; result jsonb;
 begin
 if me is null then raise exception 'Authentication required'; end if;
 since:=case period when 'week' then date_trunc('week',current_date)::date when 'month' then date_trunc('month',current_date)::date when 'year' then date_trunc('year',current_date)::date when 'all' then '-infinity'::date else null end;
 if since is null or scope not in ('everyone','friends','groups') then raise exception 'Invalid ranking filter'; end if;
 if scope='groups' and not exists(select 1 from public.group_members m where m.user_id=me and m.group_id::text=group_key) then raise exception 'Group membership required'; end if;
 select coalesce(jsonb_agg(to_jsonb(r) order by r.total_profit desc,r.user_id),'[]'::jsonb) into result from (
  select s.user_id,p.username,p.display_name,coalesce(sum(s.pnl),0) total_profit,count(*) sessions,coalesce(sum(s.hours),0) hours
  from public.poker_sessions s left join public.profiles p on p.id=s.user_id
  where s.date::date>=since and not public.stacked_social_blocked(me,s.user_id) and (
   (scope='groups' and s.group_id::text=group_key and exists(select 1 from public.group_members m where m.group_id::text=group_key and m.user_id=s.user_id))
   or (scope in ('everyone','friends') and exists(select 1 from public.stacked_social_posts sp join public.stacked_social_settings ss on ss.user_id=sp.author_id
    where sp.session_id=s.id::text and sp.author_id=s.user_id and sp.share_profit and ss.share_stats
    and public.stacked_social_can_view(me,s.user_id)
    and ((scope='everyone' and (not ss.is_private or s.user_id=me)) or (scope='friends' and (s.user_id=me or exists(select 1 from public.stacked_follows f where f.follower_id=me and f.followed_id=s.user_id and f.status='accepted')))))))
  group by s.user_id,p.username,p.display_name order by total_profit desc,s.user_id limit 100
 ) r;
 return result;
 end $$;

create function public.stacked_social_cleanup_session() returns trigger
 language plpgsql security definer set search_path='' as $$
 begin
 delete from public.stacked_social_posts where session_id=old.id::text and author_id=old.user_id;
 return old;
 end $$;
create trigger stacked_social_cleanup_session after delete on public.poker_sessions
 for each row execute function public.stacked_social_cleanup_session();

-- SECURITY DEFINER helpers must never be callable by clients.
revoke all on function public.stacked_social_blocked(uuid,uuid), public.stacked_social_can_view(uuid,uuid),
 public.stacked_social_person(uuid,uuid),public.stacked_social_can_post(uuid,uuid),
 public.stacked_social_post_json(uuid,uuid),public.stacked_social_notify(uuid,uuid,text,uuid),
 public.stacked_social_cleanup_session() from public,anon,authenticated;
revoke all on function public.stacked_social_read(text,jsonb),public.stacked_social_write(text,jsonb),public.stacked_rankings(text,text,text) from public,anon,authenticated;
grant execute on function public.stacked_social_read(text,jsonb),public.stacked_social_write(text,jsonb),public.stacked_rankings(text,text,text) to authenticated;
commit;
