-- heixiong_portable 0.1.0 plain psql installer (no extension directory access needed; no superuser needed if you may CREATE in the database)
-- Usage: psql -X -d YOURDB -f install_plain.sql
-- Creates schema "heixiong_portable" and creates the functions there directly (not registered as an extension).
-- Then use: SET search_path = heixiong_portable, public;   or schema-qualify: heixiong_portable.heixiong_corr(...)
-- To use another schema name, replace the identifier heixiong_portable below (schema name only) before running.
\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA IF NOT EXISTS heixiong_portable;
SET LOCAL search_path = heixiong_portable, pg_catalog;
-- heixiong_portable 0.1.0: pure SQL/PL/pgSQL portable edition of heixiong (台灣黑熊) 0.1.0
-- Same function names, signatures and semantics as the Rust/pgrx heixiong extension.
-- Runs on stock PostgreSQL (LANGUAGE sql / plpgsql only), installable via CREATE EXTENSION or pg_tle.


-- ===== internal helpers (prefix heixiong_portable_) =====
-- PostgreSQL greatest/least ignore NaN, Rust clamp propagates NaN
CREATE FUNCTION heixiong_portable.heixiong_portable_clamp(x float8) RETURNS float8 LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT CASE WHEN x = 'NaN'::float8 THEN 'NaN'::float8 ELSE x END
$f$;


-- ===== IEEE-754 helpers: PostgreSQL float8 raises on overflow / underflow / division by zero; Rust f64 does not =====
CREATE FUNCTION heixiong_portable.heixiong_portable_n2f(v numeric) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
BEGIN
  BEGIN
    RETURN v::float8;
  EXCEPTION WHEN numeric_value_out_of_range THEN
    IF abs(v) > 1.0e308 THEN
      RETURN CASE WHEN v > 0 THEN 'Infinity'::float8 ELSE '-Infinity'::float8 END;
    END IF;
    RETURN CASE WHEN v < 0 THEN '-0'::float8 ELSE '0'::float8 END;
  END;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_isinf(x float8) RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT x = 'Infinity'::float8 OR x = '-Infinity'::float8
