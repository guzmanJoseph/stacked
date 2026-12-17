begin;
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
commit;
notify pgrst,'reload schema';
