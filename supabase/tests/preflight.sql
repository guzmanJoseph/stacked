-- Read-only. Run against an isolated replica AFTER the 20261215 migrations.
\set ON_ERROR_STOP on
begin read only;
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
select tablename,policyname,roles,cmd,qual,with_check from pg_policies
 where schemaname in ('storage','public') order by tablename,policyname;
select table_name,grantee,privilege_type from information_schema.role_table_grants
 where table_schema='public' and grantee in ('anon','authenticated','PUBLIC');
select p.oid::regprocedure,p.prosecdef,p.proacl from pg_proc p join pg_namespace n on p.pronamespace=n.oid
 where n.nspname='public' and p.prosecdef;
select conrelid::regclass,conname,pg_get_constraintdef(oid) from pg_constraint
 where conrelid in ('public.group_members'::regclass,'public.stacked_social_notifications'::regclass);
select tgrelid::regclass,tgname,pg_get_triggerdef(oid) from pg_trigger where not tgisinternal and
 tgrelid in ('auth.users'::regclass,'public.groups'::regclass,'public.poker_sessions'::regclass);
rollback;
