# Base R reference oracle for heixiong_portable.
# Reads results/oracle_<tag>_cases.json (SQL text + Rust/portable outputs), extracts the input arrays
# from the SQL, and recomputes each case with Base R (no packages), following heixiong's documented
# semantics (pairwise NULL removal, error on NaN/Inf, length checks, OLS argument order (y, x)).
# Usage: Rscript tests/r_oracle_heixiong.R <tag> <results_dir>
# Writes results/r_oracle_<tag>_summary.tsv and results/r_oracle_<tag>_failures.tsv.
args <- commandArgs(trailingOnly = TRUE)
tag <- if (length(args) >= 1) args[1] else "plain_box"
indir <- if (length(args) >= 2) args[2] else "results"
flat <- file.path(indir, sprintf("r_oracle_%s_cases_flat.tsv", tag))
py <- r"(import json, sys
tag, indir, out = sys.argv[1], sys.argv[2], sys.argv[3]
def esc(x):
    return (x or '').replace('\\', '\\\\').replace('\t', '\\t').replace('\n', '\\n').replace('\r', '')
d = json.load(open('%s/oracle_%s_cases.json' % (indir, tag)))
with open(out, 'w') as o:
    for c in d:
        o.write('\t'.join([str(c['i']), c['fn'], c['key'], c['kind'], esc(c['sql']), c['rust'][0], esc(c['rust'][1]), c['portable'][0], esc(c['portable'][1])]) + '\n')
)"
st <- system2("python3", c("-c", shQuote(py), tag, indir, flat))
if (st != 0) stop("flatten failed")
d <- read.delim(flat, header = FALSE, quote = "", colClasses = "character",
                col.names = c("i", "fn", "key", "kind", "sql", "rs", "rv", "ps", "pv"))

split_top <- function(s) {
  out <- character(); depth <- 0; cur <- ""; inq <- FALSE
  for (ch in strsplit(s, "")[[1]]) {
    if (ch == "'") inq <- !inq
    if (!inq && ch %in% c("[", "(")) depth <- depth + 1
    if (!inq && ch %in% c("]", ")")) depth <- depth - 1
    if (!inq && ch == "," && depth == 0) { out <- c(out, cur); cur <- "" } else cur <- paste0(cur, ch)
  }
  c(out, cur)
}
parse_arr <- function(a) {
  a <- trimws(a)
  if (grepl("^NULL::", a)) return(NULL)
  if (grepl("^'\\{\\}'", a)) return(numeric(0))
  inner <- sub("^ARRAY\\[", "", a); inner <- sub("\\][^\\]]*$", "", inner)
  if (trimws(inner) == "") return(numeric(0))
  toks <- split_top(inner)
  vapply(toks, function(t) {
    t <- trimws(t)
    if (grepl("^NULL::", t)) return(NA_real_)
    m <- regmatches(t, regexec("^'([^']*)'", t))[[1]]
    if (length(m) == 2) return(as.numeric(m[2]))
    as.numeric(sub("::.*$", "", t))
  }, numeric(1), USE.NAMES = FALSE)
}
parse_scalar <- function(a) {
  a <- trimws(a)
  if (grepl("^NULL::", a)) return(NA_real_)
  m <- regmatches(a, regexec("^'([^']*)'", a))[[1]]
  if (length(m) == 2) return(as.numeric(m[2]))
  as.numeric(sub("::.*$", "", a))
}
call_args <- function(sql, fn) {
  p <- regexpr(paste0(fn, "\\("), sql)
  s <- substring(sql, p + attr(p, "match.length"))
  # find matching close paren
  depth <- 1; inq <- FALSE; i <- 1; chars <- strsplit(s, "")[[1]]
  while (i <= length(chars)) {
    ch <- chars[i]
    if (ch == "'") inq <- !inq
    if (!inq && ch == "(") depth <- depth + 1
    if (!inq && ch == ")") { depth <- depth - 1; if (depth == 0) break }
    i <- i + 1
  }
  split_top(paste(chars[seq_len(i - 1)], collapse = ""))
}

