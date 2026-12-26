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

**干擾控制（2026-12-26 補）**：此機同時有 hermes 流量。bench 前先確認 `/slots` 無
`is_processing`；必要時 `halopoint litellm stop`（bench 直打 :1934），量完再
`halopoint litellm start`。量測後用 gufo log 檢查該窗口內只有 bench 的 276-byte POST。
0.45.0 第一次量測時，一次 120K-token 外部請求（170.9 s）造成 C1 掉到 43 tok/s、C2 膨脹到
25.4 s，那次之後的數字全部剔除。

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
* C1 官方版在**單一 prompt** 上低約 9%（兩次重現），但多 prompt 矩陣顯示這是
  prompt 形狀造成的，不是權重差異 — 見下一節。

## A/B 一之二：C1 多 prompt 矩陣（8 段不同性質 prompt）

| profile | mean | median | stdev | min | max |
|---|---:|---:|---:|---:|---:|
| `gufo-35b`（abliterated） | 117.1 | 125.7 | 26.1 | 79.0 | 154.4 |
| `gufo-35b-stock`（官方） | 120.8 | 121.9 | 23.9 | 80.6 | 159.7 |

逐題（tok/s）：

| # | 類型 | abliterated | 官方 |
|---:|---|---:|---:|
| 1 | prose | 79.0 | 93.8 |
| 2 | code | 131.2 | 120.7 |
| 3 | math | 135.8 | 136.7 |
| 4 | json | 136.1 | 140.1 |
| 5 | sql | 120.2 | 123.0 |
| 6 | summary | 79.2 | 80.6 |
| 7 | reason | 154.4 | 159.7 |
| 8 | tool | 101.1 | 111.9 |

**結論**：同一 profile 內跨 prompt 的標準差（24–26 tok/s）遠大於兩個 profile
平均值差（3.7 tok/s）。**「abliterated 的 C1 低 9%」不成立**，先前是單一 prompt
的取樣偏差。真正影響 C1 的是 prompt 類型（prose/summary 79–94 vs reason 154–160），
差距接近 2 倍。

## Prefill 實測（abliterated，`cache_prompt:false`）

**Qwen4-35B-A3B（MoE + linear attention）**

| prompt_n | 時間 | tok/s |
|---:|---:|---:|
| 3,333 | 1.0 s | **3,281** |
| 26,259 | 8.2 s | 3,214 |
| 104,910 | 37.0 s | 2,833 |
| 160,060 | 58.2 s | 2,752 |

**Qwen3.8-27B（dense）**

| prompt_n | 時間 | tok/s |
|---:|---:|---:|
| 6,596 | 11.0 s | **599** |
| 13,147 | 22.7 s | 580 |
| 26,247 | 48.0 s | 546 |
| 52,472 | 103.3 s | 508 |
| 104,898 | 249.1 s | 421 |

**兩個結論**

1. **27B 在短 prompt 是 599 tok/s，已達官方 649 的 92%**——先前「只有 65%」是拿我們
   105K 的數字去比官方的短 context 數字，屬於比較錯誤。
2. **長度衰減是 dense 模型的固有限制**：27B 從 6.6K 到 105K 掉 30%，
   而 35B（linear attention + MoE）只掉 14%，且絕對值快 **5 倍**。
   所以「architect 讀長上下文很貴」成立，但原因是架構，不是設定。
3. **共存不影響 prefill**：同一 65K prompt，兩模型共存 507.8 tok/s、
   只留 27B 單獨 500.2 tok/s（差 1.5%，在噪聲內）。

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

## 30 分鐘 soak（C=4，混合 prompt，temperature 0.7）

| 指標 | 值 |
|---|---|
| 期間 | 30.1 分鐘 |
| 請求 | **886（ok=886，errors=0）** |
| 錯誤碼分佈 | 無 |
| aggregate | **125.7 tok/s**（226,678 tokens） |
| 延遲 | p50 **8.01 s**、p95 11.88 s、max 16.02 s |
| 單請求 | p50 34.6 tok/s、min 17.2、max 73.8 |
| MemAvailable | 最低 **72,640 MiB**（起始 72,892，漂移 <0.4%） |
| GTT used | 最高 **38.2 GiB**（全程持平，無成長） |

