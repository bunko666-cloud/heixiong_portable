#!/usr/bin/env python3
"""Three-way oracle for heixiong: pure-Python reference vs Rust heixiong vs heixiong_portable.
Functional comparison only (no timing).
Usage: oracle_heixiong.py --psql PATH --host SOCKDIR --port PORT --db DB --rust-schema public --port-schema heixiong_portable --outdir DIR --tag NAME
The Python reference mirrors the Rust algorithms (centered two-pass moments, average ranks, Kendall tau-b,
OLS, Welch t with regularized incomplete beta, Mann-Whitney asymptotic with tie correction, type-7 quantiles).
"""
import argparse, subprocess, json, math, os, random
from decimal import Decimal

ap = argparse.ArgumentParser()
ap.add_argument("--psql", required=True); ap.add_argument("--host", required=True)
ap.add_argument("--port", required=True); ap.add_argument("--db", required=True)
ap.add_argument("--rust-schema", default="public")
ap.add_argument("--port-schema", default="heixiong_portable")
ap.add_argument("--outdir", required=True); ap.add_argument("--tag", required=True)
A = ap.parse_args()

NAN = float("nan"); INF = float("inf")

# ---------------- SQL literals ----------------
def flit(x):
    if x is None: return "NULL"
    if isinstance(x, str): return "'%s'::float8" % x
    if math.isnan(x): return "'NaN'::float8"
    if math.isinf(x): return "'%sInfinity'::float8" % ("-" if x < 0 else "")
    if x == 0.0 and math.copysign(1, x) < 0: return "'-0'::float8"
    return repr(float(x)) + "::float8"

def nlit(x):
    if x is None: return "NULL"
    if isinstance(x, str): return "'%s'::numeric" % x
    return repr(float(x)) + "::numeric"

def arrlit(vals, typ):
    if vals is None: return "NULL::%s[]" % typ
    lit = flit if typ == "float8" else nlit
    if len(vals) == 0: return "'{}'::%s[]" % typ
    return "ARRAY[%s]::%s[]" % (", ".join(lit(v) for v in vals), typ)

# ---------------- reference implementation ----------------
class Err(Exception):
    def __init__(self, msg): self.msg = msg

def to_f(v, numeric):
    if v is None: return None
    if isinstance(v, str):
        s = v.strip().lower()
        if numeric:
            if s in ("nan", "infinity", "-infinity", "+infinity", "inf", "-inf"):
                raise Err("heixiong does not accept NaN or Infinity values in numeric[] statistics")
            try:
                f = float(Decimal(v))
            except OverflowError:
                raise Err("is out of range for type double precision")
            if math.isinf(f):
                raise Err("is out of range for type double precision")
            return f
        f = float(s)
    else:
        f = float(v)
    if numeric and isinstance(v, str):
        pass
    if not math.isfinite(f):
        raise Err("heixiong does not accept NaN or Infinity values in array statistics")
    return f

def conv_opt(arr, numeric):
    if arr is None: return None
    return [to_f(v, numeric) for v in arr]

def chk_scalar(v):
    if v is None: return None
    if not math.isfinite(v):
        raise Err("heixiong does not accept NaN or Infinity values in array statistics")
    return v

def paired(x, y, numeric, fn):
    if x is None or y is None: return None
    if numeric:
        ox_all = conv_opt(x, True); oy_all = conv_opt(y, True)
        if len(x) != len(y):
            raise Err("%s: input arrays must have the same length (%d vs %d)" % (fn, len(x), len(y)))
    else:
        if len(x) != len(y):
            raise Err("%s: input arrays must have the same length (%d vs %d)" % (fn, len(x), len(y)))
        ox_all = conv_opt(x, False); oy_all = conv_opt(y, False)
    px = []; py = []
    for a, b in zip(ox_all, oy_all):
        if a is not None and b is not None:
            px.append(a); py.append(b)
    return px, py

def ssum(v):
    s = 0.0
    for x in v: s += x
    return s

def moments(x, y):
    n = len(x)
    if n == 0: return 0, None, None, 0.0, 0.0, 0.0
    mx = ssum(x) / n; my = ssum(y) / n
    sxx = syy = sxy = 0.0
    for i in range(n):
        sxx += (x[i] - mx) * (x[i] - mx)
        syy += (y[i] - my) * (y[i] - my)
        sxy += (x[i] - mx) * (y[i] - my)
    return n, mx, my, sxx, syy, sxy

