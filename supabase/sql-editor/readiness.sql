begin read only;
set local statement_timeout = '15s';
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
do $$
begin
 if (select count(*) from pg_constraint where conrelid='public.stacked_social_notifications'::regclass
     and conname in ('stacked_social_notifications_check','stacked_social_notifications_kind_check'))<>2 then
  raise exception 'Unexpected notification constraints. Review compatibility.sql before staging.';
 end if;
end $$;
commit;
select 'Baseline checks passed. Test the migration in isolated staging.' as result;
