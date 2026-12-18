SET statement_timeout = '30s';
SET temp_file_limit = '1GB';
\set VERBOSITY verbose
DO $$ BEGIN PERFORM sqrt('-1'::float8); EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'sqrt(-1): % %', SQLSTATE, SQLERRM; END $$;
DO $$ BEGIN PERFORM ln(0::float8); EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'ln0: % %', SQLSTATE, SQLERRM; END $$;
DO $$ BEGIN PERFORM ln('-1'::float8); EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'ln-1: % %', SQLSTATE, SQLERRM; END $$;
DO $$ BEGIN PERFORM exp(1000::float8); EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'exp1000: % %', SQLSTATE, SQLERRM; END $$;
DO $$ BEGIN PERFORM exp('-800'::float8); EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'exp-800: % %', SQLSTATE, SQLERRM; END $$;
DO $$ BEGIN PERFORM 1e-320::float8 * 1e-10::float8; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'subnormal underflow: % %', SQLSTATE, SQLERRM; END $$;
DO $$ BEGIN PERFORM (-1e-320::float8) * 1e-10::float8; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'neg subnormal underflow: % %', SQLSTATE, SQLERRM; END $$;
DO $$ BEGIN PERFORM 1e-200::float8 * 1e-200::float8; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'small mul: % %', SQLSTATE, SQLERRM; END $$;
DO $$ BEGIN PERFORM (-1e-200::float8) * 1e-200::float8; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'neg small mul: % %', SQLSTATE, SQLERRM; END $$;
DO $$ BEGIN PERFORM 'NaN'::float8 * 0::float8; RAISE NOTICE 'nan*0 ok'; END $$;
DO $$ BEGIN PERFORM abs('-Infinity'::float8); RAISE NOTICE 'abs inf ok'; END $$;
DO $$ BEGIN PERFORM '-Infinity'::float8 < 0; RAISE NOTICE 'cmp inf ok'; END $$;
select sqrt('Infinity'::float8), ln('Infinity'::float8), exp('-745'::float8), (-0.0::float8) < 0.0::float8;