def covar(x, y, sample):
    n = len(x)
    if n < (2 if sample else 1): return None
    mx = ssum(x) / n; my = ssum(y) / n
    s = 0.0
    for i in range(n): s += (x[i] - mx) * (y[i] - my)
    return s / ((n - 1) if sample else n)

def pearson(x, y):
    n, mx, my, sxx, syy, sxy = moments(x, y)
    if n < 2: return None
    d = math.sqrt(sxx * syy)
    if d == 0.0 or not math.isfinite(d): return None
    return max(-1.0, min(1.0, sxy / d))

def ranks(vals):
    n = len(vals)
    order = sorted(range(n), key=lambda i: vals[i])
    r = [0.0] * n
    i = 0
    while i < n:
        j = i + 1
        while j < n and vals[order[j]] == vals[order[i]]: j += 1
        avg = 0.5 * (i + 1 + j)
        for k in range(i, j): r[order[k]] = avg
        i = j
    return r

def kendall(x, y):
    n = len(x)
    if n < 2: return None
    n0 = n * (n - 1) // 2
    n1 = n2 = n3 = d = 0
    for i in range(n):
        for j in range(i + 1, n):
            if x[i] == x[j]: n1 += 1
            if y[i] == y[j]: n2 += 1
            if x[i] == x[j] and y[i] == y[j]: n3 += 1
            if (x[i] < x[j] and y[i] > y[j]) or (x[i] > x[j] and y[i] < y[j]): d += 1
    da = float(n0 - n1); db = float(n0 - n2)
    den = math.sqrt(da * db)
    if den == 0.0 or not math.isfinite(den): return None
    num = float(n0 - n1 - n2 + n3 - 2 * d)
    return max(-1.0, min(1.0, num / den))

def ols(y, x):
    n, mx, my, sxx, syy, sxy = moments(x, y)
    res = dict(n=n, slope=None, intercept=None, r=None, r2=None, std_err_slope=None, residual_stddev=None)
    if n < 2 or sxx == 0.0: return res
    slope = sxy / sxx
    intercept = my - slope * mx
    res["slope"] = slope; res["intercept"] = intercept
    if syy != 0.0:
        q = sxy / math.sqrt(sxx * syy) if math.sqrt(sxx * syy) != 0.0 else (float("nan") if sxy == 0 else math.copysign(float("inf"), sxy))
        rv = q if math.isnan(q) else max(-1.0, min(1.0, q))
        res["r"] = rv; res["r2"] = rv * rv
    if n > 2:
        rss = 0.0
        for i in range(n):
            e = y[i] - (intercept + slope * x[i]); rss += e * e
        s2 = rss / (n - 2)
        res["std_err_slope"] = math.sqrt(s2 / sxx); res["residual_stddev"] = math.sqrt(s2)
    return res

def dot(x, y):
    if not x: return None
    s = 0.0
    for a, b in zip(x, y): s += a * b
    return s

def l2(x, y):
    if not x: return None
    s = 0.0
    for a, b in zip(x, y): s += (a - b) * (a - b)
    return math.sqrt(s)

def l1(x, y):
    if not x: return None
    s = 0.0
    for a, b in zip(x, y): s += abs(a - b)
    return s

def cosine(x, y):
    if not x: return None
    dt = nx = ny = 0.0
    for a, b in zip(x, y):
        dt += a * b; nx += a * a; ny += b * b
    d = math.sqrt(nx * ny)
    if d == 0.0 or not math.isfinite(d): return None
    return max(-1.0, min(1.0, dt / d))

def betacf(a, b, x):
    MAXIT = 200; EPS = 3.0e-15; FPMIN = 1.0e-300
    qab = a + b; qap = a + 1.0; qam = a - 1.0
    c = 1.0; d = 1.0 - qab * x / qap
    if abs(d) < FPMIN: d = FPMIN
    d = 1.0 / d; h = d
    for m in range(1, MAXIT + 1):
        m2 = 2.0 * m
        aa = m * (b - m) * x / ((qam + m2) * (a + m2))
        d = 1.0 + aa * d
        if abs(d) < FPMIN: d = FPMIN
        c = 1.0 + aa / c
        if abs(c) < FPMIN: c = FPMIN
        d = 1.0 / d; h *= d * c
        aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2))
        d = 1.0 + aa * d
        if abs(d) < FPMIN: d = FPMIN
        c = 1.0 + aa / c
        if abs(c) < FPMIN: c = FPMIN
        d = 1.0 / d; dl = d * c; h *= dl
        if abs(dl - 1.0) < EPS: break
    return h

