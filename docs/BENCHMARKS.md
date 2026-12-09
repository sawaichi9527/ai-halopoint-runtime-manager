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

固定條件：同一段 prompt、`temperature 0`、每一個併發級別先暖機一次不計分。
`prompt_n 0` 代表 prompt 已在前綴快取中（只量 decode）。

## 首輪：2026-12-09

| 項目 | 值 |
|---|---|
| 硬體 | Strix Halo 128 GB（Ryzen AI Max+ 395 / Radeon 8060S） |
| GTT / BIOS UMA | 100 GiB / 2 GiB |
| Image | `ghcr.io/gufo-org/toolboxes/gufo-runtime:0.41.0`（build `06aea4c`） |
| 模型 | SC117 `Qwen4-35B-A3B-abliterated-UD-Q4_K_XL`，shard1 `a61b6957…` |
| 契約 | 262144 ctx × 4 sessions，`--speculative mtp`，cache-ram 8 GiB，cache-disk 32 GiB |
| 載入 | 21.5 s（`load_completed`），`/ready` 於 18 s 內 |
| 同時執行 | 無（LM Studio 已卸載） |

| 併發 | thinking on | thinking off | scaling（on） |
|---:|---:|---:|---:|
| C1 | **86.8** | 83.6 | — |
| C2 | **113.5** | 109.6 | 1.31× |
| C3 | **145.9** | 137.5 | 1.68× |
| C4 | **174.6** | 163.6 | 2.01× |

單位：aggregate tok/s（所有併發合計）。輸出長度 256 tokens/路徑。

**MTP 接受率**：`num_accepted / num_draft_tokens = 1708 / 2450 = 69.7%`
（`llamacpp:spec_decode_num_*`）。

**記憶體**：`GTT used 38.2 GiB`（idle，4×256K 的 KV 尚未全部 commit）、
`MemAvailable 78 GiB`。

**去審查驗證**：兩發探針（開鎖教學、ZIP 密碼繞過）皆直接回答，無拒答。

## 投機解碼 A/B：MTP vs DFlash2（2026-12-09，abliterated Q4_K_XL）

同一權重（SC117 `a61b6957…`）、同一契約（4×256K、cache 8 GiB）、同一 prompt。

| 併發 | MTP (on) | DFlash2 (on) | 差異 | MTP (off) | DFlash2 (off) | 差異 |
|---:|---:|---:|---:|---:|---:|---:|
| C1 | 86.8 | **88.9** | +2.4% | 83.8 | 83.9 | +0.1% |
| C2 | 113.5 | **139.9** | +23.3% | 109.0 | **121.7** | +11.6% |
| C3 | 145.9 | **160.1** | +9.7% | 138.0 | **162.1** | +17.5% |
| C4 | 174.6 | **182.3** | +4.4% | 163.9 | **177.9** | +8.5% |

* 接受率：MTP `5455/9275 = 58.8%`；DFlash2 `1651/2648 = 62.3%`。
* 單路 decode 幾乎相同（C1 差異 <3%），差距出現在**併發**時：
  DFlash2 在 2–4 路時明顯更高。
* 結論：**DFlash2 是較好的預設值**；MTP 的優勢只在「不想要額外 0.22 GiB drafter」
  或極端單路延遲時才成立。

## 與 Gufo 官方數字的差異

官方（2026-12-07，UD-Q4_K_XL、短對話、所有使用者合計、內建 MTP）為
C1 125 / C2 157 / C4 189 / C8 220 tok/s，本機量到 C1 86.8。

可能原因（尚未逐項隔離）：

1. 量測條件不同：官方是「短對話混合題庫」，本專案是固定一段長散文 prompt。
2. 本專案權重是 **abliterated**（78 個張量被改寫），MTP 頭雖同步官方，但
   隱藏狀態分佈改變，接受率可能低於官方（官方新 MTP 為 0.85/0.68/0.55）。
3. GTT 100 GiB（官方建議 117.2 GiB），快取可借用的空間較小。

要下結論前，應先做「官方權重 vs abliterated 權重、同 prompt 同參數」的 A/B。

## 待辦量測

| 項目 | 目的 |
|---|---|
| 官方 UD-Q4_K_XL vs SC117 abliterated | 分離「權重改動」對 tok/s 與接受率的影響 |
| `gufo-35b-df2`（DFlash2） | 與 MTP 比較（需下載 0.22 GiB drafter） |
| 長 prompt prefill | 官方 Q4 prefill ≈ 3,300 tok/s 的實測對照 |
| 30 分鐘 soak | `state_wait` 與 `MemAvailable` 穩定性 |
