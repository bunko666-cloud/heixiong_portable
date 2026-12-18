SET statement_timeout = '60s';
SET temp_file_limit = '1GB';
\pset footer off
WITH r AS (SELECT p.proname, pg_get_function_arguments(p.oid) args, pg_get_function_result(p.oid) res, p.provolatile v, p.proisstrict st, p.proparallel par
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname LIKE 'heixiong%'),
p AS (SELECT p.proname, pg_get_function_arguments(p.oid) args, pg_get_function_result(p.oid) res, p.provolatile v, p.proisstrict st, p.proparallel par, l.lanname lang
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace JOIN pg_language l ON l.oid=p.prolang WHERE n.nspname='heixiong_portable' AND p.proname LIKE 'heixiong%' AND p.proname NOT LIKE 'heixiong_portable_%')
SELECT coalesce(r.proname,p.proname) AS name, coalesce(r.args,p.args) AS args, r.res = p.res AS same_result, r.v=p.v AND r.st=p.st AND r.par=p.par AS same_attrs, p.lang
FROM r FULL JOIN p ON r.proname=p.proname AND r.args=p.args
ORDER BY 1,2;