def betai(a, b, x):
    if x <= 0.0: return 0.0
    if x >= 1.0: return 1.0
    bt = math.exp(math.lgamma(a + b) - math.lgamma(a) - math.lgamma(b) + a * math.log(x) + b * math.log(1.0 - x))
    if x < (a + 1.0) / (a + b + 2.0): return bt * betacf(a, b, x) / a
    return 1.0 - bt * betacf(b, a, 1.0 - x) / b

def welch(a, b):
    n1 = len(a); n2 = len(b)
    m1 = ssum(a) / n1 if n1 > 0 else None
    m2 = ssum(b) / n2 if n2 > 0 else None
    diff = (m1 - m2) if (m1 is not None and m2 is not None) else None
    res = dict(n1=n1, n2=n2, mean1=m1, mean2=m2, diff=diff, t_stat=None, df=None, p_value=None)
    if n1 < 2 or n2 < 2: return res
    v1 = ssum([(v - m1) * (v - m1) for v in a]) / (n1 - 1)
    v2 = ssum([(v - m2) * (v - m2) for v in b]) / (n2 - 1)
    se1 = v1 / n1; se2 = v2 / n2; se_sum = se1 + se2
    if se_sum == 0.0 or not math.isfinite(se_sum): return res
    t = (m1 - m2) / math.sqrt(se_sum)
    df = (se_sum * se_sum) / ((se1 * se1) / (n1 - 1) + (se2 * se2) / (n2 - 1))
    xx = df / (df + t * t)
    res["t_stat"] = t; res["df"] = df; res["p_value"] = max(0.0, min(1.0, betai(0.5 * df, 0.5, xx)))
    return res

def mann_whitney(a, b):
    n1 = len(a); n2 = len(b)
    res = dict(n1=n1, n2=n2, u_stat=None, z_stat=None, p_value=None)
    if n1 == 0 or n2 == 0: return res
    comb = sorted([(v, True) for v in a] + [(v, False) for v in b], key=lambda t: t[0])
    total = n1 + n2
    r1 = 0.0; tie = 0.0; i = 0
    while i < total:
        j = i + 1
        while j < total and comb[j][0] == comb[i][0]: j += 1
        t = float(j - i)
        if t > 1.0: tie += t * t * t - t
        avg = 0.5 * (i + 1 + j)
        for k in range(i, j):
            if comb[k][1]: r1 += avg
        i = j
    u1 = r1 - n1 * (n1 + 1) * 0.5
    mean_u = n1 * n2 * 0.5
    var_u = (n1 * n2 / 12.0) * ((total + 1.0) - tie / (total * (total - 1.0)))
    res["u_stat"] = u1
    if var_u <= 0.0 or not math.isfinite(var_u): return res
    z = (u1 - mean_u) / math.sqrt(var_u)
    res["z_stat"] = z
    res["p_value"] = max(0.0, min(1.0, math.erfc(abs(z) / math.sqrt(2.0))))
    return res

def q7(s, p):
    n = len(s)
    if n == 1: return s[0]
    h = p * (n - 1)
    lo = math.floor(h); hi = math.ceil(h); fr = h - lo
    return s[lo] + fr * (s[hi] - s[lo])

def zscore(vals):
    nn = [v for v in vals if v is not None]
    n = len(nn)
    if n < 2: return None
    mean = ssum(nn) / n
    ss = ssum([(x - mean) * (x - mean) for x in nn])
    sd = math.sqrt(ss / (n - 1))
    if sd == 0.0 or not math.isfinite(sd): return None
    return [None if v is None else (v - mean) / sd for v in vals]

def outliers_iqr(vals, k):
    chk_scalar(k)
    if k < 0.0: raise Err("heixiong_outliers_iqr: multiplier k must be >= 0")
    s = sorted(v for v in vals if v is not None)
    if len(s) < 4: return []
    q1 = q7(s, 0.25); q3 = q7(s, 0.75); iqr = q3 - q1
    lo = q1 - k * iqr; hi = q3 + k * iqr
    out = []
    for i, v in enumerate(vals):
        if v is None: continue
        if v < lo: out.append([i + 1, v, "low"])
        elif v > hi: out.append([i + 1, v, "high"])
    return out

