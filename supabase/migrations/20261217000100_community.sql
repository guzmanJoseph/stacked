begin;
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
commit;