**結論**

* **零錯誤、零 `device_lost`、無記憶體漂移**：GTT 從第一分鐘到最後一分鐘都是
  38.2 GiB，磁碟快取與 KV 沒有緩慢吃記憶體的問題。
* 延遲從第 4 分鐘起穩定在 p50 ≈ 8.0 s，代表排隊行為可預期，不是越跑越慢。
* **aggregate 125.7 tok/s 低於 bench 的 C4 197.8**，原因不是降頻而是工作負載：
  bench 讓 4 條請求共用同一段 prompt（前綴全命中、`prompt_n=0`），soak 每條
  prompt 都不同（`(soak N)` 後綴），每次都要付 prefill 與快取未命中。**這個
  數字比較接近真實 agent 流量**。

| 指標 | 值 |
|---|---|
| `GTT used` | 38.2 GiB |
| `MemAvailable` | 78 GiB |
| `gpu_device_used_mib` | 31,340–31,675 MiB（權重） |
| `state_reserved_mib` | 23,320 MiB（KV + cache + scratch） |

## Qwen3.8-27B（`gufo-27b`，huihui abliterated）

| 設定 | C1 tok/s | 接受率 |
|---|---:|---:|
| 純 AR（`speculative off`） | 12.2 | — |
| DFlash2，drafter **Q4_K_M**（1.06 GiB） | **25.4** | 37.0% |
| DFlash2，drafter **Q8_0**（1.92 GiB） | 24.4 | 36.8% |

* DFlash2 帶來 **2.1×** 加速，但只有官方 71.6 tok/s 的三分之一。
* Drafter 精度不是瓶頸（Q8 沒有更好）。合理推論是 **abliterated 目標權重**與
  drafter 的訓練分佈不一致，接受率只有 37%。
* `sessions=1`，C2 的 aggregate 不變（1.00×），排隊發生在 Gufo 內部。
* 使用的 drafter 與 Gufo 自己 pin 的相同：`z-lab/…-DFlash2-GGUF@2d9571f8`
  的 `Q4_K_M`，sha `1a25c568…`。

## 雙模型共存（`gufo-35b` + `gufo-27b`）

| 指標 | 值 |
|---|---|
| `gufo-35b` | `:1235`，4×256K，MTP |
| `gufo-27b` | `:1236`，1×256K，DFlash2 |
| GTT used | **68.8 GiB / 112** |
| MemAvailable | 44 GiB |
| 服務 | 兩邊 `/ready` 200、`smoke` 都 PASS、各自請求互不阻塞 |

實際佔用遠低於估算的 111.6 GiB，原因是 KV 採 lazy commit。**112 GiB 足以
讓兩個模型同時常駐**，不需要再提高 GTT。

## reasoning effort 對照（`gufo-35b`，12 題程式化判分）

`halopoint quality gufo-35b low high`，同一組題目、`temperature 0`，只改 `reasoning_effort`。
題型包含單步（算術、trace、JSON、SQL、三段論、單位、字串、MCQ）與有鑑別力的
四題：多步除錯、工具呼叫 JSON、跨工作日排程、**約 22K token 的長上下文檢索**。

| effort | 正確率 | 平均延遲 | 輸出 token | reasoning token |
|---|---:|---:|---:|---:|
| `low` | **12/12** | **1.11 s** | 1,091 | 605 |
| `high` | **12/12** | 1.22 s | 1,328 | 865 |

逐題差異集中在需要較多思考的幾題（`schedule` 3.09 → 3.52 s、`tool-json` 0.91 → 0.80 s、
`retrieve-long` 4.62 → 4.83 s），但**沒有一題從錯變對**。

**判讀**

