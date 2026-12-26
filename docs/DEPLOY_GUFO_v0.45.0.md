# 部署：Gufo v0.45.0 單機（Qwen4-35B-A3B / Qwen3.8-27B）

> 2026-12-26：**Strix 已升級並驗證**；2026-12-27：**Gorgon 也已升級並驗證**（build `3b440f2`）。
> Image：`ghcr.io/gufo-org/toolboxes/gufo-runtime:0.45.0`（digest `1a01863b…`）。
> 0.43.0 時代的部署細節（拓撲、參數、快取、管理指令）見
> [DEPLOY_GUFO_v0.43.0.md](DEPLOY_GUFO_v0.43.0.md)（歷史文件）；
> 平台覆寫見 [PLATFORM_OVERRIDES.md](PLATFORM_OVERRIDES.md)。

## 與 0.43.0 的差異（0.44.0 + 0.45.0）

- **不需改動任何旗標／設定**：`--sessions`、`--context`、`--max-tokens`、`--speculative`、
  `--cache-ram-bytes`、`--cache-disk-bytes`、`--cache-disk-max-age`、`--max-request-bytes`
  的名稱與語意不變；4 個 profile 只改 `IMAGE=` tag（`runtimes.d/*.conf`）。
- 相關效能修正（官方 release notes）：
  - 0.44.0：Qwen4 35B-A3B 超長 context prefill（512K +13%、1M +32%）；取樣解碼（top-k 關閉）快 22–30%。
  - 0.45.0：Qwen4 35B-A3B prefill/decode 再提升（官方 with DFlash2 表：4K–32K prefill +9–11%、
    512K +14%、976K +35%）；**Qwen4 MTP verify/decode 在 Strix Halo 上加速**；
    Qwen3.8 27B 大致持平；47 個 bug fixes。
- Breaking changes 本部署未踩到：0.44 TP 控制流量預設 RDMA（只影響兩機 TP）、benchmark 檔格式；
  0.45 Loom packages 拒收無法履行的 request options、Qwen3-TTS 串流預設改動
  （我們用 GGUF profile，沒用 Loom／TTS）。
- 0.45 的 `--mtp-model` 自動判定（未帶 `--speculative` 時）不影響本部署：renderer 一律帶 `--speculative`。

## 升級步驟（2026-12-26，Strix）

1. 備份：`~/docker-stacks/backups/20261226-gufo-0.45.0/`（舊 compose、`runtimes.d` 4 檔、
   host overrides、git HEAD）。
2. `runtimes.d/*.conf` 4 個 profile 的 `IMAGE=` → `…gufo-runtime:0.45.0`；
   `docker pull ghcr.io/gufo-org/toolboxes/gufo-runtime:0.45.0`（digest `1a01863b…`，
   build `3b440f2`）。
3. `halopoint render gufo-35b` → `halopoint restart gufo-35b`（`/ready` 64 s）。
4. 驗證：`/props` `build_info` = `0.45.0 (3b440f2)`；`halopoint smoke gufo-35b` PASS
   （cache_n 51）；`halopoint litellm test gufo-35b` 正確 key 0.12 s → `model=gufo-35b`、
   錯 key 401；log 無 warning/error。
5. `gufo-27b` 也改 0.45.0：短暫 `halopoint use gufo-27b`（先停 35b）→ build 0.45.0、
   smoke PASS（cold 36.5 / warm 42.7 tok/s、cache 命中 81）→ 停 27b、還原 `gufo-35b`
   （Strix 依維護者決定**不同步常駐 27b**）。
6. **注意**：`halopoint use gufo-27b` 不會自動停掉執行中的 `gufo-35b-df2`
   （27b 是 `MODE=shared`）—— 切 profile 要先 `halopoint stop <舊>`。
7. 還原 LiteLLM：`halopoint litellm start` → health（healthy: gufo-35b／aeon／bbu；
   27b 未跑 → unhealthy）、`/v1/models` 4 alias、litellm test OK、log 零 error。
8. 回滾：`git revert` 本次 commit（或還原備份的 `runtimes.d`）→ `halopoint restart gufo-35b`。
   **注意**：舊的 0.43.0 image 與 litellm 1.114.1 image 已於 2026-12-26 清除；回滾前需重新 pull，
   pull 卡住時可從其他機器傳輸（`docker save | ssh ... docker load`）。

## Gorgon 升級（2026-12-27）