def outliers_mad(vals, thr):
    chk_scalar(thr)
    if thr <= 0.0: raise Err("heixiong_outliers_mad: threshold must be > 0")
    s = sorted(v for v in vals if v is not None)
    if len(s) < 3: return []
    med = q7(s, 0.5)
    devs = sorted(abs(x - med) for x in s)
    mad = q7(devs, 0.5)
    if mad == 0.0 or not math.isfinite(mad): return []
    scale = 0.6744897501960817
    out = []
    for i, v in enumerate(vals):
        if v is None: continue
        mz = scale * (v - med) / mad
        if abs(mz) > thr: out.append([i + 1, v, mz])
    return out

# ---------------- datasets ----------------
rng = random.Random(20261218)
def rf(n, scale=10.0): return [round(rng.uniform(-scale, scale), 3) for _ in range(n)]

PAIRS = []  # (name, x, y, kind) kind in f, n
def addpair(name, x, y):
    PAIRS.append((name, x, y, "f"))
    PAIRS.append((name, x, y, "n"))

for n in [0, 1, 2, 3, 5, 8, 20]:
    addpair("rand%d" % n, rf(n), rf(n))
addpair("linear", [1, 2, 3, 4, 5], [2, 4, 6, 8, 10])
addpair("negative", [1, 2, 3, 4, 5], [10, 8, 6, 4, 2])
addpair("ties", [1, 2, 2, 3, 3, 3, 4], [5, 6, 6, 7, 1, 7, 2])
addpair("allties", [1, 1, 1, 1], [2, 2, 2, 2])
addpair("constx", [1, 1, 1, 1], [1, 2, 3, 4])
addpair("consty", [1, 2, 3, 4], [7, 7, 7, 7])
addpair("nulls", [1, None, 3, 4, None, 6], [2, 3, None, 5, 6, 7])
addpair("allnull", [None, None], [None, None])
addpair("onenullpair", [1, None, 3], [None, 2, 4])
addpair("mismatch", [1, 2, 3], [1, 2])
addpair("mismatch_empty", [], [1])
addpair("nan", [1, "NaN", 3], [1, 2, 3])
addpair("inf", [1, "Infinity", 3], [1, 2, 3])
addpair("neginf", [1, 2, "-Infinity"], [1, 2, 3])
addpair("nan_unpaired", ["NaN", 2, 3], [None, 2, 3])
addpair("nan_mismatch", ["NaN", 2, 3], [1, 2])
addpair("signedzero", ["-0", 0, 1, 2], [3, 2, 1, 0])
addpair("signedzero2", [0, "-0", 1, 2], [3, 2, 1, 0])
addpair("large", [1e150, 2e150, 3e150, 4e150], [2e150, 4.1e150, 5.9e150, 8e150])
addpair("small", [1e-150, 2e-150, 3e-150, 5e-150], [1e-150, 2.2e-150, 2.9e-150, 5.1e-150])
addpair("huge_overflow", [1e308, 1, 2], [10, 1, 1])
addpair("offset", [1e9 + 1, 1e9 + 2, 1e9 + 3, 1e9 + 5], [5, 7, 6, 9])
PAIRS.append(("tiny_numeric", ["1e-20", "2e-20", "3e-20", "5e-20"], ["2e-20", "1e-20", "3.5e-20", "4e-20"], "n"))
PAIRS.append(("numeric_precise", ["0.1", "0.2", "0.3", "0.7"], ["1.10", "1.30", "1.25", "1.90"], "n"))
PAIRS.append(("numeric_big", ["1e308", "2"], ["10", "1"], "n"))
PAIRS.append(("numeric_out_of_range", ["1e400", "2", "3"], ["1", "2", "3"], "n"))
PAIRS.append(("numeric_nulls", ["1.5", None, "3.25", "4"], ["2", "2", None, "8.5"], "n"))

# independent samples
SAMPLES = []
def addsample(name, a, b):
    SAMPLES.append((name, a, b, "f")); SAMPLES.append((name, a, b, "n"))
addsample("basic", [1, 2, 3], [2, 4, 6, 8])
addsample("rand", rf(7), rf(9))
addsample("equal", [1, 2, 3, 4], [1, 2, 3, 4])
addsample("ties", [1, 2, 2, 3], [2, 2, 3, 3, 4])
addsample("allsame", [1, 1], [1, 1])
addsample("const_both", [1, 1, 1], [2, 2, 2])
addsample("one", [1], [2, 3, 4])
addsample("empty", [], [1, 2])
addsample("bothempty", [], [])
addsample("nulls", [1, None, 3, 4], [2, None, 5])
addsample("nan", [1, "NaN"], [2, 3])
addsample("inf", ["Infinity", 1], [2, 3])
addsample("difflen", [1, 2], [3, 4, 5, 6, 7])
addsample("big", [1e200, 2e200, 3e200], [1, 2, 3])
addsample("sep", [10, 11, 12, 13], [1, 2, 3, 4])