$f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_neg(x float8) RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT x < 0 OR (x = 0 AND x::text = '-0')
$f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_mul(a float8, b float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
DECLARE neg bool;
BEGIN
  IF a = 'NaN'::float8 OR b = 'NaN'::float8 THEN RETURN 'NaN'::float8; END IF;
  neg := heixiong_portable.heixiong_portable_neg(a) <> heixiong_portable.heixiong_portable_neg(b);
  IF heixiong_portable.heixiong_portable_isinf(a) OR heixiong_portable.heixiong_portable_isinf(b) THEN
    IF a = 0 OR b = 0 THEN RETURN 'NaN'::float8; END IF;
    RETURN CASE WHEN neg THEN '-Infinity'::float8 ELSE 'Infinity'::float8 END;
  END IF;
  BEGIN
    RETURN a * b;
  EXCEPTION WHEN numeric_value_out_of_range THEN
    RETURN heixiong_portable.heixiong_portable_n2f(a::numeric * b::numeric);
  END;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_div(a float8, b float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
DECLARE neg bool;
BEGIN
  IF a = 'NaN'::float8 OR b = 'NaN'::float8 THEN RETURN 'NaN'::float8; END IF;
  neg := heixiong_portable.heixiong_portable_neg(a) <> heixiong_portable.heixiong_portable_neg(b);
  IF heixiong_portable.heixiong_portable_isinf(a) THEN
    IF heixiong_portable.heixiong_portable_isinf(b) THEN RETURN 'NaN'::float8; END IF;
    RETURN CASE WHEN neg THEN '-Infinity'::float8 ELSE 'Infinity'::float8 END;
  END IF;
  IF heixiong_portable.heixiong_portable_isinf(b) THEN
    RETURN CASE WHEN neg THEN '-0'::float8 ELSE '0'::float8 END;
  END IF;
  IF b = 0 THEN
    IF a = 0 THEN RETURN 'NaN'::float8; END IF;
    RETURN CASE WHEN neg THEN '-Infinity'::float8 ELSE 'Infinity'::float8 END;
  END IF;
  BEGIN
    RETURN a / b;
  EXCEPTION WHEN numeric_value_out_of_range OR division_by_zero THEN
    RETURN heixiong_portable.heixiong_portable_n2f(a::numeric / b::numeric);
  END;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_add(a float8, b float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
BEGIN
  IF a = 'NaN'::float8 OR b = 'NaN'::float8 THEN RETURN 'NaN'::float8; END IF;
  IF heixiong_portable.heixiong_portable_isinf(a) OR heixiong_portable.heixiong_portable_isinf(b) THEN
    IF heixiong_portable.heixiong_portable_isinf(a) AND heixiong_portable.heixiong_portable_isinf(b) AND a <> b THEN RETURN 'NaN'::float8; END IF;
    IF heixiong_portable.heixiong_portable_isinf(a) THEN RETURN a; END IF;
    RETURN b;
  END IF;
  BEGIN
    RETURN a + b;
  EXCEPTION WHEN numeric_value_out_of_range THEN
    RETURN heixiong_portable.heixiong_portable_n2f(a::numeric + b::numeric);
  END;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_sub(a float8, b float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
BEGIN
  IF a = 'NaN'::float8 OR b = 'NaN'::float8 THEN RETURN 'NaN'::float8; END IF;
  IF heixiong_portable.heixiong_portable_isinf(a) OR heixiong_portable.heixiong_portable_isinf(b) THEN
    IF heixiong_portable.heixiong_portable_isinf(a) AND heixiong_portable.heixiong_portable_isinf(b) AND a = b THEN RETURN 'NaN'::float8; END IF;
    IF heixiong_portable.heixiong_portable_isinf(a) THEN RETURN a; END IF;
    RETURN -b;
  END IF;
  BEGIN
    RETURN a - b;
  EXCEPTION WHEN numeric_value_out_of_range THEN
    RETURN heixiong_portable.heixiong_portable_n2f(a::numeric - b::numeric);
  END;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_sqrt(x float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
BEGIN
  IF x = 'NaN'::float8 THEN RETURN 'NaN'::float8; END IF;
  IF x < 0 THEN RETURN 'NaN'::float8; END IF;
  RETURN sqrt(x);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_ln(x float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
BEGIN
  IF x = 'NaN'::float8 THEN RETURN 'NaN'::float8; END IF;
  IF x < 0 THEN RETURN 'NaN'::float8; END IF;
  IF x = 0 THEN RETURN '-Infinity'::float8; END IF;
  RETURN ln(x);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_exp(x float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
BEGIN
  IF x = 'NaN'::float8 THEN RETURN 'NaN'::float8; END IF;
  BEGIN
    RETURN exp(x);
  EXCEPTION WHEN numeric_value_out_of_range THEN
    IF x > 0 THEN RETURN 'Infinity'::float8; END IF;
    RETURN 0::float8;
  END;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_isfin(x float8) RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT x IS NOT NULL AND x <> 'NaN'::float8 AND x <> 'Infinity'::float8 AND x <> '-Infinity'::float8
$f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_err_nonfinite() RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'heixiong does not accept NaN or Infinity values in array statistics', DETAIL = 'Filter out NaN/Infinity values before calling heixiong_* functions.'; END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_err_nonfinite_num() RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'heixiong does not accept NaN or Infinity values in numeric[] statistics', DETAIL = 'Filter out NaN/Infinity values before calling heixiong_* functions.'; END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_err_len(fn text, nx int, ny int) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = format('%s: input arrays must have the same length (%s vs %s)', fn, nx, ny); END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_err_k() RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'heixiong_outliers_iqr: multiplier k must be >= 0'; END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_err_thr() RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'heixiong_outliers_mad: threshold must be > 0'; END $f$;

-- float8: reject NaN/+-Infinity in any non-NULL element; keep NULLs and positions
CREATE FUNCTION heixiong_portable.heixiong_portable_chk_f64(arr float8[]) RETURNS float8[] LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  IF EXISTS (SELECT 1 FROM unnest(arr) x WHERE x = 'NaN'::float8 OR x = 'Infinity'::float8 OR x = '-Infinity'::float8) THEN
    PERFORM heixiong_portable.heixiong_portable_err_nonfinite();
  END IF;
  RETURN arr;
END $f$;
-- scalar float8 (x_new, k, threshold)
CREATE FUNCTION heixiong_portable.heixiong_portable_chk_scalar(v float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  IF v = 'NaN'::float8 OR v = 'Infinity'::float8 OR v = '-Infinity'::float8 THEN PERFORM heixiong_portable.heixiong_portable_err_nonfinite(); END IF;
  RETURN v;
END $f$;
-- numeric[]: reject numeric NaN/+-Infinity first (as the Rust numeric reader does), then cast to float8 (may raise 22003)
CREATE FUNCTION heixiong_portable.heixiong_portable_num_to_f64(arr numeric[]) RETURNS float8[] LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  IF EXISTS (SELECT 1 FROM unnest(arr) x WHERE x = 'NaN'::numeric OR x = 'Infinity'::numeric OR x = '-Infinity'::numeric) THEN
    PERFORM heixiong_portable.heixiong_portable_err_nonfinite_num();
  END IF;
  RETURN arr::float8[];
END $f$;

-- paired arrays -> rows (o, x, y) of positions where both are non-NULL. Inputs are already checked.
CREATE FUNCTION heixiong_portable.heixiong_portable_pairs(a float8[], b float8[]) RETURNS TABLE(o bigint, x float8, y float8) LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $f$
  SELECT p.o, p.x, p.y
  FROM (SELECT u.o, u.x, v.y FROM unnest(a) WITH ORDINALITY u(x, o) JOIN unnest(b) WITH ORDINALITY v(y, o) USING (o)) p
  WHERE p.x IS NOT NULL AND p.y IS NOT NULL
$f$;
-- length check for float8 inputs (done before the finite check, as in Rust)
CREATE FUNCTION heixiong_portable.heixiong_portable_chk_len(fn text, a anyarray, b anyarray) RETURNS bool LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  IF cardinality(a) <> cardinality(b) THEN PERFORM heixiong_portable.heixiong_portable_err_len(fn, cardinality(a), cardinality(b)); END IF;
  RETURN true;
END $f$;

-- prepared pairs as two parallel arrays
CREATE FUNCTION heixiong_portable.heixiong_portable_prep_f64(fn text, a float8[], b float8[], OUT px float8[], OUT py float8[]) LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  PERFORM heixiong_portable.heixiong_portable_chk_len(fn, a, b);
  PERFORM heixiong_portable.heixiong_portable_chk_f64(a);
  PERFORM heixiong_portable.heixiong_portable_chk_f64(b);
  SELECT coalesce(array_agg(x ORDER BY o), '{}'::float8[]), coalesce(array_agg(y ORDER BY o), '{}'::float8[]) INTO px, py FROM heixiong_portable.heixiong_portable_pairs(a, b);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_prep_num(fn text, a numeric[], b numeric[], OUT px float8[], OUT py float8[]) LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE fa float8[]; fb float8[];
BEGIN
  fa := heixiong_portable.heixiong_portable_num_to_f64(a);
  fb := heixiong_portable.heixiong_portable_num_to_f64(b);
  PERFORM heixiong_portable.heixiong_portable_chk_len(fn, a, b);
  SELECT coalesce(array_agg(x ORDER BY o), '{}'::float8[]), coalesce(array_agg(y ORDER BY o), '{}'::float8[]) INTO px, py FROM heixiong_portable.heixiong_portable_pairs(fa, fb);
END $f$;
-- single arrays: non-NULL finite values (order preserved)
CREATE FUNCTION heixiong_portable.heixiong_portable_vals_f64(a float8[]) RETURNS float8[] LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $f$
  SELECT coalesce(array_agg(x ORDER BY o), '{}'::float8[]) FROM unnest(heixiong_portable.heixiong_portable_chk_f64(a)) WITH ORDINALITY u(x, o) WHERE x IS NOT NULL
$f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_vals_num(a numeric[]) RETURNS float8[] LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $f$
  SELECT coalesce(array_agg(x ORDER BY o), '{}'::float8[]) FROM unnest(heixiong_portable.heixiong_portable_num_to_f64(a)) WITH ORDINALITY u(x, o) WHERE x IS NOT NULL
$f$;
-- single arrays keeping NULL positions (for zscore / outliers)
CREATE FUNCTION heixiong_portable.heixiong_portable_opt_num(a numeric[]) RETURNS float8[] LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $f$ SELECT heixiong_portable.heixiong_portable_num_to_f64(a) $f$;

-- centered sums: returns n, mean x, mean y, sxx, syy, sxy
CREATE FUNCTION heixiong_portable.heixiong_portable_moments(px float8[], py float8[], OUT n int, OUT mx float8, OUT my float8, OUT sxx float8, OUT syy float8, OUT sxy float8)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE i int;
BEGIN
  n := coalesce(cardinality(px), 0);
  IF n = 0 THEN RETURN; END IF;
  mx := 0; my := 0;
  FOR i IN 1..n LOOP mx := heixiong_portable.heixiong_portable_add(mx, px[i]); my := heixiong_portable.heixiong_portable_add(my, py[i]); END LOOP;
  mx := heixiong_portable.heixiong_portable_div(mx, n::float8); my := heixiong_portable.heixiong_portable_div(my, n::float8);
  sxx := 0; syy := 0; sxy := 0;
  FOR i IN 1..n LOOP
    sxx := heixiong_portable.heixiong_portable_add(sxx, heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_sub(px[i], mx), heixiong_portable.heixiong_portable_sub(px[i], mx)));
    syy := heixiong_portable.heixiong_portable_add(syy, heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_sub(py[i], my), heixiong_portable.heixiong_portable_sub(py[i], my)));
    sxy := heixiong_portable.heixiong_portable_add(sxy, heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_sub(px[i], mx), heixiong_portable.heixiong_portable_sub(py[i], my)));
  END LOOP;
END $f$;

CREATE FUNCTION heixiong_portable.heixiong_portable_covar_samp_core(px float8[], py float8[]) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE m record; s float8 := 0; i int;
BEGIN
  m := heixiong_portable.heixiong_portable_moments(px, py);
  IF m.n < 2 THEN RETURN NULL; END IF;
  FOR i IN 1..m.n LOOP
    s := heixiong_portable.heixiong_portable_add(s, heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_sub(px[i], m.mx), heixiong_portable.heixiong_portable_sub(py[i], m.my)));
  END LOOP;
  RETURN heixiong_portable.heixiong_portable_div(s, (m.n - 1)::float8);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_covar_pop_core(px float8[], py float8[]) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE m record; s float8 := 0; i int;
BEGIN
  m := heixiong_portable.heixiong_portable_moments(px, py);
  IF m.n < 1 THEN RETURN NULL; END IF;
  FOR i IN 1..m.n LOOP
    s := heixiong_portable.heixiong_portable_add(s, heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_sub(px[i], m.mx), heixiong_portable.heixiong_portable_sub(py[i], m.my)));
  END LOOP;
  RETURN heixiong_portable.heixiong_portable_div(s, m.n::float8);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_corr_core(px float8[], py float8[]) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE m record; d float8;
BEGIN
  m := heixiong_portable.heixiong_portable_moments(px, py);
  IF m.n < 2 THEN RETURN NULL; END IF;
  d := heixiong_portable.heixiong_portable_sqrt(heixiong_portable.heixiong_portable_mul(m.sxx, m.syy));
  IF d = 0 OR NOT heixiong_portable.heixiong_portable_isfin(d) THEN RETURN NULL; END IF;
  RETURN CASE WHEN (heixiong_portable.heixiong_portable_div(m.sxy, d)) = 'NaN'::float8 THEN 'NaN'::float8 ELSE greatest(-1.0, least(1.0, heixiong_portable.heixiong_portable_div(m.sxy, d))) END;
END $f$;
-- average ranks (1-based), ties get the average rank; -0 and 0 tie
CREATE FUNCTION heixiong_portable.heixiong_portable_ranks(v float8[]) RETURNS float8[] LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $f$
  SELECT coalesce(array_agg(r ORDER BY o), '{}'::float8[])
  FROM (SELECT o, avg(rn) OVER (PARTITION BY x) AS r
        FROM (SELECT o, x, row_number() OVER (ORDER BY x) AS rn FROM unnest(v) WITH ORDINALITY u(x, o)) t) s
$f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_spearman_core(px float8[], py float8[]) RETURNS float8 LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $f$
  SELECT heixiong_portable.heixiong_portable_corr_core(heixiong_portable.heixiong_portable_ranks(px), heixiong_portable.heixiong_portable_ranks(py))
$f$;
-- Kendall tau-b by pair counting (exact tie handling)
CREATE FUNCTION heixiong_portable.heixiong_portable_kendall_core(px float8[], py float8[]) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE
  n int := coalesce(cardinality(px), 0);
  n0 numeric; n1 bigint; n2 bigint; n3 bigint; dsc bigint;
  da float8; db float8; d float8; num float8;
BEGIN
  IF n < 2 THEN RETURN NULL; END IF;
  n0 := n::numeric * (n - 1) / 2;
  WITH pr AS (
    SELECT a.x AS xi, a.y AS yi, b.x AS xj, b.y AS yj
    FROM unnest(px, py) WITH ORDINALITY a(x, y, i)
    JOIN unnest(px, py) WITH ORDINALITY b(x, y, j) ON a.i < b.j
  )
  SELECT count(*) FILTER (WHERE xi = xj),
         count(*) FILTER (WHERE yi = yj),
         count(*) FILTER (WHERE xi = xj AND yi = yj),
         count(*) FILTER (WHERE (xi < xj AND yi > yj) OR (xi > xj AND yi < yj))
    INTO n1, n2, n3, dsc
  FROM pr;
  da := (n0 - n1)::float8;
  db := (n0 - n2)::float8;
  d := heixiong_portable.heixiong_portable_sqrt(heixiong_portable.heixiong_portable_mul(da, db));
  IF d = 0 OR NOT heixiong_portable.heixiong_portable_isfin(d) THEN RETURN NULL; END IF;
  num := (n0 - n1 - n2 + n3 - 2 * dsc)::float8;
  RETURN CASE WHEN (heixiong_portable.heixiong_portable_div(num, d)) = 'NaN'::float8 THEN 'NaN'::float8 ELSE greatest(-1.0, least(1.0, heixiong_portable.heixiong_portable_div(num, d))) END;
END $f$;

-- OLS core: y = intercept + slope * x. Returns the result row.
CREATE FUNCTION heixiong_portable.heixiong_portable_ols_core(py float8[], px float8[], OUT n bigint, OUT slope float8, OUT intercept float8, OUT r float8, OUT r2 float8, OUT std_err_slope float8, OUT residual_stddev float8)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE m record; rss float8 := 0; s2 float8; i int; rv float8;
BEGIN
  m := heixiong_portable.heixiong_portable_moments(px, py);
  n := m.n;
  slope := NULL; intercept := NULL; r := NULL; r2 := NULL; std_err_slope := NULL; residual_stddev := NULL;
  IF m.n < 2 OR m.sxx = 0 THEN RETURN; END IF;
  slope := heixiong_portable.heixiong_portable_div(m.sxy, m.sxx);
  intercept := heixiong_portable.heixiong_portable_sub(m.my, heixiong_portable.heixiong_portable_mul(slope, m.mx));
  IF m.syy <> 0 THEN
    rv := CASE WHEN (heixiong_portable.heixiong_portable_div(m.sxy, heixiong_portable.heixiong_portable_sqrt(heixiong_portable.heixiong_portable_mul(m.sxx, m.syy)))) = 'NaN'::float8 THEN 'NaN'::float8 ELSE greatest(-1.0, least(1.0, heixiong_portable.heixiong_portable_div(m.sxy, heixiong_portable.heixiong_portable_sqrt(heixiong_portable.heixiong_portable_mul(m.sxx, m.syy))))) END;
    r := rv; r2 := heixiong_portable.heixiong_portable_mul(rv, rv);
  END IF;
  IF m.n > 2 THEN
    FOR i IN 1..m.n LOOP
      rss := heixiong_portable.heixiong_portable_add(rss, heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_sub(py[i], heixiong_portable.heixiong_portable_add(intercept, heixiong_portable.heixiong_portable_mul(slope, px[i]))), heixiong_portable.heixiong_portable_sub(py[i], heixiong_portable.heixiong_portable_add(intercept, heixiong_portable.heixiong_portable_mul(slope, px[i])))));
    END LOOP;
    s2 := heixiong_portable.heixiong_portable_div(rss, (m.n - 2)::float8);
    std_err_slope := heixiong_portable.heixiong_portable_sqrt(heixiong_portable.heixiong_portable_div(s2, m.sxx));
    residual_stddev := heixiong_portable.heixiong_portable_sqrt(s2);
  END IF;
END $f$;

CREATE FUNCTION heixiong_portable.heixiong_portable_dot_core(px float8[], py float8[]) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE s float8 := 0; i int; n int := coalesce(cardinality(px), 0);
BEGIN
  IF n = 0 THEN RETURN NULL; END IF;
  FOR i IN 1..n LOOP s := heixiong_portable.heixiong_portable_add(s, heixiong_portable.heixiong_portable_mul(px[i], py[i])); END LOOP;
  RETURN s;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_l2_core(px float8[], py float8[]) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE s float8 := 0; i int; n int := coalesce(cardinality(px), 0);
BEGIN
  IF n = 0 THEN RETURN NULL; END IF;
  FOR i IN 1..n LOOP s := heixiong_portable.heixiong_portable_add(s, heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_sub(px[i], py[i]), heixiong_portable.heixiong_portable_sub(px[i], py[i]))); END LOOP;
  RETURN heixiong_portable.heixiong_portable_sqrt(s);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_l1_core(px float8[], py float8[]) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE s float8 := 0; i int; n int := coalesce(cardinality(px), 0);
BEGIN
  IF n = 0 THEN RETURN NULL; END IF;
  FOR i IN 1..n LOOP s := heixiong_portable.heixiong_portable_add(s, abs(heixiong_portable.heixiong_portable_sub(px[i], py[i]))); END LOOP;
  RETURN s;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_cosine_core(px float8[], py float8[]) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE dt float8 := 0; nx float8 := 0; ny float8 := 0; i int; n int := coalesce(cardinality(px), 0); d float8;
BEGIN
  IF n = 0 THEN RETURN NULL; END IF;
  FOR i IN 1..n LOOP
    dt := heixiong_portable.heixiong_portable_add(dt, heixiong_portable.heixiong_portable_mul(px[i], py[i]));
    nx := heixiong_portable.heixiong_portable_add(nx, heixiong_portable.heixiong_portable_mul(px[i], px[i]));
    ny := heixiong_portable.heixiong_portable_add(ny, heixiong_portable.heixiong_portable_mul(py[i], py[i]));
  END LOOP;
  d := heixiong_portable.heixiong_portable_sqrt(heixiong_portable.heixiong_portable_mul(nx, ny));
  IF d = 0 OR NOT heixiong_portable.heixiong_portable_isfin(d) THEN RETURN NULL; END IF;
  RETURN CASE WHEN (heixiong_portable.heixiong_portable_div(dt, d)) = 'NaN'::float8 THEN 'NaN'::float8 ELSE greatest(-1.0, least(1.0, heixiong_portable.heixiong_portable_div(dt, d))) END;
END $f$;

-- generated by gen_heixiong_portable.py (helper fragment included below)
CREATE FUNCTION heixiong_portable.heixiong_portable_ln_gamma(z float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
DECLARE
  c float8[] := ARRAY[0.99999999999980993, 676.5203681218851, -1259.1392167224028, 771.32342877765313,
                      -176.61502916214059, 12.507343278686905, -0.13857109526572012, 9.9843695780195716e-6,
                      1.5056327351493116e-7];
  zz float8 := z - 1.0;
  x float8 := c[1];
  t float8;
  i int;
BEGIN
  FOR i IN 2..9 LOOP
    x := x + c[i] / (zz + (i - 1));
  END LOOP;
  t := zz + 7.5;
  RETURN heixiong_portable.heixiong_portable_add(heixiong_portable.heixiong_portable_sub(heixiong_portable.heixiong_portable_add(heixiong_portable.heixiong_portable_mul(0.5, heixiong_portable.heixiong_portable_ln(heixiong_portable.heixiong_portable_mul(2.0, pi()))), heixiong_portable.heixiong_portable_mul(zz + 0.5, heixiong_portable.heixiong_portable_ln(t))), t), heixiong_portable.heixiong_portable_ln(x));
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_betacf(a float8, b float8, x float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE
  maxit int := 200; eps float8 := 3.0e-15; fpmin float8 := 1.0e-300;
  qab float8 := a + b; qap float8 := a + 1.0; qam float8 := a - 1.0;
  c float8 := 1.0; d float8; h float8; aa float8; del float8; mf float8; m2 float8; m int;
BEGIN
  d := 1.0 - qab * x / qap;
  IF abs(d) < fpmin THEN d := fpmin; END IF;
  d := 1.0 / d;
  h := d;
  FOR m IN 1..maxit LOOP
    mf := m; m2 := 2.0 * mf;
    aa := mf * (b - mf) * x / ((qam + m2) * (a + m2));
    d := 1.0 + aa * d;
    IF abs(d) < fpmin THEN d := fpmin; END IF;
    c := 1.0 + aa / c;
    IF abs(c) < fpmin THEN c := fpmin; END IF;
    d := 1.0 / d;
    h := h * d * c;
    aa := -(a + mf) * (qab + mf) * x / ((a + m2) * (qap + m2));
    d := 1.0 + aa * d;
    IF abs(d) < fpmin THEN d := fpmin; END IF;
    c := 1.0 + aa / c;
    IF abs(c) < fpmin THEN c := fpmin; END IF;
    d := 1.0 / d;
    del := d * c;
    h := h * del;
    IF abs(del - 1.0) < eps THEN EXIT; END IF;
  END LOOP;
  RETURN h;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_betai(a float8, b float8, x float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE ln_bt float8; bt float8;
BEGIN
  IF x <= 0.0 THEN RETURN 0.0; END IF;
  IF x >= 1.0 THEN RETURN 1.0; END IF;
  ln_bt := heixiong_portable.heixiong_portable_add(heixiong_portable.heixiong_portable_add(heixiong_portable.heixiong_portable_sub(heixiong_portable.heixiong_portable_sub(heixiong_portable.heixiong_portable_ln_gamma(a + b), heixiong_portable.heixiong_portable_ln_gamma(a)), heixiong_portable.heixiong_portable_ln_gamma(b)), heixiong_portable.heixiong_portable_mul(a, heixiong_portable.heixiong_portable_ln(x))), heixiong_portable.heixiong_portable_mul(b, heixiong_portable.heixiong_portable_ln(1.0 - x)));
  bt := heixiong_portable.heixiong_portable_exp(ln_bt);
  IF x < (a + 1.0) / (a + b + 2.0) THEN
    RETURN bt * heixiong_portable.heixiong_portable_betacf(a, b, x) / a;
  ELSE
    RETURN 1.0 - bt * heixiong_portable.heixiong_portable_betacf(b, a, 1.0 - x) / b;
  END IF;
END $f$;
-- regularized upper incomplete gamma Q(1/2, x), x > 0
CREATE FUNCTION heixiong_portable.heixiong_portable_gammaq_half(x float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
DECLARE
  a float8 := 0.5;
  gln float8;
  ap float8; sum float8; del float8; i int;
  b float8; c float8; d float8; h float8; an float8;
  fpmin float8 := 1.0e-300;
BEGIN
  gln := heixiong_portable.heixiong_portable_ln_gamma(a);
  IF x < a + 1.0 THEN
    ap := a; sum := 1.0 / a; del := sum;
    FOR i IN 1..1000 LOOP
      ap := ap + 1.0;
      del := del * x / ap;
      sum := sum + del;
      IF abs(del) < abs(sum) * 3.0e-16 THEN EXIT; END IF;
    END LOOP;
    RETURN 1.0 - heixiong_portable.heixiong_portable_mul(sum, heixiong_portable.heixiong_portable_exp(heixiong_portable.heixiong_portable_sub(heixiong_portable.heixiong_portable_add(-x, heixiong_portable.heixiong_portable_mul(a, heixiong_portable.heixiong_portable_ln(x))), gln)));
  ELSE
    b := x + 1.0 - a;
    c := 1.0 / fpmin;
    d := 1.0 / b;
    h := d;
    FOR i IN 1..1000 LOOP
      an := -i * (i - a);
      b := b + 2.0;
      d := an * d + b;
      IF abs(d) < fpmin THEN d := fpmin; END IF;
      c := b + an / c;
      IF abs(c) < fpmin THEN c := fpmin; END IF;
      d := 1.0 / d;
      del := d * c;
      h := h * del;
      IF abs(del - 1.0) < 3.0e-16 THEN EXIT; END IF;
    END LOOP;
    RETURN heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_exp(heixiong_portable.heixiong_portable_sub(heixiong_portable.heixiong_portable_add(-x, heixiong_portable.heixiong_portable_mul(a, heixiong_portable.heixiong_portable_ln(x))), gln)), h);
  END IF;
END $f$;
-- erfc via the regularized incomplete beta: erfc(x) = I_(1/(1+x^2))(1/2, x^2) for x >= 0 (and symmetric)
CREATE FUNCTION heixiong_portable.heixiong_portable_erfc(x float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE ax float8 := abs(x); v float8;
BEGIN
  IF ax = 'Infinity'::float8 THEN RETURN CASE WHEN x > 0 THEN 0.0 ELSE 2.0 END; END IF;
  IF ax = 0 THEN RETURN 1.0; END IF;
  -- erfc(x) = 1 - P(1/2, x^2) = Q(1/2, x^2): upper regularized gamma via series / continued fraction
  v := heixiong_portable.heixiong_portable_gammaq_half(ax * ax);
  IF x > 0 THEN RETURN v; ELSE RETURN 2.0 - v; END IF;
END $f$;

CREATE FUNCTION heixiong_portable.heixiong_portable_welch_core(a float8[], b float8[], OUT n1 bigint, OUT n2 bigint, OUT mean1 float8, OUT mean2 float8, OUT diff float8, OUT t_stat float8, OUT df float8, OUT p_value float8)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE
  c1 int := coalesce(cardinality(a), 0); c2 int := coalesce(cardinality(b), 0);
  m1 float8; m2 float8; v1 float8 := 0; v2 float8 := 0; se1 float8; se2 float8; se_sum float8; df_denom float8; xx float8; i int;
BEGIN
  n1 := c1; n2 := c2; mean1 := NULL; mean2 := NULL; diff := NULL; t_stat := NULL; df := NULL; p_value := NULL;
  IF c1 > 0 THEN m1 := 0; FOR i IN 1..c1 LOOP m1 := heixiong_portable.heixiong_portable_add(m1, a[i]); END LOOP; m1 := heixiong_portable.heixiong_portable_div(m1, c1::float8); mean1 := m1; END IF;
  IF c2 > 0 THEN m2 := 0; FOR i IN 1..c2 LOOP m2 := heixiong_portable.heixiong_portable_add(m2, b[i]); END LOOP; m2 := heixiong_portable.heixiong_portable_div(m2, c2::float8); mean2 := m2; END IF;
  IF mean1 IS NOT NULL AND mean2 IS NOT NULL THEN diff := heixiong_portable.heixiong_portable_sub(mean1, mean2); END IF;
  IF c1 < 2 OR c2 < 2 THEN RETURN; END IF;
  FOR i IN 1..c1 LOOP v1 := heixiong_portable.heixiong_portable_add(v1, heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_sub(a[i], m1), heixiong_portable.heixiong_portable_sub(a[i], m1))); END LOOP;
  v1 := heixiong_portable.heixiong_portable_div(v1, (c1 - 1)::float8);
  FOR i IN 1..c2 LOOP v2 := heixiong_portable.heixiong_portable_add(v2, heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_sub(b[i], m2), heixiong_portable.heixiong_portable_sub(b[i], m2))); END LOOP;
  v2 := heixiong_portable.heixiong_portable_div(v2, (c2 - 1)::float8);
  se1 := heixiong_portable.heixiong_portable_div(v1, c1::float8);
  se2 := heixiong_portable.heixiong_portable_div(v2, c2::float8);
  se_sum := heixiong_portable.heixiong_portable_add(se1, se2);
  IF se_sum = 0 OR NOT heixiong_portable.heixiong_portable_isfin(se_sum) THEN RETURN; END IF;
  t_stat := heixiong_portable.heixiong_portable_div(heixiong_portable.heixiong_portable_sub(m1, m2), heixiong_portable.heixiong_portable_sqrt(se_sum));
  df_denom := heixiong_portable.heixiong_portable_add(heixiong_portable.heixiong_portable_div(heixiong_portable.heixiong_portable_mul(se1, se1), (c1 - 1)::float8), heixiong_portable.heixiong_portable_div(heixiong_portable.heixiong_portable_mul(se2, se2), (c2 - 1)::float8));
  df := heixiong_portable.heixiong_portable_div(heixiong_portable.heixiong_portable_mul(se_sum, se_sum), df_denom);
  xx := heixiong_portable.heixiong_portable_div(df, heixiong_portable.heixiong_portable_add(df, heixiong_portable.heixiong_portable_mul(t_stat, t_stat)));
  p_value := greatest(0.0, least(1.0, heixiong_portable.heixiong_portable_betai(heixiong_portable.heixiong_portable_mul(0.5, df), 0.5, xx)));
END $f$;

CREATE FUNCTION heixiong_portable.heixiong_portable_mw_core(a float8[], b float8[], OUT n1 bigint, OUT n2 bigint, OUT u_stat float8, OUT z_stat float8, OUT p_value float8)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE
  c1 int := coalesce(cardinality(a), 0); c2 int := coalesce(cardinality(b), 0);
  total int; r1 float8; tie_term float8; var_u float8; mean_u float8; z float8;
BEGIN
  n1 := c1; n2 := c2; u_stat := NULL; z_stat := NULL; p_value := NULL;
  IF c1 = 0 OR c2 = 0 THEN RETURN; END IF;
  total := c1 + c2;
  WITH allv AS (
    SELECT x, true AS ina FROM unnest(a) x
    UNION ALL
    SELECT x, false FROM unnest(b) x
  ), rk AS (
    SELECT ina, avg(o) OVER (PARTITION BY x) AS r, count(*) OVER (PARTITION BY x) AS t,
           row_number() OVER (PARTITION BY x ORDER BY o) AS k
    FROM (SELECT x, ina, row_number() OVER (ORDER BY x) AS o FROM allv) s
  )
  SELECT coalesce(sum(r) FILTER (WHERE ina), 0), coalesce(sum(CASE WHEN k = 1 AND t > 1 THEN t::float8 * t * t - t ELSE 0 END), 0)
    INTO r1, tie_term FROM rk;
  u_stat := r1 - c1::float8 * (c1 + 1) * 0.5;
  mean_u := c1::float8 * c2 * 0.5;
  var_u := (c1::float8 * c2 / 12.0) * ((total + 1)::float8 - tie_term / (total::float8 * (total - 1)::float8));
  IF var_u <= 0 OR var_u = 'Infinity'::float8 OR var_u = 'NaN'::float8 THEN RETURN; END IF;
  z := (u_stat - mean_u) / sqrt(var_u);
  z_stat := z;
  p_value := greatest(0.0, least(1.0, heixiong_portable.heixiong_portable_erfc(abs(z) / sqrt(2.0))));
END $f$;

-- R type 7 quantile on a sorted non-empty ascending array (1-based)
CREATE FUNCTION heixiong_portable.heixiong_portable_q7(s float8[], p float8) RETURNS float8 LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE n int := cardinality(s); h float8; lo int; hi int; fr float8;
BEGIN
  IF n = 1 THEN RETURN s[1]; END IF;
  h := p * (n - 1)::float8;
  lo := floor(h)::int;
  hi := ceil(h)::int;
  fr := h - lo::float8;
  RETURN s[lo + 1] + fr * (s[hi + 1] - s[lo + 1]);
END $f$;
-- sort ascending keeping NULLs? no: non-NULL only, ascending; -0 before +0 irrelevant for values
CREATE FUNCTION heixiong_portable.heixiong_portable_sorted_nonnull(a float8[]) RETURNS float8[] LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $f$
  SELECT coalesce(array_agg(x ORDER BY x), '{}'::float8[]) FROM unnest(a) x WHERE x IS NOT NULL
$f$;

CREATE FUNCTION heixiong_portable.heixiong_portable_zscore_core(a float8[]) RETURNS float8[] LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE n int := 0; s float8 := 0; mean float8; ss float8 := 0; sd float8; x float8; out float8[] := '{}';
BEGIN
  FOREACH x IN ARRAY a LOOP
    IF x IS NOT NULL THEN s := heixiong_portable.heixiong_portable_add(s, x); n := n + 1; END IF;
  END LOOP;
  IF n < 2 THEN RETURN NULL; END IF;
  mean := heixiong_portable.heixiong_portable_div(s, n::float8);
  FOREACH x IN ARRAY a LOOP
    IF x IS NOT NULL THEN ss := heixiong_portable.heixiong_portable_add(ss, heixiong_portable.heixiong_portable_mul(heixiong_portable.heixiong_portable_sub(x, mean), heixiong_portable.heixiong_portable_sub(x, mean))); END IF;
  END LOOP;
  sd := heixiong_portable.heixiong_portable_sqrt(heixiong_portable.heixiong_portable_div(ss, (n - 1)::float8));
  IF sd = 0 OR NOT heixiong_portable.heixiong_portable_isfin(sd) THEN RETURN NULL; END IF;
  SELECT array_agg(CASE WHEN u.x IS NULL THEN NULL ELSE heixiong_portable.heixiong_portable_div(heixiong_portable.heixiong_portable_sub(u.x, mean), sd) END ORDER BY u.o) INTO out
  FROM unnest(a) WITH ORDINALITY u(x, o);
  RETURN out;
END $f$;

CREATE FUNCTION heixiong_portable.heixiong_portable_oiqr_core(a float8[], k float8) RETURNS TABLE(idx int, val float8, bound text) LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE s float8[]; q1 float8; q3 float8; iqr float8; lo float8; hi float8;
BEGIN
  PERFORM heixiong_portable.heixiong_portable_chk_scalar(k);
  IF k < 0 THEN PERFORM heixiong_portable.heixiong_portable_err_k(); END IF;
  s := heixiong_portable.heixiong_portable_sorted_nonnull(a);
  IF cardinality(s) < 4 THEN RETURN; END IF;
  q1 := heixiong_portable.heixiong_portable_q7(s, 0.25);
  q3 := heixiong_portable.heixiong_portable_q7(s, 0.75);
  iqr := heixiong_portable.heixiong_portable_sub(q3, q1);
  lo := heixiong_portable.heixiong_portable_sub(q1, heixiong_portable.heixiong_portable_mul(k, iqr));
  hi := heixiong_portable.heixiong_portable_add(q3, heixiong_portable.heixiong_portable_mul(k, iqr));
  RETURN QUERY
    SELECT u.o::int, u.x, CASE WHEN u.x < lo THEN 'low' ELSE 'high' END
    FROM unnest(a) WITH ORDINALITY u(x, o)
    WHERE u.x IS NOT NULL AND (u.x < lo OR u.x > hi)
    ORDER BY u.o;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_portable_omad_core(a float8[], thr float8) RETURNS TABLE(idx int, val float8, mod_zscore float8) LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE s float8[]; devs float8[]; med float8; mad float8; scale float8 := 0.6744897501960817;
BEGIN
  PERFORM heixiong_portable.heixiong_portable_chk_scalar(thr);
  IF thr <= 0 THEN PERFORM heixiong_portable.heixiong_portable_err_thr(); END IF;
  s := heixiong_portable.heixiong_portable_sorted_nonnull(a);
  IF cardinality(s) < 3 THEN RETURN; END IF;
  med := heixiong_portable.heixiong_portable_q7(s, 0.5);
  SELECT coalesce(array_agg(abs(heixiong_portable.heixiong_portable_sub(x, med)) ORDER BY abs(heixiong_portable.heixiong_portable_sub(x, med))), '{}'::float8[]) INTO devs FROM unnest(s) x;
  mad := heixiong_portable.heixiong_portable_q7(devs, 0.5);
  IF mad = 0 OR NOT heixiong_portable.heixiong_portable_isfin(mad) THEN RETURN; END IF;
  RETURN QUERY
    SELECT u.o::int, u.x, heixiong_portable.heixiong_portable_div(heixiong_portable.heixiong_portable_mul(scale, heixiong_portable.heixiong_portable_sub(u.x, med)), mad)
    FROM unnest(a) WITH ORDINALITY u(x, o)
    WHERE u.x IS NOT NULL AND abs(heixiong_portable.heixiong_portable_div(heixiong_portable.heixiong_portable_mul(scale, heixiong_portable.heixiong_portable_sub(u.x, med)), mad)) > thr
    ORDER BY u.o;
END $f$;

-- ===== public functions (same names and signatures as Rust heixiong) =====
CREATE FUNCTION heixiong_portable.heixiong_covar_samp(x double precision[], y double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_covar_samp', x, y);
  RETURN heixiong_portable.heixiong_portable_covar_samp_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_covar_samp(x numeric[], y numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_covar_samp', x, y);
  RETURN heixiong_portable.heixiong_portable_covar_samp_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_covar_pop(x double precision[], y double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_covar_pop', x, y);
  RETURN heixiong_portable.heixiong_portable_covar_pop_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_covar_pop(x numeric[], y numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_covar_pop', x, y);
  RETURN heixiong_portable.heixiong_portable_covar_pop_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_corr(x double precision[], y double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_corr', x, y);
  RETURN heixiong_portable.heixiong_portable_corr_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_corr(x numeric[], y numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_corr', x, y);
  RETURN heixiong_portable.heixiong_portable_corr_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_spearman(x double precision[], y double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_spearman', x, y);
  RETURN heixiong_portable.heixiong_portable_spearman_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_spearman(x numeric[], y numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_spearman', x, y);
  RETURN heixiong_portable.heixiong_portable_spearman_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_kendall(x double precision[], y double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_kendall', x, y);
  RETURN heixiong_portable.heixiong_portable_kendall_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_kendall(x numeric[], y numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_kendall', x, y);
  RETURN heixiong_portable.heixiong_portable_kendall_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_dot(x double precision[], y double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_dot', x, y);
  RETURN heixiong_portable.heixiong_portable_dot_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_dot(x numeric[], y numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_dot', x, y);
  RETURN heixiong_portable.heixiong_portable_dot_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_l2_distance(x double precision[], y double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_l2_distance', x, y);
  RETURN heixiong_portable.heixiong_portable_l2_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_l2_distance(x numeric[], y numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_l2_distance', x, y);
  RETURN heixiong_portable.heixiong_portable_l2_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_l1_distance(x double precision[], y double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_l1_distance', x, y);
  RETURN heixiong_portable.heixiong_portable_l1_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_l1_distance(x numeric[], y numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_l1_distance', x, y);
  RETURN heixiong_portable.heixiong_portable_l1_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_cosine_sim(x double precision[], y double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_cosine_sim', x, y);
  RETURN heixiong_portable.heixiong_portable_cosine_core(p.px, p.py);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_cosine_sim(x numeric[], y numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_cosine_sim', x, y);
  RETURN heixiong_portable.heixiong_portable_cosine_core(p.px, p.py);
END $f$;

CREATE FUNCTION heixiong_portable.heixiong_ols(y double precision[], x double precision[]) RETURNS TABLE(n bigint, slope double precision, intercept double precision, r double precision, r2 double precision, std_err_slope double precision, residual_stddev double precision)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_ols', y, x);
  RETURN QUERY SELECT o.n, o.slope, o.intercept, o.r, o.r2, o.std_err_slope, o.residual_stddev FROM heixiong_portable.heixiong_portable_ols_core(p.px, p.py) o;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_ols(y numeric[], x numeric[]) RETURNS TABLE(n bigint, slope double precision, intercept double precision, r double precision, r2 double precision, std_err_slope double precision, residual_stddev double precision)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_ols', y, x);
  RETURN QUERY SELECT o.n, o.slope, o.intercept, o.r, o.r2, o.std_err_slope, o.residual_stddev FROM heixiong_portable.heixiong_portable_ols_core(p.px, p.py) o;
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_ols_slope(y double precision[], x double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_ols_slope', y, x);
  RETURN (SELECT o.slope FROM heixiong_portable.heixiong_portable_ols_core(p.px, p.py) o);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_ols_slope(y numeric[], x numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_ols_slope', y, x);
  RETURN (SELECT o.slope FROM heixiong_portable.heixiong_portable_ols_core(p.px, p.py) o);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_ols_intercept(y double precision[], x double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_ols_intercept', y, x);
  RETURN (SELECT o.intercept FROM heixiong_portable.heixiong_portable_ols_core(p.px, p.py) o);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_ols_intercept(y numeric[], x numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_ols_intercept', y, x);
  RETURN (SELECT o.intercept FROM heixiong_portable.heixiong_portable_ols_core(p.px, p.py) o);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_ols_r2(y double precision[], x double precision[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_ols_r2', y, x);
  RETURN (SELECT o.r2 FROM heixiong_portable.heixiong_portable_ols_core(p.px, p.py) o);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_ols_r2(y numeric[], x numeric[]) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record;
BEGIN
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_ols_r2', y, x);
  RETURN (SELECT o.r2 FROM heixiong_portable.heixiong_portable_ols_core(p.px, p.py) o);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_ols_predict(y double precision[], x double precision[], x_new double precision) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record; o record;
BEGIN
  PERFORM heixiong_portable.heixiong_portable_chk_scalar(x_new);
  p := heixiong_portable.heixiong_portable_prep_f64('heixiong_ols_predict', y, x);
  SELECT * INTO o FROM heixiong_portable.heixiong_portable_ols_core(p.px, p.py) q;
  IF o.intercept IS NULL OR o.slope IS NULL THEN RETURN NULL; END IF;
  RETURN heixiong_portable.heixiong_portable_add(o.intercept, heixiong_portable.heixiong_portable_mul(o.slope, x_new));
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_ols_predict(y numeric[], x numeric[], x_new double precision) RETURNS double precision LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
DECLARE p record; o record;
BEGIN
  PERFORM heixiong_portable.heixiong_portable_chk_scalar(x_new);
  p := heixiong_portable.heixiong_portable_prep_num('heixiong_ols_predict', y, x);
  SELECT * INTO o FROM heixiong_portable.heixiong_portable_ols_core(p.px, p.py) q;
  IF o.intercept IS NULL OR o.slope IS NULL THEN RETURN NULL; END IF;
  RETURN heixiong_portable.heixiong_portable_add(o.intercept, heixiong_portable.heixiong_portable_mul(o.slope, x_new));
END $f$;

CREATE FUNCTION heixiong_portable.heixiong_welch_t(a double precision[], b double precision[]) RETURNS TABLE(n1 bigint, n2 bigint, mean1 double precision, mean2 double precision, diff double precision, t_stat double precision, df double precision, p_value double precision)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  RETURN QUERY SELECT * FROM heixiong_portable.heixiong_portable_welch_core(heixiong_portable.heixiong_portable_vals_f64(a), heixiong_portable.heixiong_portable_vals_f64(b));
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_welch_t(a numeric[], b numeric[]) RETURNS TABLE(n1 bigint, n2 bigint, mean1 double precision, mean2 double precision, diff double precision, t_stat double precision, df double precision, p_value double precision)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  RETURN QUERY SELECT * FROM heixiong_portable.heixiong_portable_welch_core(heixiong_portable.heixiong_portable_vals_num(a), heixiong_portable.heixiong_portable_vals_num(b));
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_mann_whitney(a double precision[], b double precision[]) RETURNS TABLE(n1 bigint, n2 bigint, u_stat double precision, z_stat double precision, p_value double precision)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  RETURN QUERY SELECT * FROM heixiong_portable.heixiong_portable_mw_core(heixiong_portable.heixiong_portable_vals_f64(a), heixiong_portable.heixiong_portable_vals_f64(b));
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_mann_whitney(a numeric[], b numeric[]) RETURNS TABLE(n1 bigint, n2 bigint, u_stat double precision, z_stat double precision, p_value double precision)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  RETURN QUERY SELECT * FROM heixiong_portable.heixiong_portable_mw_core(heixiong_portable.heixiong_portable_vals_num(a), heixiong_portable.heixiong_portable_vals_num(b));
END $f$;

CREATE FUNCTION heixiong_portable.heixiong_zscore(arr double precision[]) RETURNS double precision[] LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  PERFORM heixiong_portable.heixiong_portable_chk_f64(arr);
  RETURN heixiong_portable.heixiong_portable_zscore_core(arr);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_zscore(arr numeric[]) RETURNS double precision[] LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  
  RETURN heixiong_portable.heixiong_portable_zscore_core(heixiong_portable.heixiong_portable_num_to_f64(arr));
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_outliers_iqr(arr double precision[], k double precision DEFAULT 1.5) RETURNS TABLE(idx integer, val double precision, bound text)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  PERFORM heixiong_portable.heixiong_portable_chk_f64(arr);
  RETURN QUERY SELECT * FROM heixiong_portable.heixiong_portable_oiqr_core(arr, k);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_outliers_mad(arr double precision[], threshold double precision DEFAULT 3.5) RETURNS TABLE(idx integer, val double precision, mod_zscore double precision)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  PERFORM heixiong_portable.heixiong_portable_chk_f64(arr);
  RETURN QUERY SELECT * FROM heixiong_portable.heixiong_portable_omad_core(arr, threshold);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_outliers_iqr(arr numeric[], k double precision DEFAULT 1.5) RETURNS TABLE(idx integer, val double precision, bound text)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  
  RETURN QUERY SELECT * FROM heixiong_portable.heixiong_portable_oiqr_core(heixiong_portable.heixiong_portable_num_to_f64(arr), k);
END $f$;
CREATE FUNCTION heixiong_portable.heixiong_outliers_mad(arr numeric[], threshold double precision DEFAULT 3.5) RETURNS TABLE(idx integer, val double precision, mod_zscore double precision)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE AS $f$
BEGIN
  
  RETURN QUERY SELECT * FROM heixiong_portable.heixiong_portable_omad_core(heixiong_portable.heixiong_portable_num_to_f64(arr), threshold);
END $f$;

COMMIT;