* 這 12 題（含 22K token 檢索）**都無法區分品質**：兩個 effort 全對。
* `high` 的邊際成本是可測的：**+10% 平均延遲、+22% 輸出 token、+43% reasoning token**。
* 因此**單就本組數據，`low` 是較優的預設**；`high` 的價值只能落在這組題目沒涵蓋的
  尾端情境（多輪工具鏈、長篇程式修改、需要反覆自我檢查的任務），目前無法證實。
* 若要進一步分辨，題目要更接近真實 agent 流量：多輪對話、失敗後重試、跨檔案修改、
  需要輸出 patch 的任務。
* 注意：`reasoning_effort` 是 prompt 的一部分，量測時逐請求覆寫會讓該次前綴快取失效；
  正式服務仍固定為 profile 層級。

## 跨平台對照（2026-12-10，n=2）

同一 repo、同一 profile、同樣參數；兩顆模型同時常駐、`thinking off`、256 output tokens、
同一段 prompt（`prompt_n=0`，前綴命中）。單位 aggregate tok/s。

| 指標 | Strix（GTT 112） | Gorgon（GTT 160） | 差異 |
|---|---:|---:|---:|
| `gufo-35b` C1 | 82.8 / 83.6（83.2） | 86.4 / 86.6（86.5） | +4% |
| `gufo-35b` C2 | 106.7 / 108.3（107.5） | 130.9 / 132.1（131.5） | +22% |
| `gufo-35b` C3 | 136.4 / 126.6（131.5） | 164.6 / 154.2（159.4） | +21% |
| `gufo-35b` C4 | 162.1 / 164.0（163.1） | 194.7 / 196.3（195.5） | +20% |
| `gufo-27b` C1 | 22.8 / 24.3（23.6） | 25.5 / 25.4（25.45） | +8% |

* 記憶體狀態：Strix 共存時 `MemAvailable` ≈ 32 GiB，Gorgon ≈ 97 GiB。
* Strix **單模型**時 35b C4 為 197.5；共存降到 163（並存成本 −18%）。
* C3 的 run-to-run 波動約 6–7%；C1/C2/C4 大多在 3% 以內。

## Gorgon 專屬：4 × 1M context（2026-12-10）

主機覆寫 `~/docker-stacks/config/runtimes.d/gufo-35b.conf`：
`CONTEXT=1048576`、`SESSIONS=4`、`MAX_TOKENS=262144`。KV 名目值 80 GiB，
實測載入時 `state_reserved=58,412 MiB`、`state_mapped=2,904 MiB`（lazy commit）。

| 指標 | 4 × 256K（先前） | **4 × 1M（現在）** |
|---|---:|---:|
| `gufo-35b` C1 | 86.5 | 84.6 |
| C2 | 131.5 | 111.0 |
| C3 | 159.4 | 129.5 |
| C4 | **195.5** | 165.4 |
| 總 context 容量 | 1M tokens | **4M tokens** |
| GTT used | 68.2 GiB | 70.6 GiB |
| MemAvailable | 97 GiB | 98.7 GiB |

取捨：容量 ×4，C4 併發吞吐 −15%，單路（C1）幾乎不變。
若之後以「多路短對話」為主，可切回 4×256K；以「單人長上下文」為主則 4×1M 明顯有利。

其他驗證：

| 項目 | 結果 |
|---|---|
| `/props` | `n_ctx=1048576`、`slots=4`、`max_tokens=262144` |
| LiteLLM | `max_input=1048576`、`max_output=262144` |
| 長上下文 | `prompt_n=288,060`（超過舊 256K）、prefill 105.1 s → 2,740 tok/s |
| `smoke` / `capabilities` | PASS / 4 of 4 |

### 舊紀錄：1 × 1M（已被 4 × 1M 取代）

主機覆寫 `~/docker-stacks/config/runtimes.d/gufo-35b.conf`：
`CONTEXT=1048576`、`SESSIONS=1`、`MAX_TOKENS=262144`。
KV 成本不變（1 × 1,048,576 × 20 KiB = 20 GiB，與原本 4×256K 相同）。

