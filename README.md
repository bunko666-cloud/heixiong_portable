<p align="center">
  <img src="assets/heixiong-logo.png" alt="heixiong (台灣黑熊) logo" width="200" />
</p>

[![PostgreSQL 14-19 tests](https://github.com/bunko666-cloud/heixiong_portable/actions/workflows/test.yml/badge.svg)](https://github.com/bunko666-cloud/heixiong_portable/actions/workflows/test.yml)

# heixiong_portable 0.1.0 — 台灣黑熊（heixiong）的純 SQL / PL/pgSQL 可攜版

> **English summary.** `heixiong_portable` is a pure SQL / PL/pgSQL re-implementation of the
> [heixiong](https://github.com/bunko666-cloud/heixiong) bivariate array-statistics extension (Rust/pgrx):
> covariance, Pearson/Spearman/Kendall correlation, OLS regression, vector distances and cosine similarity,
> Welch's t-test, Mann-Whitney U, z-scores and IQR/MAD outlier detection. It targets managed PostgreSQL
> services such as Amazon RDS and GCP Cloud SQL, where user-compiled Rust extensions cannot be installed and
> PL/Python / PL/R are not offered. All 38 public functions keep exactly the same names, signatures, defaults,
> return types, volatility, strictness and PARALLEL labels as the Rust version. It can be installed three ways:
> a plain `.sql` script that creates a `heixiong_portable` schema, `CREATE EXTENSION` from the filesystem, or
> `pg_tle`. Verified on PostgreSQL 19.0 (Debian GNU/Linux 13, x86_64): a 1,458-case Python reference oracle
> matches the portable edition in 1458/1458 cases in all three install modes; Base R matches 1450/1458.
> Functional verification only — no performance testing was done. License: PostgreSQL License. Supported PostgreSQL versions: 14–19 (tested).

heixiong（Rust/pgrx 擴充，[github.com/bunko666-cloud/heixiong](https://github.com/bunko666-cloud/heixiong)，commit `525a13c`）提供雙變量陣列統計、回歸、相似度、假設檢定與離群值函式 `heixiong_*`。
在 Amazon RDS、GCP Cloud SQL 等託管服務上無法安裝自行編譯的 Rust 擴充，而且這些服務也沒有提供 PL/Python、PL/R。
`heixiong_portable` 只用 LANGUAGE sql 與 plpgsql 重新實作同一組 API，函式名稱、參數型別、預設值、回傳型別、
IMMUTABLE / STRICT / PARALLEL SAFE 都與 Rust 版相同，因此可以直接在託管服務上用 psql 安裝。

## 內容

| 檔案 | 用途 |
|---|---|
| `heixiong_portable--0.1.0.sql` | 擴充腳本（使用 `@extschema@`），搭配 control 檔放到伺服器的 extension 目錄 |
| `heixiong_portable.control` | `relocatable = false`（原因見下） |
| `install_plain.sql` | 不需要伺服器檔案系統權限：建立 schema `heixiong_portable` 並在其中建立函式（不註冊為 extension） |
| `pgtle_install_heixiong_portable.sql` | 以 `pgtle.install_extension('heixiong_portable','0.1.0',...)` 註冊，之後 `CREATE EXTENSION heixiong_portable` |
| `uninstall_plain.sql` | `DROP SCHEMA heixiong_portable CASCADE` |
| `uninstall_extension.sql` | `DROP EXTENSION heixiong_portable`，並附上 pg_tle 的 `pgtle.uninstall_extension` |
| `tests/` | Python 參考實作、Base R 參考與語意探針 SQL |
| `results/` | 三種安裝方式的逐函式比較表，以及 Base R 比較表 |

## 三種安裝方式

所有 psql 都建議加 `-X`。

1. **一般 SQL 腳本**（只要有在資料庫建立 schema 的權限即可，最適合沒有 pg_tle 的託管服務）：
   ```bash
   psql -X -d DB -f install_plain.sql
   ```
   之後用 `heixiong_portable.heixiong_corr(...)` 或 `SET search_path = heixiong_portable, public;`。
   解除安裝：`psql -X -d DB -f uninstall_plain.sql`。
2. **檔案系統 `CREATE EXTENSION`**（自行管理的伺服器）：把 control 與 SQL 複製到 `pg_config --sharedir`/extension/，
   ```sql
   CREATE SCHEMA heixiong_portable;
   CREATE EXTENSION heixiong_portable SCHEMA heixiong_portable;
   ```
   解除安裝：`psql -X -d DB -f uninstall_extension.sql`。
3. **pg_tle**（Amazon RDS 等有提供 pg_tle 的服務）：需要 `shared_preload_libraries` 含 pg_tle，並具有 `pgtle_admin` 角色。
   ```bash
   psql -X -d DB -f pgtle_install_heixiong_portable.sql
   ```
   再執行 `CREATE EXTENSION heixiong_portable;`。解除安裝：先 `DROP EXTENSION heixiong_portable;`，再 `SELECT pgtle.uninstall_extension('heixiong_portable');`。

注意：pg_tle 註冊的擴充名稱不能和 extension 目錄中已存在的 `.control` 同名，否則
`pgtle.install_extension` 會回報 `control file already exists for the heixiong_portable extension`。
也就是說，同一台伺服器不能同時安裝「檔案系統版」和「pg_tle 版」的 `heixiong_portable`。

### 為什麼 relocatable = false
PostgreSQL 只在 **非 relocatable** 的擴充中把 `@extschema@` 換成目標 schema；relocatable 擴充不會替換。
本腳本以 `@extschema@.` 限定內部輔助函式，所以必須 `relocatable = false`。安裝時可用 `SCHEMA` 指定 schema；若該 schema 不存在要先建立。
pg_tle 一律把擴充寫成 `relocatable = false`，所以 pg_tle 路徑也會正確替換。

## 函式清單

38 個公開函式，全部 IMMUTABLE、STRICT、PARALLEL SAFE。除特別註明外，每個函式都有 `float8[]` 與 `numeric[]` 兩個多載。

| 函式 | 參數 | 回傳 |
|---|---|---|
| `heixiong_covar_samp` / `heixiong_covar_pop` | `(x, y)` | `float8` |
| `heixiong_corr` / `heixiong_spearman` / `heixiong_kendall` | `(x, y)` | `float8` |
| `heixiong_dot` / `heixiong_l2_distance` / `heixiong_l1_distance` / `heixiong_cosine_sim` | `(x, y)` | `float8` |
| `heixiong_ols` | `(y, x)` | `TABLE(n bigint, slope, intercept, r, r2, std_err_slope, residual_stddev)` |
| `heixiong_ols_slope` / `heixiong_ols_intercept` / `heixiong_ols_r2` | `(y, x)` | `float8` |
| `heixiong_ols_predict` | `(y, x, x_new float8)` | `float8` |
| `heixiong_welch_t` | `(a, b)` | `TABLE(n1 bigint, n2 bigint, mean1, mean2, diff, t_stat, df, p_value)` |
| `heixiong_mann_whitney` | `(a, b)` | `TABLE(n1 bigint, n2 bigint, u_stat, z_stat, p_value)` |
| `heixiong_zscore` | `(arr)` | `float8[]` |
| `heixiong_outliers_iqr` | `(arr, k float8 DEFAULT 1.5)` | `TABLE(idx integer, val float8, bound text)` |
| `heixiong_outliers_mad` | `(arr, threshold float8 DEFAULT 3.5)` | `TABLE(idx integer, val float8, mod_zscore float8)` |

OLS 系列的參數順序是 **(y, x)**，也就是第一個參數是應變數。

## 相容性

| 項目 | 結果 |
|---|---|
| 公開函式數 | 38，與 Rust 版 38 個一致 |
| 簽章、預設值、回傳型別 | 逐一比對一致 |
| IMMUTABLE / STRICT / PARALLEL | 一致：全部 IMMUTABLE、STRICT、PARALLEL SAFE |
| 實作語言 | 公開函式 38 個皆 LANGUAGE plpgsql |
| 內部輔助函式 | 51 個（40 個 plpgsql、11 個 sql），名稱以 `heixiong_portable_` 開頭 |
| PostgreSQL | 支援 14–19（已測試）：14.25、15.20、16.16、17.12、18.7、19.0，三種安裝方式（plain、檔案系統 CREATE EXTENSION、pg_tle 1.5.3）的 Python 參考對照全部通過；GitHub Actions 對 PG 14–19 持續測試。 / Supported PostgreSQL versions: 14–19 (tested) |
| pg_tle | 1.5.3，在 PG 19.0 註冊、安裝、解除安裝成功 |

### 主要語意（與 Rust 版相同）
- 成對函式會略過任一邊為 NULL 的配對；Welch 與 Mann-Whitney 是獨立樣本，不檢查長度，各自略過 NULL。
- 陣列長度以 `cardinality` 計算（多維陣列會攤平）。`float8[]` 先檢查長度是否相同，再檢查 NaN/±Infinity；`numeric[]` 在讀取時先檢查 NaN/Infinity，再檢查長度。NaN 即使和 NULL 配對也會報錯。
- 離群值的 `idx` 是原始陣列中的 1 起始位置（包含 NULL 元素）。
- 中間結果溢位、下溢或除以零時，PostgreSQL 的 float8 運算會報錯，而 Rust 的 f64 會得到 Inf/NaN/0。可攜版內部用輔助函式模擬 IEEE 754 行為（例如極大值的 `corr` 與 `cosine_sim` 回傳 NULL，與 Rust 版相同）。
- `numeric` 值超出 float8 範圍（例如 1e400）時，與 Rust 版一樣報錯 out of range。

## 與 Rust 版的差異（已知）

1. **帶正負號的零與 Kendall τb**：Rust 版排序時把 -0 排在 +0 前面，但判斷平手時用 `==`（-0 == +0），所以當 -0 與 +0 同時出現時，結果可能和輸入順序有關：
   `heixiong_kendall(ARRAY['-0'::float8, 0, 1, 2], ARRAY[3, 2, 1, 0]::float8[])` 在 Rust 版得到 -1，把兩個零對調成 `ARRAY[0::float8, '-0', 1, 2]` 則得到 -0.9128709291752769。
   可攜版把 -0 與 +0 視為平手，兩種輸入都得到 -0.9128709291752769（與 Python、Base R 參考一致）。這是 1458 個案例中唯一的 Rust 與 portable 實際差異。
2. PL/pgSQL 發生錯誤時，錯誤訊息會多出 `CONTEXT: PL/pgSQL function ...` 行；錯誤訊息本身與 SQLSTATE 相同。
3. 效能：未做任何效能測試，也不宣稱速度。

## 驗證

- 測試環境：Debian GNU/Linux 13 (trixie)，x86_64，PostgreSQL 19.0 (Debian 19.0-2.pgdg13+1)，pg_tle 1.5.3。
- `tests/oracle_heixiong.py`：純 Python 參考實作，對照 Rust heixiong 與 portable，共 1458 個案例，
  涵蓋 NULL、空陣列、長度 0–4、長度不一致、常數 x/y、NaN/±Infinity、numeric 超出範圍、極大/極小值、排名平手、帶正負號的零等。
- `tests/r_oracle_heixiong.R`：Base R 4.5.0 參考（`cov`、`cor` 的 pearson/spearman/kendall、`quantile` type 7、`t.test`、`wilcox.test`、`median` 等）。
- 每個 SQL 測試都先設定 `SET statement_timeout` 與 `SET temp_file_limit`。

結果（三種安裝方式：plain schema、pg_tle、檔案系統 CREATE EXTENSION，逐函式比較表完全相同）：

| 比較 | 通過 / 案例 |
|---|---|
| Python 參考 vs portable | 1458 / 1458 |
| Python 參考 vs Rust | 1457 / 1458（唯一差異：Kendall float8 帶正負號的零） |
| Base R vs portable | 1450 / 1458 |
| Base R vs Rust | 1449 / 1458 |

Rust vs portable：899 個完全相同、478 個只差 PL/pgSQL CONTEXT 行、80 個在 1e-12 相對誤差內、1 個實際差異（上述 Kendall）。
Base R 與 portable 的 8 個差異都是 `corr` 與 `cosine_sim`（float8、numeric 各 2 個）在極大值（約 1e150）或極小值（約 1e-150）資料上的結果：
heixiong 依 IEEE 行為在中間平方溢位／下溢時回傳 NULL，Base R 的 `cor` 用較穩定的算法仍算出數值。

## 相關連結

- 原版 Rust 擴充：[github.com/bunko666-cloud/heixiong](https://github.com/bunko666-cloud/heixiong)
- 台灣黑熊部落格系列：
  - [台灣黑熊 × PG 19（一）：從單變量石虎走到雙變量](https://bunko666-cloud.github.io/posts/heixiong01-pg19-bivariate-array-stats/)
  - [台灣黑熊 × PG 19（六）：Z-score 遮蔽效應與抗干擾 IQR／MAD 離群值偵測 + 雙引擎 751 項驗證與完整基準](https://bunko666-cloud.github.io/posts/heixiong06-pg19-outliers-zscore-iqr-mad-benchmark/)
  - [台灣黑熊 × PG 19（番外）：3 列資料、5 分鐘看懂台灣黑熊](https://bunko666-cloud.github.io/posts/heixiong07-pg19-five-minute-mini-example/)
- 可攜版文章：[台灣黑熊可攜版 heixiong_portable](https://bunko666-cloud.github.io/posts/heixiong-portable-pg19-plpgsql-pg-tle/)
- 石虎可攜版：[github.com/bunko666-cloud/shihu_portable](https://github.com/bunko666-cloud/shihu_portable)

## 作者

見 [CONTRIBUTORS.md](CONTRIBUTORS.md)。授權：PostgreSQL License（見 [LICENSE](LICENSE)）。
