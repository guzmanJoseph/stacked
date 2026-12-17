-- Requires UUID groups.id and text-compatible roles. Verify original FKs before rollout.
begin;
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
commit;