ERR <- function(msg) structure(list(err = msg), class = "hxerr")
check_arr <- function(a, numeric_type) {
  if (is.null(a)) return(NULL)
  a
}
bad <- function(v) is.nan(v) | is.infinite(v)
pairs <- function(x, y, numeric_type) {
  if (is.null(x) || is.null(y)) return(NULL)
  if (!numeric_type && length(x) != length(y)) return(ERR("length"))
  if (any(bad(x)) || any(bad(y))) return(ERR("nonfinite"))
  if (numeric_type && length(x) != length(y)) return(ERR("length"))
  keep <- !is.na(x) & !is.na(y)
  list(x[keep], y[keep])
}
single <- function(a, numeric_type) {
  if (is.null(a)) return(NULL)
  if (any(bad(a))) return(ERR("nonfinite"))
  a[!is.na(a)]
}
iserr <- function(z) inherits(z, "hxerr")

clamp1 <- function(r) if (is.nan(r)) r else max(-1, min(1, r))

ols_r <- function(y, x) {
  n <- length(x)
  if (n < 2) return(list(n = n, slope = NA, intercept = NA, r = NA, r2 = NA, se = NA, rs = NA))
  mx <- mean(x); my <- mean(y)
  sxx <- sum((x - mx)^2); syy <- sum((y - my)^2); sxy <- sum((x - mx) * (y - my))
  if (sxx == 0) return(list(n = n, slope = NA, intercept = NA, r = NA, r2 = NA, se = NA, rs = NA))
  slope <- sxy / sxx; intercept <- my - slope * mx
  if (syy == 0) { r <- NA; r2 <- NA } else { r <- clamp1(sxy / sqrt(sxx * syy)); r2 <- r * r }
  sse <- sum((y - (intercept + slope * x))^2)
  se <- if (n > 2) sqrt((sse / (n - 2)) / sxx) else NA
  rs <- if (n > 2) sqrt(sse / (n - 2)) else NA
  list(n = n, slope = slope, intercept = intercept, r = r, r2 = r2, se = se, rs = rs)
}

