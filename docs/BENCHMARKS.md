# 量測紀錄

每一列只保留**一組可比條件**：同一 image tag、同一權重 digest、同一 ctx/sessions、
同一 prompt 與輸出長度。跨版本、跨取樣設定的數字不可互比。

## 量測方式

```bash
halopoint bench                                   # C1/C2/C3/C4，預設 256 output tokens
HP_BENCH_CONCURRENCY="1 2 4 8" halopoint bench
HP_BENCH_THINKING=off halopoint bench             # 關閉 thinking
HP_BENCH_TOKENS=512 halopoint bench
```

固定條件：同一段 prompt、`temperature 0`、每一級別先暖機一次不計分。
`prompt_n 0` 代表 prompt 已在前綴快取中（只量 decode）。

**方法注意事項**：profile 之間的 A/B 必須「每次重新啟動一個乾淨行程再測」，
否則 `/metrics` 的投機計數器會累加，接受率失真。下表的數字都遵循這個做法。

## 環境（2026-12-09）

| 項目 | 值 |
|---|---|
| 硬體 | Strix Halo 128 GB（Ryzen AI Max+ 395 / Radeon 8060S） |
| GTT / BIOS UMA | 100 GiB / 2 GiB |
| Image | `ghcr.io/gufo-org/toolboxes/gufo-runtime:0.41.0`（build `06aea4c`） |
| 契約 | 262144 ctx × 4 sessions、cache-ram 8 GiB、cache-disk 32 GiB |
| 載入 | 21.5–22.3 s（`load_completed`），`/ready` 18–21 s |
| 同時執行 | 無（LM Studio 已卸載） |

## A/B 一：權重（abliterated vs 官方），兩者都是 MTP

| profile | 權重 digest | C1 | C2 | C3 | C4 | MTP 接受率 |
|---|---|---:|---:|---:|---:|---:|
| `gufo-35b` | `a61b6957…`（SC117 abliterated） | **88.9 / 88.8** | 133.4 / 133.6 | 170.1 / 168.3 | 197.8 / 197.5 | 62.5% |
| `gufo-35b-stock` | `df7f699d…`（unsloth 官方） | 81.3 / 81.3 | 129.2 / 133.4 | 168.3 / 168.5 | 196.3 / 196.3 | 62.1% |

（每格兩個數字＝兩次獨立重啟後的量測）

**結論**

* **MTP 接受率完全相同**（62.5% vs 62.1%）→ abliteration 改寫 78 個張量
  並沒有破壞內建 MTP 頭，這是最重要的一點。
* C2–C4 在噪聲內（≤3%）。
* C1 官方版低約 **9%**，且兩次都重現；但只有一段 prompt，不足以說是通則。
  要下結論需要多段 prompt 的 C1 矩陣。

## A/B 二：投機解碼（同一份 abliterated 權重）

| profile | 模式 | C1 | C2 | C3 | C4 | 接受率 |
|---|---|---:|---:|---:|---:|---:|
| `gufo-35b` | MTP（內建） | **88.9 / 88.8** | **133.4 / 133.6** | **170.1 / 168.3** | **197.8 / 197.5** | 62.5% |
| `gufo-35b-df2` | DFlash2（0.22 GiB drafter） | 88.0 / 88.0 | 128.7 / 128.8 | 166.7 / 161.8 | 187.6 / 177.3 | **67.0 / 66.9%** |

**結論**

* **MTP 在 C2–C4 一致較快**（C4 最多 +11%），C1 持平。
* DFlash2 的**接受率反而較高**（67% vs 62.5%），但吞吐沒有跟著上升 →
  每個 draft 的驗證成本或 drafter 前向成本吃掉了收益。
* 與 Gufo 官方「DFlash2 較快」的結論相反；官方數字是在**官方權重**上量的。
  合理推測是 DFlash2 drafter 以官方權重訓練，換到 abliterated 後 draft 分佈
  不匹配（接受率高但「猜得遠、驗得貴」）。
* **目前預設維持 MTP**（`gufo-35b`）；DFlash2 保留為 `gufo-35b-df2` profile。

## 觀測值（idle）

| 指標 | 值 |
|---|---|
| `GTT used` | 38.2 GiB |
| `MemAvailable` | 78 GiB |
| `gpu_device_used_mib` | 31,340–31,675 MiB（權重） |
| `state_reserved_mib` | 23,320 MiB（KV + cache + scratch） |

## 與官方文件的落差

官方（2026-12-07，UD-Q4_K_XL、短對話、所有使用者合計、內建 MTP）為
C1 125 / C2 157 / C4 189 / C8 220 tok/s。本機 C1 只有 88.9。

差異來源尚未完全隔離，可能包括：固定長 prompt 與官方混合題庫不同、
GTT 100 GiB（官方建議 117.2 GiB）、以及這是 abliterated 權重。
在三份量測（ablit / stock / df2）都落在同一區間後，**「prompt 形狀」的影響
應該大於權重本身**。

## 待辦

| 項目 | 目的 |
|---|---|
| 多段 prompt 的 C1 矩陣 | 確認官方 vs abliterated 的 C1 差異是否通則 |
| 長 prompt prefill | 對照官方 prefill ≈ 3,300 tok/s |
| 30 分鐘 soak | `state_wait` 與 `MemAvailable` 穩定性 |
| 雙模型常駐 | GTT 112/116 GiB 下的實測 |