1. Repo 已同步到 Strix 的 0.45.0 commit → 4 個 profile 的 tag 已是 0.45.0。
2. Image 取得：Gorgon → ghcr.io 的 pull 卡住（12 分鐘只 1 層 `Pull complete`、23 層
   `Download complete` 後未 extract）→ 砍掉，改由 Strix 串流：
   `docker save ghcr.io/gufo-org/toolboxes/gufo-runtime:0.45.0 | ssh eye@192.168.23.207 "docker load"`
   （SSH 金鑰為 2026-12-26 建的那把）；load 後 `RepoDigests` 同 digest `1a01863b…`。
3. 停 `gufo-27b`、`gufo-35b` → `halopoint use gufo-35b`（1M×4）→ `halopoint use gufo-27b`；
   兩者 `/props` = 0.45.0 (3b440f2)，27b smoke PASS（44.4 / 45.3 tok/s）。
4. A/B：停 `gufo-27b`＋`comfyui`＋LiteLLM → MTP ×3 → 暫寫 `gufo-35b-df2` host override
   （`CONTEXT=1048576`、`SESSIONS=4`、`MAX_TOKENS=262144`、`CACHE_RAM_BYTES=30064771072`）→
   `halopoint use gufo-35b-df2` → DFlash2 ×3 → 刪 override、`use gufo-35b`、`use gufo-27b`、
   `start comfyui`、`litellm start`。
5. **注意**：`halopoint use gufo-35b` 不會自動停 `gufo-35b-df2` 容器（shared 的 `use` 不停
   exclusive）→ 手動 `halopoint stop gufo-35b-df2`。本次已停，`docker ps` 只剩
   35b／27b／litellm／comfyui。
6. 最終驗證：healthy = gufo-35b／gufo-27b／aeon／bbu（四條全 healthy）；
   `litellm test gufo-35b` 0.05 s → OK；comfyui :8188 → 200。

## 效能對照（0.45.0，Strix，乾淨窗口）

| profile | 模式 | C1 | C2 | C3 | C4 | 接受率（weighted） |
|---|---|---:|---:|---:|---:|---:|
| `gufo-35b` | MTP（內建） | **106.8** | 167.0 | **219.1** | **266.6** | **70.9%**（5,187 / 7,314） |
| `gufo-35b-df2` | DFlash2（0.22 GiB drafter） | 101.3 | **173.2** | 212.8 | 258.6 | 60.4%（3,517 / 5,819） |

（值為數次量測平均；MTP 3 次、DFlash2 2 次。詳細逐次數字與條件見 [BENCHMARKS.md](BENCHMARKS.md)。）

- MTP 在 C1／C3／C4 較快（+5.4%／+3.0%／+3.1%），DFlash2 只在 C2 微幅領先（+3.7%）。
- **結論：沿用 MTP 為預設**（`gufo-35b`）；`gufo-35b-df2` 仍為 A/B profile。
- 0.43.0 沒有重測 benchmark；與 0.41.0 時代 Strix A/B 相比（趨勢參考，跨版本）：
  MTP C1 88.9 → 106.8（+20%）、C4 197.8 → 266.6（+35%）。
- 量測干擾：bench 期間 hermes 曾以 LiteLLM 送來 120K-token 請求，使兩次 bench 失真
  （C1 掉到 43）；暫停 LiteLLM 後的乾淨窗口才採用。量測前後要檢查 gufo log，
  確認窗口內只有 bench 自己的 276-byte POST。
- DFlash2 的接受率 60.4%，低於 0.41.0 時代 Strix 的 ~67%（0.45 將 drafter 改讀 trunk 的
  BF16 embedding／Q6_K head、移除 Q8_0 head copy 等），吞吐增益未抵過 MTP。

### Gorgon（1M×4 對齊，2026-12-27）

| profile | 模式 | C1 | C2 | C3 | C4 | 接受率（weighted） |
|---|---|---:|---:|---:|---:|---:|
| `gufo-35b` | MTP（內建） | **110.4** | 176.0 | **231.1** | **277.2** | **70.8%**（5,169 / 7,301） |
| `gufo-35b-df2` | DFlash2 | 104.7 | **180.5** | 222.0 | 268.8 | 60.6%（5,270 / 8,692） |

- 同 Strix 結論：MTP 在 C1／C3／C4 較快（+5.4%／+4.1%／+3.1%），DFlash2 只在 C2 微幅領先（+2.6%）。
- 前一次 Gorgon A/B（2026-12-16）是 Gufo 0.41.0、`thinking off`；本次為對齊 Strix 0.45.0 用
  `thinking on`，兩者不可直接比。逐次數字見 [BENCHMARKS.md](BENCHMARKS.md)。