compute <- function(fn_full, key, sql) {
  fn <- sub("\\(.*$", "", fn_full)
  numeric_type <- grepl("\\(numeric\\)", fn_full)
  a <- call_args(sql, fn)
  if (fn %in% c("heixiong_covar_samp", "heixiong_covar_pop", "heixiong_corr", "heixiong_spearman", "heixiong_kendall",
                "heixiong_dot", "heixiong_l2_distance", "heixiong_l1_distance", "heixiong_cosine_sim")) {
    p <- pairs(parse_arr(a[1]), parse_arr(a[2]), numeric_type)
    if (is.null(p)) return(NA_real_); if (iserr(p)) return(p)
    x <- p[[1]]; y <- p[[2]]; n <- length(x)
    switch(fn,
      heixiong_covar_samp = if (n < 2) NA_real_ else cov(x, y),
      heixiong_covar_pop = if (n < 1) NA_real_ else if (n == 1) 0 else cov(x, y) * (n - 1) / n,
      heixiong_corr = if (n < 2) NA_real_ else { r <- suppressWarnings(cor(x, y)); if (is.nan(r)) NA_real_ else r },
      heixiong_spearman = if (n < 2) NA_real_ else { r <- suppressWarnings(cor(x, y, method = "spearman")); if (is.nan(r)) NA_real_ else r },
      heixiong_kendall = if (n < 2) NA_real_ else { r <- suppressWarnings(cor(x, y, method = "kendall")); if (is.nan(r)) NA_real_ else r },
      heixiong_dot = if (n < 1) NA_real_ else sum(x * y),
      heixiong_l2_distance = if (n < 1) NA_real_ else sqrt(sum((x - y)^2)),
      heixiong_l1_distance = if (n < 1) NA_real_ else sum(abs(x - y)),
      heixiong_cosine_sim = if (n < 1) NA_real_ else { dd <- sqrt(sum(x^2)) * sqrt(sum(y^2)); if (dd == 0) NA_real_ else sum(x * y) / dd })
  } else if (fn %in% c("heixiong_ols", "heixiong_ols_slope", "heixiong_ols_intercept", "heixiong_ols_r2", "heixiong_ols_predict")) {
    p <- pairs(parse_arr(a[1]), parse_arr(a[2]), numeric_type)   # (y, x)
    xn <- if (fn == "heixiong_ols_predict") parse_scalar(a[3]) else NA
    if (fn == "heixiong_ols_predict" && (is.nan(xn) || is.infinite(xn))) return(ERR("nonfinite"))
    if (is.null(p)) return(NA_real_); if (iserr(p)) return(p)
    if (fn == "heixiong_ols_predict" && is.na(xn)) return(NA_real_)
    o <- ols_r(p[[1]], p[[2]])
    switch(fn,
      heixiong_ols = list(c(o$n, o$slope, o$intercept, o$r, o$r2, o$se, o$rs)),
      heixiong_ols_slope = o$slope, heixiong_ols_intercept = o$intercept, heixiong_ols_r2 = o$r2,
      heixiong_ols_predict = if (is.na(o$slope) || is.na(o$intercept)) NA_real_ else o$intercept + o$slope * xn)
  } else if (fn %in% c("heixiong_welch_t", "heixiong_mann_whitney")) {
    A <- parse_arr(a[1]); B <- parse_arr(a[2])
    if (is.null(A) || is.null(B)) return(NA_real_)
    if (any(bad(A)) || any(bad(B))) return(ERR("nonfinite"))
    A <- A[!is.na(A)]; B <- B[!is.na(B)]
    if (fn == "heixiong_welch_t") {
      if (length(A) < 2 || length(B) < 2) return(list(c(length(A), length(B), mean(A), mean(B), mean(A) - mean(B), NA, NA, NA)))
      if (var(A) == 0 && var(B) == 0) return(list(c(length(A), length(B), mean(A), mean(B), mean(A) - mean(B), NA, NA, NA)))
      t <- suppressWarnings(t.test(A, B, var.equal = FALSE))
      tv <- unname(t$statistic); dv <- unname(t$parameter); pv <- t$p.value
      if (!is.finite(tv) || !is.finite(dv)) { tv <- NA; dv <- NA; pv <- NA }   # overflow: heixiong reports NULL stats
      return(list(c(length(A), length(B), mean(A), mean(B), mean(A) - mean(B), tv, dv, pv)))
    }
    if (length(A) < 1 || length(B) < 1) return(list(c(length(A), length(B), NA, NA, NA)))
    w <- suppressWarnings(wilcox.test(A, B, exact = FALSE, correct = FALSE))
    U <- unname(w$statistic)
    n1 <- length(A); n2 <- length(B)
    allv <- c(A, B); N <- n1 + n2
    tt <- as.numeric(table(allv)); tie <- sum(tt^3 - tt)
    sdv <- sqrt(n1 * n2 / 12 * ((N + 1) - tie / (N * (N - 1))))
    if (sdv == 0 || is.nan(sdv)) return(list(c(n1, n2, U, NA, NA)))
    z <- (U - n1 * n2 / 2) / sdv
    list(c(n1, n2, U, z, 2 * pnorm(-abs(z))))
  } else {
    v <- single(parse_arr(a[1]), numeric_type)
    if (fn == "heixiong_zscore") {
      if (is.null(parse_arr(a[1]))) return(NA_real_)
      if (iserr(v)) return(v)
      raw <- parse_arr(a[1])
      if (length(v) < 2) return(NA_real_)
      m <- mean(v); s <- sd(v)
      if (s == 0 || !is.finite(s)) return(NA_real_)
      return((raw - m) / s)
    }
    par <- if (length(a) >= 2) parse_scalar(a[2]) else NA
    if (fn == "heixiong_outliers_iqr") {
      k <- if (length(a) < 2 || is.na(par) && grepl("NULL", a[2])) 1.5 else par
      if (length(a) < 2) k <- 1.5
      if (is.nan(k) || is.infinite(k)) return(ERR("k"))
      if (is.na(k)) k <- 1.5
      if (k < 0) return(ERR("k"))
      if (is.null(parse_arr(a[1]))) return(list())
      if (iserr(v)) return(v)
      raw <- parse_arr(a[1]); keep <- which(!is.na(raw))
      if (length(v) < 4) return(list())
      q <- quantile(v, c(0.25, 0.75), type = 7, names = FALSE)
      lo <- q[1] - k * (q[2] - q[1]); hi <- q[2] + k * (q[2] - q[1])
      out <- list()
      for (j in keep) {
        val <- raw[j]
        if (val < lo) out[[length(out) + 1]] <- c(j, val, "low") else if (val > hi) out[[length(out) + 1]] <- c(j, val, "high")
      }
      return(out)
    }
    thr <- if (length(a) < 2) 3.5 else par
    if (is.nan(thr) || is.infinite(thr)) return(ERR("thr"))
    if (is.na(thr)) thr <- 3.5
    if (thr <= 0) return(ERR("thr"))
    if (is.null(parse_arr(a[1]))) return(list())
    if (iserr(v)) return(v)
    raw <- parse_arr(a[1]); keep <- which(!is.na(raw))
    if (length(v) < 3) return(list())
    med <- median(v); md <- median(abs(v - med))
    if (md == 0) return(list())
    out <- list()
    for (j in keep) {
      mz <- 0.6744897501960817 * (raw[j] - med) / md
      if (abs(mz) > thr) out[[length(out) + 1]] <- c(j, raw[j], mz)
    }
    out
  }
}

