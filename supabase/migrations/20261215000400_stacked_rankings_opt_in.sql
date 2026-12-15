begin;
alter table public.stacked_social_settings
 add column if not exists leaderboard_opt_in boolean not null default false;

-- Ranking consent is separate from previously shared-post statistics.
create or replace function public.stacked_ranking_preferences(enabled boolean default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid(); result jsonb;
begin
 if me is null then raise exception 'Authentication required'; end if;
 if enabled is not null then
  update public.stacked_social_settings set leaderboard_opt_in=enabled where user_id=me;
  if not found then raise exception 'Create your social profile first'; end if;
 end if;
 select jsonb_build_object('has_profile',true,'enabled',s.leaderboard_opt_in,'is_private',s.is_private)
 into result from public.stacked_social_settings s where s.user_id=me;
 return coalesce(result,jsonb_build_object('has_profile',false,'enabled',false,'is_private',true));
end $$;

create or replace function public.stacked_rankings(
 scope text, group_key text default null, period text default 'all'
) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=auth.uid(); since date; result jsonb;
begin
 if me is null then raise exception 'Authentication required'; end if;
 since:=case period
  when 'week' then date_trunc('week',timezone('America/New_York',now()))::date
  when 'month' then date_trunc('month',timezone('America/New_York',now()))::date
  when 'year' then date_trunc('year',timezone('America/New_York',now()))::date
  when 'all' then '-infinity'::date else null end;
 if since is null or scope is null or scope not in ('everyone','friends','groups') then
  raise exception 'Invalid ranking filter';
 end if;
 if scope='groups' and not exists(
  select 1 from public.group_members m where m.user_id=me and m.group_id::text=group_key
 ) then raise exception 'Group membership required'; end if;

 with totals as (
  select s.user_id,p.username,p.display_name,ss.avatar_url,
   coalesce(sum(s.pnl),0) total_profit,count(*) sessions,
   coalesce(sum(s.hours),0) hours,
   (scope='groups' or (
    coalesce(ss.leaderboard_opt_in,false) and
    ((scope='everyone' and not ss.is_private) or
     (scope='friends' and public.stacked_social_can_view(me,s.user_id) and
      (s.user_id=me or exists(select 1 from public.stacked_follows f
        where f.follower_id=me and f.followed_id=s.user_id and f.status='accepted'))))
   )) is_ranked
  from public.poker_sessions s
  left join public.profiles p on p.id=s.user_id
  left join public.stacked_social_settings ss on ss.user_id=s.user_id
  where s.date::date>=since and not public.stacked_social_blocked(me,s.user_id)
   and (
    (scope='groups' and s.group_id::text=group_key and exists(
      select 1 from public.group_members m where m.group_id::text=group_key and m.user_id=s.user_id))
    or (scope in ('everyone','friends') and (
      s.user_id=me or (coalesce(ss.leaderboard_opt_in,false) and (
       (scope='everyone' and not ss.is_private) or
       (scope='friends' and public.stacked_social_can_view(me,s.user_id) and exists(
        select 1 from public.stacked_follows f where f.follower_id=me and f.followed_id=s.user_id and f.status='accepted'))
      ))
    ))
   )
  group by s.user_id,p.username,p.display_name,ss.user_id,ss.avatar_url,ss.is_private,ss.leaderboard_opt_in
 ), ranked as (
  select t.*,case when t.is_ranked then row_number() over(order by t.is_ranked desc,t.total_profit desc,t.user_id) end rank
  from totals t
 )
 select coalesce(jsonb_agg(to_jsonb(r) order by r.rank nulls last,r.user_id),'[]'::jsonb)
 into result from ranked r where r.rank<=100 or r.user_id=me;
 return result;
end $$;

revoke all on function public.stacked_ranking_preferences(boolean) from public,anon,authenticated;
revoke all on function public.stacked_rankings(text,text,text) from public,anon,authenticated;
grant execute on function public.stacked_ranking_preferences(boolean) to authenticated;
grant execute on function public.stacked_rankings(text,text,text) to authenticated;
commit;
notify pgrst, 'reload schema';
