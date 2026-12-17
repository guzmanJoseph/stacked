begin;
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
commit;
notify pgrst,'reload schema';
