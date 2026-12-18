SET statement_timeout = '30s';
SET temp_file_limit = '1GB';
\set VERBOSITY verbose
select (1e-200::numeric)::float8;
select (-1e-200::numeric*1e-200::numeric)::float8;
select (1e-320::numeric)::float8;
select 1e-320::float8 / 10::float8;
select 1e308::float8 * 10;
select 0.0::float8/0.0::float8;
select 1.0::float8/0.0::float8;
select (-0.0::float8) * 0.0::float8;