| 項目 | 結果 |
|---|---|
| `/props` | `n_ctx=1048576`、`slots=1`、`max_tokens=262144`、vision=true |
| LiteLLM `model_info` | `max_input_tokens=1048576`、`max_output_tokens=262144` |
| 長上下文實測 | `prompt_n=288,060`（**超過舊 256K 上限**）、prefill 105.1 s → **2,740 tok/s** |
| `smoke` | PASS（`cache_n=51`，94.3 tok/s） |
| `capabilities` | 4/4（tool / required / vision / json） |

> 288K 的 prompt 仍只用到 1M 上限的 28%；KV 是 lazy commit，實際 GTT 佔用沒有跳增。

## Gorgon 專屬：MTP vs DFlash2 A/B（2026-12-16）

同一份 SC117 UD-Q4_K_XL（`a61b6957…`）、同一 Gufo 0.41.0 image、同契約
**4 × 1048576 ctx / max_tokens 262144**、`thinking off`、256 output tokens、
`temperature 0`、前綴全命中；`gufo-27b` 與 `comfyui` 先停止。每組 3 次獨立重啟量測。
兩者的 draft 上限都是 n=7（自適應，每步 1–7）：MTP 由 Qwen4 provider 宣告，
DFlash2 由 drafter 的 block size 8 clamp 至 7。

| profile | 模式 | C1 | C2 | C3 | C4 | 接受率 |
|---|---|---:|---:|---:|---:|---:|
| `gufo-35b` | MTP（內建） | **90.9 / 91.4 / 91.6**（91.3） | **137.3 / 133.6 / 135.7**（135.5） | **172.1 / 170.7 / 171.5**（171.4） | **204.5 / 201.8 / 197.1**（201.1） | **61.8%**（5,022 / 8,129） |
| `gufo-35b-df2` | DFlash2（0.22 GiB drafter） | 86.6 / 87.6 / 87.6（87.3） | 125.4 / 136.5 / 135.8（132.6） | 164.6 / 170.9 / 159.2（164.9） | 185.7 / 183.9 / 192.2（187.3） | 60.8%（5,002 / 8,222） |

DFlash2 為對齊 4×1M，測試期間暫用主機覆寫
`~/docker-stacks/config/runtimes.d/gufo-35b-df2.conf`（`CONTEXT=1048576`、
`SESSIONS=4`、`MAX_TOKENS=262144`）；測完已刪除，profile 回到 repo 的 4×256K。
未加覆寫（4×256K、4 runs）的結果：C1 89.5 / C2 133.3 / C3 167.1 / C4 187.9，
接受率 63.3%（6,807 / 10,760），仍低於同契約 MTP。

**結論**

* **MTP 在 C1–C4 全部較快**：+4.6% / +2.2% / +3.9% / +7.4%（C4 最大）。
* 接受率本次幾乎相同（61.8% vs 60.8%）；Strix 上 DFlash2 接受率較高
  （67% vs 62.5%）的情形沒有在 Gorgon 重現。
* 與 Strix A/B 二相同結論：**DFlash2 不替換 MTP**，`gufo-35b` 維持預設；
  `gufo-35b-df2` 保留為 A/B profile。
* 注意 MTP 與 DFlash2 的每步 draft 數皆為自適應（上限 n=7），不是固定值；
  log 的 `draft_proposed/draft_rounds` 是實際選出的寬度。

## 0.45.0 升級後 A/B：MTP vs DFlash2（Strix Halo，2026-12-26）

Image `ghcr.io/gufo-org/toolboxes/gufo-runtime:0.45.0`（build `3b440f2`）、同一份
SC117 UD-Q4_K_XL（`a61b6957…`）。`gufo-35b`：Strix 既有 profile（512K×6、MTP）；
`gufo-35b-df2`：repo 預設（256K×4、DFlash2 0.22 GiB drafter）。`thinking on`、
256 output tokens、`temperature 0`、前綴全命中（`prompt_n 0`）。量測期間 LiteLLM 暫停、
`/slots` 閒置；MTP 3 次（同一行程）、DFlash2 2 次（切 profile 後新行程）。

