"""Bundle the five pending migrations for a single Supabase SQL Editor transaction."""
from pathlib import Path

here = Path(__file__).resolve().parent
root = here.parent
preflight = (root / 'tests/preflight.sql').read_text()
checks = preflight[preflight.index('do $$'):preflight.index('end $$;') + 7]
parts = ["""-- STAGING ONLY. Requires the original schema and all four December 15 migrations.
-- Run the entire file once in Supabase SQL Editor. Do not combine with db push.
-- This changes group write permissions, signup, session validation and privacy policies.
begin;
set local lock_timeout = '5s';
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
end $$;""", checks]
files = sorted((root / 'migrations').glob('20261217*.sql'))
assert len(files) == 5
for path in files:
    body = path.read_text().splitlines()
    assert body.count('begin;') == body.count('commit;') == 1
    parts.append('-- ' + path.name + '\n' + '\n'.join(
        line for line in body if line not in ('begin;', 'commit;', "notify pgrst,'reload schema';")))
parts.append("""notify pgrst, 'reload schema';
commit;""")
parts.append((here / 'check.sql').read_text())
(here / 'staging.sql').write_text('\n\n'.join(parts))

# SQL Editor lacks psql meta-commands. Keep this file read-only even on main.
readiness = """begin read only;
set local statement_timeout = '15s';
""" + parts[0][parts[0].index('do $$'):] + '\n' + checks + """
do $$
begin
 if (select count(*) from pg_constraint where conrelid='public.stacked_social_notifications'::regclass
     and conname in ('stacked_social_notifications_check','stacked_social_notifications_kind_check'))<>2 then
  raise exception 'Unexpected notification constraints. Review compatibility.sql before staging.';
 end if;
end $$;
commit;
select 'Baseline checks passed. Test the migration in isolated staging.' as result;
"""
(here / 'readiness.sql').write_text(readiness)
