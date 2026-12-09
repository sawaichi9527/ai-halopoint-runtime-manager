# 模型：Qwen4-35B-A3B abliterated（SC117 UD-Q4_K_XL）

## 為什麼不是官方 `gufo model install`

`gufo model install qwen4-35b-a3b-q4` 會 pin 官方 revision、下載官方權重並驗 SHA-256。
它**不會**接受去審查（abliterated）版本，而且會覆蓋同目錄內容。所以本專案自己管理模型：

* 下載：`halopoint models download <profile>`（HF resolve URL，支援續傳）
* 驗證：`halopoint models verify`（對 `models.lock`）

## 來源與改動範圍

`SC117/Qwen4-35B-A3B-abliterated-UD-GGUF`（Apache-2.0）

* 直接從 `unsloth/Qwen4-35B-A3B-GGUF` 做 tensor transplant。
* 只改 **78 / 912** 個張量：L8–L33 的 `ssm_out`、`attn_output`、`ffn_down`（含 6,656 個 routed experts）。
* 其餘 **834** 個張量與官方**逐位元組相同**（blake2b 稽核）。
* 改動後用 Unsloth 官方 imatrix 重新量化回原本的每層 GGML 型別（大小差 ±0 B）。

## 雙分片結構（不可分離）

| 檔案 | 內容 | 大小 |
|---|---|---:|
| `…-00001-of-00002.gguf` | 主權重（含 `blk.40` MTP 頭） | 23.02 GiB |
| `…-00002-of-00002.gguf` | per-layer n-gram (PLE) 表，IQ4_NL | 10.73 GiB |
| `mmproj-BF16.gguf` | 影像投影 | 0.84 GiB |

* Gufo 只需 `--model` 指到 shard 1，會**自己找**同目錄的 shard 2（靠 GGUF header 的 `split.no/count`）。
* **不能改路徑、不能改名、不能只放一片**：少了 shard 2 不是降級，是起不來。
* PLE 表完全未被 abliteration 或 MTP 更新改動。
* Q4_K_XL 與 Q4_K_M 的 **shard 2 是同一顆表**（sha256 都是 `419b9385…`），換量級時不必重下。

## 為什麼是 Q4_K_XL，不是 Q4_K_M

Gufo 的 Qwen4 provider 在 `src/models/qwen4_35b_a3b/probe.cpp` 有硬性檢查：

```text
architecture == "qwen4exp" 且 embedding_length == 2048
trunk 的 ffn_gate_exps / ffn_up_exps / ffn_down_exps 必須是
Q4_K、Q5_K、Q6_K、Q5_1 或 Q8_0 之一
```

實測本機兩個 Q4_K_M 檔案的 expert 張量型別：

| 檔案 | expert 型別 | 結果 |
|---|---|---|
| SC117 abliterated UD-Q4_K_M | `IQ4_XS 16 / Q4_K 48 / Q5_K 51 / Q6_K 8` | ❌ 16 個 IQ4_XS |
| unsloth 官方 UD-Q4_K_M | `IQ4_XS 16 / Q4_K 48 / Q5_K 51 / Q6_K 8` | ❌ 同上 |
| SC117 abliterated **UD-Q4_K_XL** | `Q4_K 48 / Q5_K 51 / Q6_K 24` | ✅ 全部允許 |

所以 `No text provider found for model architecture` 不是檔案損壞，而是**量化型別不被支援**。
Gufo 官方也只在 `UD-Q4_K_XL` 與 `UD-Q8_K_XL` 上做量測。

## MTP 時間線（重要）

| 日期 | 事件 |
|---|---|
| 2026-12-04 | SC117 建立 repo |
| **2026-12-07** | Qwen 官方更新 Qwen4 MTP 權重；SC117 以 in-place `blk.40.*` graft 同步全部 shard1（30/30，±0 B） |
| 2026-12-09 | repo 最後更新 |

因此 **shard1 必須是 2026-12-07 之後的版本**。判斷方式只有一個：sha256。

| 檔案 | 正確 sha256 |
|---|---|
| shard1（Q4_K_XL） | `a61b69570bf33ed81ba1b6c43e634df5c3c89bcb9ac954b3b2c5f81b2060eb7d` |
| shard2（Q4_K_M 與 Q4_K_XL 共用） | `419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4` |
| mmproj | `db3ccef727493272bd338ca87a3e186caaf5fe442118de1c561f7e07ac15a70e` |

> 2026-12-05 下載的舊 Q4_K_M 檔 sha256 是 `2289d497…`，且**沒有**新的 MTP。
> 本專案改用 Q4_K_XL 並重新下載 shard1，而不是套 SC117 的 delta patch。

## 取得

```bash
halopoint models list
halopoint models download gufo-35b    # shard1 + shard2 + mmproj
halopoint models verify
```

DFlash2（只有 `gufo-35b-df2` 需要，0.22 GiB）：

```bash
halopoint models download gufo-35b-df2
# 下載後把 models.lock 內 drafter 那行取消註解
```

## 更新到新版

1. 從 HF API 取得新檔的 sha256（LFS `oid`）。
2. 更新 `models.lock`（先不改模型檔）。
3. `halopoint models verify` 會失敗 → 刪掉舊檔或 `.part` 後重新 `download`。
4. 重新 `verify`，通過才 `halopoint use`。

**不要**只改 `models.lock` 去配合舊檔——那等於放棄驗證。

## 風險

| 項目 | 說明 |
|---|---|
| 非官方 pin | 不走 Gufo 的 revision/SHA 校驗，改由 `models.lock` 負責 |
| DFlash2 接受率 | drafter 以官方權重訓練；套在 abliterated 上接受率可能下降，需 A/B |
| 換 PLE 精度 | Q4_K_XL 內建 IQ4_NL；換 Q5_1/Q8_0 要改 split 標記並重算記憶體 |
| Vision | 需要 `--mmproj`；純文字 client 不受影響 |
