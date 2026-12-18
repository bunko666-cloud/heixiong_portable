SET statement_timeout = '60s';
SET temp_file_limit = '1GB';
\set VERBOSITY verbose
select heixiong_corr(ARRAY['NaN',2,3]::float8[], ARRAY[1,2]::float8[]);
select heixiong_corr(ARRAY['NaN',2,3]::numeric[], ARRAY[1,2]::numeric[]);
select heixiong_corr(ARRAY[1,2,3]::numeric[], ARRAY['NaN',2]::numeric[]);
select heixiong_ols(ARRAY['NaN',2,3]::float8[], ARRAY[1,2]::float8[]);
select heixiong_mann_whitney(ARRAY['NaN',2,3]::float8[], ARRAY[1,2]::float8[]);
select heixiong_zscore(ARRAY[]::float8[]);
select heixiong_corr(NULL::float8[], ARRAY[1,2]::float8[]) is null as null_in;
select array_length(ARRAY[]::float8[], 1) is null as empty_len_null;