num_or_na <- function(s) if (is.null(s) || is.na(s) || s %in% c("null", "NULL", "")) NA_real_ else as.numeric(s)
close <- function(e, g) {
  if (is.na(e) && is.na(g)) return(c(TRUE, 0))
  if (is.na(e) || is.na(g)) return(c(FALSE, Inf))
  if (is.nan(e) || is.nan(g)) return(c(is.nan(e) && is.nan(g), 0))
  if (is.infinite(e) || is.infinite(g)) return(c(e == g, if (e == g) 0 else Inf))
  ae <- abs(e - g); rel <- if (ae == 0) 0 else ae / max(abs(e), abs(g))
  c(rel <= 1e-9, ae)
}
db_scalar <- function(st, v) {
  if (st != "OK") return(list(err = TRUE))
  list(err = FALSE, val = if (v == "NULL") NA_real_ else as.numeric(v))
}
json_rows <- function(v) {
  # minimal JSON array-of-objects / array parser via python-free regex: split objects
  v <- trimws(v)
  if (v == "NULL" || v == "") return(NULL)
  v
}

res <- data.frame()
fails <- list()
for (r in seq_len(nrow(d))) {
  fn_full <- d$fn[r]; kind <- d$kind[r]
  got <- tryCatch(compute(fn_full, d$key[r], d$sql[r]), error = function(e) ERR(conditionMessage(e)))
  r_err <- iserr(got)
  cmp <- function(st, v) {
    if (r_err) return(c(st != "OK", 0))  # error cases: R reference must also raise
    if (st != "OK") return(c(FALSE, Inf))
    if (kind == "float") {
      g <- if (v == "NULL") NA_real_ else as.numeric(v)
      e <- if (is.null(got) || length(got) == 0) NA_real_ else got
      return(close(e, g))
    }
    if (kind == "arr") {
      if (v == "NULL") return(c(is.null(got) || (length(got) == 1 && is.na(got)) || length(got) == 0 && FALSE, 0))
      g <- as.numeric(gsub('[]["]', "", strsplit(gsub("null", "NA", v), ",")[[1]]))
      e <- got
      if (length(e) != length(g)) return(c(FALSE, Inf))
      ok <- TRUE; ma <- 0
      for (j in seq_along(g)) { cc <- close(e[j], g[j]); ok <- ok && cc[1] == 1; ma <- max(ma, cc[2]) }
      return(c(ok, ma))
    }
    # rows: parse JSON text
    txt <- v
    if (txt == "NULL") return(c(FALSE, Inf))
    body <- sub("^\\[", "", txt); body <- sub("\\]$", "", body)
    if (grepl("heixiong_outliers_iqr", fn_full)) {
      objs <- if (nchar(body) == 0) character() else strsplit(body, "\\}, *\\{")[[1]]
      if (length(objs) != length(got)) return(c(FALSE, Inf))
      ok <- TRUE; ma <- 0
      for (j in seq_along(objs)) {
        o <- objs[j]
        idx <- as.numeric(sub('.*"idx": *([-0-9]+).*', '\\1', o))
        val <- num_or_na(sub('.*"val": *("[^"]*"|null|[-0-9.eE+]+).*$', '\\1', o))
        bnd <- sub('.*"bound": *"([a-z]+)".*', '\\1', o)
        e <- got[[j]]
        cc <- close(as.numeric(e[2]), val)
        ok <- ok && idx == e[1] && cc[1] == 1 && bnd == e[3]; ma <- max(ma, cc[2])
      }
      return(c(ok, ma))
    }
    objs <- if (nchar(body) == 0) character() else strsplit(body, "\\}, *\\{")[[1]]
    if (length(objs) != length(got)) return(c(FALSE, Inf))
    ok <- TRUE; ma <- 0
    for (j in seq_along(objs)) {
      fields <- strsplit(gsub("[{}]", "", objs[j]), ",")[[1]]
      vals <- vapply(fields, function(f) { x <- sub("^[^:]*:", "", f); x <- gsub('"', '', trimws(x)); if (x == "null") NA_real_ else as.numeric(x) }, numeric(1))
      e <- as.numeric(got[[j]])
      if (length(vals) != length(e)) { ok <- FALSE; next }
      for (q in seq_along(e)) { cc <- close(e[q], vals[q]); ok <- ok && cc[1] == 1; ma <- max(ma, cc[2]) }
    }
    c(ok, ma)
  }
  cr <- cmp(d$rs[r], d$rv[r]); cp <- cmp(d$ps[r], d$pv[r])
  res <- rbind(res, data.frame(fn = fn_full, key = d$key[r], r_err = r_err, rust_ok = cr[1] == 1, port_ok = cp[1] == 1,
                               ae_rust = cr[2], ae_port = cp[2], stringsAsFactors = FALSE))
}
res$comparable <- !is.na(res$rust_ok)
summ <- do.call(rbind, lapply(split(res, res$fn), function(s) data.frame(
  function_ = s$fn[1], cases = nrow(s), r_comparable = sum(s$comparable), r_vs_rust_pass = sum(s$rust_ok, na.rm = TRUE), r_vs_portable_pass = sum(s$port_ok, na.rm = TRUE),
  max_abs_err_r_rust = max(s$ae_rust[is.finite(s$ae_rust)], 0), max_abs_err_r_portable = max(s$ae_port[is.finite(s$ae_port)], 0))))
summ <- rbind(summ, data.frame(function_ = "TOTAL", cases = nrow(res), r_comparable = sum(res$comparable), r_vs_rust_pass = sum(res$rust_ok, na.rm = TRUE), r_vs_portable_pass = sum(res$port_ok, na.rm = TRUE),
  max_abs_err_r_rust = NA, max_abs_err_r_portable = NA))
write.table(summ, file.path(indir, sprintf("r_oracle_%s_summary.tsv", tag)), sep = "\t", quote = FALSE, row.names = FALSE)
f <- res[which((!res$rust_ok | !res$port_ok) %in% TRUE), ]
write.table(f, file.path(indir, sprintf("r_oracle_%s_failures.tsv", tag)), sep = "\t", quote = FALSE, row.names = FALSE)
cat(sprintf("cases %d comparable %d r_vs_rust %d r_vs_portable %d\n", nrow(res), sum(res$comparable), sum(res$rust_ok, na.rm = TRUE), sum(res$port_ok, na.rm = TRUE)))