| profile | 模式 | C1 | C2 | C3 | C4 | 接受率（weighted） |
|---|---|---:|---:|---:|---:|---:|
| `gufo-35b` | MTP（內建） | **107.1 / 106.1 / 107.1**（106.8） | 166.2 / 167.2 / 167.5（167.0） | **221.9 / 219.5 / 215.8**（219.1） | **269.4 / 265.9 / 264.5**（266.6） | **70.9%**（5,187 / 7,314） |
| `gufo-35b-df2` | DFlash2（0.22 GiB drafter） | 101.1 / 101.4（101.3） | **173.0 / 173.3**（173.2） | 215.0 / 210.6（212.8） | 262.9 / 254.2（258.6） | 60.4%（3,517 / 5,819） |

（接受率＝ gufo completed log 的 `draft_accepted`（合計）/ `draft_proposed`（合計），含 warmup。）

**結論**

* **MTP 在 C1／C3／C4 較快**（+5.4%／+3.0%／+3.1%），DFlash2 只在 C2 微幅領先（+3.7%）。
* **維持 MTP 為預設**（`gufo-35b`）；`gufo-35b-df2` 保留為 A/B profile。
* 0.43.0 沒有重測 benchmark；與 0.41.0 時代 Strix A/B（上文「A/B 二」）相比（趨勢參考）：
  MTP C1 88.9 → 106.8（+20%）、C4 197.8 → 266.6（+35%）；DFlash2 C1 88.0 → 101.3。
* DFlash2 接受率 60.4%，低於 0.41.0 時代 Strix 的 ~67%；0.45 改動了 drafter 的輸入
  （讀 trunk BF16 embedding／Q6_K head、移除 Q8_0 head copy），接受率下降但吞吐仍小勝 C2。

## 0.45.0 升級後 A/B：Gorgon（1M×4，2026-12-27）

Image `ghcr.io/gufo-org/toolboxes/gufo-runtime:0.45.0`（build `3b440f2`）、同一份
SC117 UD-Q4_K_XL（`a61b6957…`）、`4 × 1048576 ctx / MAX_TOKENS 262144`、`thinking on`、
256 output tokens、`temperature 0`、前綴全命中。量測前停 `gufo-27b`、`comfyui`、LiteLLM。
DFlash2 以暫用 host override 對齊 4×1M（`CONTEXT=1048576`、`SESSIONS=4`、
`MAX_TOKENS=262144`、`CACHE_RAM_BYTES=30064771072`）；測完已刪除，profile 回到 repo 4×256K。
每組 3 次量測。

| profile | 模式 | C1 | C2 | C3 | C4 | 接受率（weighted） |
|---|---|---:|---:|---:|---:|---:|
| `gufo-35b` | MTP（內建） | **110.9 / 110.2 / 110.2**（110.4） | 173.2 / 179.0 / 175.8（176.0） | **232.3 / 229.4 / 231.5**（231.1） | **281.2 / 276.4 / 273.9**（277.2） | **70.8%**（5,169 / 7,301） |
| `gufo-35b-df2` | DFlash2（0.22 GiB drafter） | 104.2 / 105.0 / 105.0（104.7） | **179.7 / 181.2 / 180.7**（180.5） | 224.5 / 221.2 / 220.2（222.0） | 274.2 / 266.7 / 265.5（268.8） | 60.6%（5,270 / 8,692） |

**結論**

* 與 Strix 相同：**MTP 在 C1／C3／C4 較快**（+5.4%／+4.1%／+3.1%），DFlash2 只在 C2 微幅領先（+2.6%）。
* 維持 MTP 預設；`gufo-35b-df2` 保留為 A/B profile。
* 前一次 Gorgon A/B（2026-12-16，0.41.0）是 `thinking off`；本次為對齊 Strix 0.45.0 用
  `thinking on` —— 這兩個設定不同，**不可直接與舊 Gorgon 表比**。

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

| 雙模型常駐 | GTT 112/116 GiB 下的實測 |