SINGLES = []
def addsingle(name, a):
    SINGLES.append((name, a, "f")); SINGLES.append((name, a, "n"))
addsingle("basic", [1, 2, 3, 4, 5, 100, None, -50])
addsingle("rand", rf(15))
for n in [0, 1, 2, 3, 4]:
    addsingle("len%d" % n, rf(n))
addsingle("const", [2, 2, 2, 2, 2])
addsingle("madzero", [1, 1, 1, 1, 5])
addsingle("nulls", [None, 1, None, 2, 3, 10, None])
addsingle("allnull", [None, None])
addsingle("nan", [1, "NaN", 3])
addsingle("inf", [1, "-Infinity", 3])
addsingle("with_outlier_low", [-100, 5, 6, 5, 6, 5, 7, 6])
addsingle("big", [1e308, -1e308, 1e308])

# ---------------- cases ----------------
cases = []
def C(fn, key, sql, expected, kind):
    cases.append(dict(fn=fn, key=key, sql=sql, expected=expected, kind=kind))

def safe(f, *a):
    try: return ("OK", f(*a))
    except Err as e: return ("ERR", e.msg)
    except OverflowError: return ("ERR", "overflow")
    except ValueError as e: return ("ERR", str(e))

def scal(fn_sql):
    return "(SELECT coalesce((%s)::text, 'NULL'))" % fn_sql

def rows_sql(fn_sql):
    return "(SELECT coalesce(json_agg(row_to_json(t))::text, '[]') FROM %s t)" % fn_sql

PAIR_SCALAR = [
    ("heixiong_covar_samp", lambda px, py: covar(px, py, True)),
    ("heixiong_covar_pop", lambda px, py: covar(px, py, False)),
    ("heixiong_corr", pearson),
    ("heixiong_spearman", lambda px, py: pearson(ranks(px), ranks(py))),
    ("heixiong_kendall", kendall),
    ("heixiong_dot", dot),
    ("heixiong_l2_distance", l2),
    ("heixiong_l1_distance", l1),
    ("heixiong_cosine_sim", cosine),
]
OLS_SCALAR = [("heixiong_ols_slope", "slope"), ("heixiong_ols_intercept", "intercept"), ("heixiong_ols_r2", "r2")]

for name, x, y, kind in PAIRS:
    typ = "float8" if kind == "f" else "numeric"
    numeric = kind == "n"
    xs = arrlit(x, typ); ys = arrlit(y, typ)
    for fn, f in PAIR_SCALAR:
        def ref(f=f):
            p = paired(x, y, numeric, fn)
            if p is None: return None
            return f(p[0], p[1])
        C("%s(%s)" % (fn, typ), "%s/%s" % (kind, name), scal("%s(%s, %s)" % (fn, xs, ys)), safe(ref), "float")
    # OLS uses (y, x): pass first argument = y-data
    for fn, col in OLS_SCALAR:
        def ref(col=col, fn=fn):
            p = paired(y, x, numeric, fn)
            if p is None: return None
            return ols(p[0], p[1])[col]
        C("%s(%s)" % (fn, typ), "%s/%s" % (kind, name), scal("%s(%s, %s)" % (fn, ys, xs)), safe(ref), "float")
    def ref_ols():
        p = paired(y, x, numeric, "heixiong_ols")
        if p is None: return None
        o = ols(p[0], p[1])
        return [[o["n"], o["slope"], o["intercept"], o["r"], o["r2"], o["std_err_slope"], o["residual_stddev"]]]
    C("heixiong_ols(%s)" % typ, "%s/%s" % (kind, name), rows_sql("heixiong_ols(%s, %s)" % (ys, xs)), safe(ref_ols), "rows")
    for xn in [0.0, 2.5, "NaN"]:
        def ref_pred(xn=xn):
            xv = chk_scalar(float(xn) if not isinstance(xn, str) else float(xn))
            p = paired(y, x, numeric, "heixiong_ols_predict")
            if p is None: return None
            o = ols(p[0], p[1])
            if o["intercept"] is None or o["slope"] is None: return None
            return o["intercept"] + o["slope"] * xv
        C("heixiong_ols_predict(%s)" % typ, "%s/%s/x_new=%s" % (kind, name, xn),
          scal("heixiong_ols_predict(%s, %s, %s)" % (ys, xs, flit(xn))), safe(ref_pred), "float")

