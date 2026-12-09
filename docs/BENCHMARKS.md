# 量測紀錄

每一列只保留**一組可比條件**：同一 image tag、同一權重 digest、同一 ctx/sessions、
同一 prompt 與輸出長度。跨版本、跨取樣設定的數字不可互比。

## 量測方式

```bash
halopoint bench                 # C1 / C4，預設 256 output tokens
HP_BENCH_TOKENS=512 halopoint bench
```

記錄欄位：

* 日期、image tag、模型 digest（`sha256sum` 前 12 碼）
* `CONTEXT` / `SESSIONS` / `REASONING_EFFORT`
* C1、C4 aggregate tok/s
* `GTT used` 與 `MemAvailable`（bench 會自動印）
* 是否同時有 LM Studio 在跑

## 首輪（待補）

| 日期 | 版本 | profile | ctx×sess | C1 | C4 | 備註 |
|---|---|---|---:|---:|---:|---|
| 待測 | gufo 0.41.0 | gufo-35b | 262144×4 | — | — | 首次上線 |
| 待測 | gufo 0.41.0 | gufo-35b-df2 | 262144×4 | — | — | A/B：DFlash2 在 abliterated 上的接受率 |

## 參考值（Gufo 官方，UD-Q4_K_XL、短對話、所有使用者合計）

| 同時使用者 | 內建 MTP | DFlash2 |
|---:|---:|---:|
| 1 | 125 | 135 |
| 2 | 157 | 171 |
| 4 | 189 | 207 |
| 8 | 220 | 242 |

prefill ≈ 3,300 tok/s。**官方數字用的是 UD-Q4_K_XL，本專案用 UD-Q4_K_M**，
且權重是 abliterated 版本，只能當作量級參考，不能當成驗收標準。

## 判讀

* 反推 KV：`(after_kv - before_kv) / (after_tokens - before_tokens)`，Qwen4 應接近 **20 KiB/token**。
* 若明顯偏高，通常代表 PLE 表被算進 GTT → 可用預算要下修。
* 第二輪 `cache_n` 應接近前次 prompt 長度；接近 0 就是前綴被破壞。
* DFlash2 若接受率明顯低於 MTP（看 `/metrics` 的投機接受率），就維持 MTP 為預設。
