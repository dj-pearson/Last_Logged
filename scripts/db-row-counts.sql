-- One "table|rows" line per table that holds user data. Used by db-backup.sh
-- and db-restore-drill.sh to compare a restore with its source.
select format('select %L || ''|'' || count(*) from %I.%I;',
              schemaname || '.' || tablename, schemaname, tablename)
from pg_tables
where schemaname = 'public' or (schemaname = 'auth' and tablename in ('users', 'identities'))
order by schemaname, tablename
\gexec