for name, a, b, kind in SAMPLES:
    typ = "float8" if kind == "f" else "numeric"
    numeric = kind == "n"
    al = arrlit(a, typ); bl = arrlit(b, typ)
    def nn(arr):
        c = conv_opt(arr, numeric)
        return None if c is None else [v for v in c if v is not None]
    def ref_w():
        if a is None or b is None: return None
        return [list(welch(nn(a), nn(b)).values())]
    def ref_m():
        if a is None or b is None: return None
        return [list(mann_whitney(nn(a), nn(b)).values())]
    C("heixiong_welch_t(%s)" % typ, "%s/%s" % (kind, name), rows_sql("heixiong_welch_t(%s, %s)" % (al, bl)), safe(ref_w), "rows")
    C("heixiong_mann_whitney(%s)" % typ, "%s/%s" % (kind, name), rows_sql("heixiong_mann_whitney(%s, %s)" % (al, bl)), safe(ref_m), "rows")

for name, a, kind in SINGLES:
    typ = "float8" if kind == "f" else "numeric"
    numeric = kind == "n"
    al = arrlit(a, typ)
    def ref_z(a=a, numeric=numeric):
        c = conv_opt(a, numeric)
        if c is None: return None
        return zscore(c)
    C("heixiong_zscore(%s)" % typ, "%s/%s" % (kind, name),
      "(SELECT coalesce(array_to_json(heixiong_zscore(%s))::text, 'NULL'))" % al, safe(ref_z), "arr")
    for k in [None, 1.5, 0.0, 3.0, -1.0, "NaN"]:
        def ref_i(a=a, numeric=numeric, k=k):
            c = conv_opt(a, numeric)
            kk = 1.5 if k is None else (float(k) if not isinstance(k, str) else float(k))
            return outliers_iqr(c, kk)
        ks = "" if k is None else ", " + flit(k)
        C("heixiong_outliers_iqr(%s)" % typ, "%s/%s/k=%s" % (kind, name, k), rows_sql("heixiong_outliers_iqr(%s%s)" % (al, ks)), safe(ref_i), "rows")
    for t in [None, 3.5, 2.0, 0.0, -1.0, "Infinity"]:
        def ref_m(a=a, numeric=numeric, t=t):
            c = conv_opt(a, numeric)
            tt = 3.5 if t is None else (float(t) if not isinstance(t, str) else float(t))
            return outliers_mad(c, tt)
        ts = "" if t is None else ", " + flit(t)
        C("heixiong_outliers_mad(%s)" % typ, "%s/%s/thr=%s" % (kind, name, t), rows_sql("heixiong_outliers_mad(%s%s)" % (al, ts)), safe(ref_m), "rows")

