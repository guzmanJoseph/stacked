-- Metadata only. No customer rows or account information.
select signature, p.oid is not null as installed,
       pg_get_function_arguments(p.oid) as parameters,
       has_function_privilege('authenticated',p.oid,'execute') as callable
from (values
 ('public.stacked_social_read(text,jsonb)'),
 ('public.stacked_save_post(jsonb)'),
 ('public.stacked_ranking_preferences(boolean)'),
 ('public.stacked_privacy(jsonb)'),
 ('public.stacked_community(text,jsonb)'),
 ('public.stacked_club(text,jsonb)'),
 ('public.stacked_standings(text,text,text,text)'),
 ('public.stacked_inbox()')
) as expected(signature)
left join pg_proc p on p.oid=to_regprocedure(signature);
