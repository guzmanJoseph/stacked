-- Production diagnostic. Only database metadata is returned.
select table_name as object_name,
       string_agg(column_name || ' ' || udt_name ||
         case when is_generated = 'ALWAYS' then ' generated' else '' end,
         ', ' order by ordinal_position) as details
from information_schema.columns
where table_schema = 'public'
  and table_name in ('groups','group_members','poker_sessions','profiles',
    'stacked_social_settings','stacked_social_notifications',
    'stacked_pairs','stacked_links','stacked_snapshots','stacked_devices')
group by table_name
union all
select 'constraints: ' || c.relname,
       string_agg(k.conname || ' ' || pg_get_constraintdef(k.oid), ', ' order by k.conname)
from pg_constraint k join pg_class c on c.oid=k.conrelid
where c.relnamespace='public'::regnamespace
  and c.relname in ('group_members','stacked_social_notifications')
  and k.contype in ('c','u','p')
group by c.relname
order by 1;
