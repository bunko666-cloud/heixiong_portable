SET statement_timeout = '60s';
SET temp_file_limit = '1GB';
\set VERBOSITY verbose
select heixiong_dot(ARRAY[[1,2],[3,4]]::float8[], ARRAY[1,1,1,1]::float8[]);
select heixiong_corr(ARRAY[1,2,3]::float8[], '[0:1]={1,2}'::float8[]);
select heixiong_zscore(ARRAY[1e308, -1e308, 1e308]::float8[]);
select heixiong_covar_samp(ARRAY[1e200, 2e200, 3e200]::float8[], ARRAY[1e200, 2e200, 3e200]::float8[]);
select heixiong_welch_t(ARRAY[1e200,2e200]::float8[], ARRAY[1,2,3]::float8[]);
select heixiong_kendall(ARRAY[1,2,2,3]::float8[], ARRAY[1,3,2,4]::float8[]), heixiong_spearman(ARRAY[1,2,2,3]::float8[], ARRAY[1,3,2,4]::float8[]);
select * from heixiong_outliers_iqr('{1,2,3,4,5,100}'::float8[], 'NaN');
select * from heixiong_outliers_mad('{1,2,3,4,5,100}'::float8[], 'Infinity');
select heixiong_ols_predict('{1,2,3}'::float8[], '{1,2,3}'::float8[], 'Infinity');
select heixiong_dot(ARRAY[1,2]::numeric[], ARRAY[1e308,1e308]::numeric[]);