# ---------------- execute ----------------
def execute(schema):
    lines = ["SET statement_timeout = '300s';", "SET temp_file_limit = '1GB';", "SET search_path = %s, pg_catalog;" % schema]
    for i, c in enumerate(cases):
        lines.append("SELECT '@@%d', %s;" % (i, c["sql"]))
    script = "\n".join(lines) + "\n"
    out = subprocess.run([A.psql, "-X", "-q", "-A", "-t", "-h", A.host, "-p", A.port, "-d", A.db],
                         input=script, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    res = {}
    joined = []
    for line in (out.stdout).splitlines():
        if line.startswith("@@") or "ERROR:" in line or line.startswith("psql:") or not joined:
            joined.append(line)
        else:
            joined[-1] += " " + line
    nxt = 0
    for line in joined:
        if line.startswith("@@"):
            idx, _, val = line.partition("|"); idx = int(idx[2:])
            res[idx] = ("OK", val); nxt = idx + 1
        elif "ERROR:" in line:
            res[nxt] = ("ERR", line.split("ERROR:", 1)[1].strip()); nxt += 1
    return res, out.stdout

# ---------------- comparison ----------------
def strip_ctx(msg):
    return msg.split(" CONTEXT:")[0].strip()

def parse_num(v):
    if v is None: return None
    if isinstance(v, (int, float)): return float(v)
    return float(v)

def feq(e, a):
    """returns (ok, abs_err, rel_err)"""
    if e is None and a is None: return True, 0.0, 0.0
    if e is None or a is None: return False, INF, INF
    e = float(e); a = float(a)
    if math.isnan(e) or math.isnan(a):
        ok = math.isnan(e) and math.isnan(a); return ok, 0.0 if ok else INF, 0.0
    if math.isinf(e) or math.isinf(a):
        ok = e == a; return ok, 0.0 if ok else INF, 0.0
    ae = abs(e - a)
    rel = ae / max(abs(e), abs(a)) if ae else 0.0
    return (rel <= 1e-12), ae, rel

def cmp_value(kind, exp, got):
    """exp: python value; got: text. returns (ok, abs_err, rel_err, note)"""
    if kind == "float":
        g = None if got in ("NULL", "") else float(got)
        ok, ae, rel = feq(exp, g)
        return ok, ae, rel, ""
    if kind == "arr":
        g = None if got == "NULL" else json.loads(got)
        if exp is None or g is None:
            ok = exp is None and g is None
            return ok, 0.0, 0.0, ""
        if len(exp) != len(g): return False, INF, INF, "length"
        ma = mr = 0.0
        for e, a in zip(exp, g):
            ok, ae, rel = feq(e, a)
            if not ok: return False, ae, rel, "element"
            ma = max(ma, ae if math.isfinite(ae) else 0); mr = max(mr, rel)
        return True, ma, mr, ""
    if kind == "rows":
        g = json.loads(got) if got not in ("", None) else []
        if exp is None: exp = []
        if len(exp) != len(g): return False, INF, INF, "rowcount %d vs %d" % (len(exp), len(g))
        ma = mr = 0.0
        for er, gr in zip(exp, g):
            gv = list(gr.values())
            if len(er) != len(gv): return False, INF, INF, "colcount"
            for e, a in zip(er, gv):
                if isinstance(a, str) and a in ("NaN", "Infinity", "-Infinity") and not isinstance(e, str):
                    a = float(a)
                elif isinstance(e, str) or isinstance(a, str):
                    if e != a: return False, INF, INF, "text %r vs %r" % (e, a)
                    continue
                if isinstance(e, int) and not isinstance(e, bool) and (a is None or float(a).is_integer()) and e in (gv[0],) and False:
                    pass
                ok, ae, rel = feq(e, a)
                if not ok: return False, ae, rel, "field"
                if math.isfinite(ae): ma = max(ma, ae)
                mr = max(mr, rel)
        return True, ma, mr, ""

def compare(c, got):
    exp = c["expected"]
    if got is None: return False, None, None, "no result"
    if exp[0] == "ERR":
        if got[0] == "ERR":
            gm = strip_ctx(got[1])
            # numeric out of range: message text differs? compare prefix loosely
            if exp[1] in gm or ("out of range" in exp[1] and "out of range" in gm):
                return True, 0.0, 0.0, ""
            return False, None, None, "error differs: expected %r got %r" % (exp[1], gm)
        return False, None, None, "expected error %r got %r" % (exp[1], got[1])
    if got[0] == "ERR":
        return False, None, None, "unexpected error %r" % strip_ctx(got[1])
    try:
        return cmp_value(c["kind"], exp[1], got[1])
    except Exception as ex:
        return False, None, None, "compare exception %r got=%r" % (ex, got)

rust, raw_r = execute(A.rust_schema)
port, raw_p = execute(A.port_schema)
os.makedirs(A.outdir, exist_ok=True)
open(os.path.join(A.outdir, "oracle_%s_raw_rust.txt" % A.tag), "w").write(raw_r)
open(os.path.join(A.outdir, "oracle_%s_raw_portable.txt" % A.tag), "w").write(raw_p)

stats = {}
fails = []
def slot(fn):
    return stats.setdefault(fn, dict(cases=0, py_rust=0, py_port=0, rp_same=0, rp_ctx=0, rp_tol=0, rp_diff=0,
                                     max_abs_py_rust=0.0, max_abs_py_port=0.0, max_rel_rp=0.0))
outs = []
for i, c in enumerate(cases):
    s = slot(c["fn"]); s["cases"] += 1
    r = rust.get(i); p = port.get(i)
    okr, aer, relr, nr = compare(c, r)
    okp, aep, relp, np_ = compare(c, p)
    if okr: s["py_rust"] += 1
    else: fails.append(("py_vs_rust", c["fn"], c["key"], nr, c["sql"]))
    if okp: s["py_port"] += 1
    else: fails.append(("py_vs_portable", c["fn"], c["key"], np_, c["sql"]))
    for ae, k in ((aer, "max_abs_py_rust"), (aep, "max_abs_py_port")):
        if ae is not None and math.isfinite(ae): s[k] = max(s[k], ae)
    # rust vs portable
    if r is not None and p is not None and r == p:
        s["rp_same"] += 1
    elif r is not None and p is not None and r[0] == p[0] and (r[0] == "ERR" and strip_ctx(r[1]) == strip_ctx(p[1])):
        s["rp_ctx"] += 1
    else:
        # tolerance compare on outputs
        tol = False
        if r is not None and p is not None and r[0] == "OK" and p[0] == "OK":
            try:
                if c["kind"] == "float":
                    a = None if r[1] == "NULL" else float(r[1]); b = None if p[1] == "NULL" else float(p[1])
                    ok, ae, rel = feq(a, b); tol = ok
                else:
                    ok1, _, _, _ = cmp_value(c["kind"], ("OK", None)[1] if False else None, p[1])
                    tol = False
                    # generic: compare parsed structures with tolerance by treating rust output as expected
                    if c["kind"] == "arr":
                        ea = None if r[1] == "NULL" else json.loads(r[1])
                        ok, ae, rel, _ = cmp_value("arr", ea, p[1]); tol = ok
                    else:
                        ea = json.loads(r[1]); ea = [list(d.values()) for d in ea]
                        ok, ae, rel, _ = cmp_value("rows", ea, p[1]); tol = ok
                if tol: s["max_rel_rp"] = max(s["max_rel_rp"], rel if math.isfinite(rel) else 0)
            except Exception:
                tol = False
        if tol: s["rp_tol"] += 1
        else:
            s["rp_diff"] += 1
            fails.append(("rust_vs_portable", c["fn"], c["key"], "rust=%r portable=%r" % (r, p), c["sql"]))
    outs.append((i, c["fn"], c["key"], r, p))

cols = ["function", "cases", "py_vs_rust_pass", "py_vs_portable_pass", "rust_portable_identical", "rust_portable_context_or_errtext_only",
        "rust_portable_within_1e-12", "rust_portable_other_diff", "max_abs_err_py_rust", "max_abs_err_py_portable", "max_rel_diff_rust_portable_within_tol"]
tot = dict(cases=0, py_rust=0, py_port=0, rp_same=0, rp_ctx=0, rp_tol=0, rp_diff=0)
with open(os.path.join(A.outdir, "compare_%s_by_function.tsv" % A.tag), "w") as f:
    f.write("\t".join(cols) + "\n")
    for fn, s in stats.items():
        for k in tot: tot[k] += s[k]
        f.write("\t".join(str(x) for x in [fn, s["cases"], s["py_rust"], s["py_port"], s["rp_same"], s["rp_ctx"], s["rp_tol"], s["rp_diff"],
                                           "%.3e" % s["max_abs_py_rust"], "%.3e" % s["max_abs_py_port"], "%.3e" % s["max_rel_rp"]]) + "\n")
    f.write("\t".join(str(x) for x in ["TOTAL", tot["cases"], tot["py_rust"], tot["py_port"], tot["rp_same"], tot["rp_ctx"], tot["rp_tol"], tot["rp_diff"], "", "", ""]) + "\n")
with open(os.path.join(A.outdir, "oracle_%s_failures.tsv" % A.tag), "w") as f:
    f.write("comparison\tfunction\tcase\tnote\tsql\n")
    for row in fails: f.write("\t".join(str(x).replace("\t", " ").replace("\n", " ") for x in row) + "\n")
with open(os.path.join(A.outdir, "oracle_%s_cases.json" % A.tag), "w") as f:
    json.dump([dict(i=i, fn=c["fn"], key=c["key"], kind=c["kind"], sql=c["sql"], expected=repr(c["expected"]),
                    rust=rust.get(i), portable=port.get(i)) for i, c in enumerate(cases)], f, indent=0, default=str)
print("cases", len(cases), "py_vs_rust", tot["py_rust"], "py_vs_portable", tot["py_port"],
      "rp identical", tot["rp_same"], "ctx", tot["rp_ctx"], "tol", tot["rp_tol"], "diff", tot["rp_diff"])
