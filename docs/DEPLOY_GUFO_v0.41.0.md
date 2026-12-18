# 部署：Gufo v0.41.0 單機（Qwen4-35B-A3B）

> **歷史文件**：此文件記錄 Gufo v0.41.0 時代的部署。現行版本與參數見
> [DEPLOY_GUFO_v0.43.0.md](DEPLOY_GUFO_v0.43.0.md) 與 [PLATFORM_OVERRIDES.md](PLATFORM_OVERRIDES.md)。

## 拓撲

```
單機（Strix Halo 128 GB / Gorgon Halo 192 GB）
  Gufo 容器（gufo-runtime:0.41.0）
    /models  ←  /mnt/m88/halopoint_models            (ro)
    /cache   ←  ~/docker-stacks/halopoint-<profile>/cache
    :8080    →  <HOST_LAN_IP>:1235
  客戶端（hermes-agent / opencode / dsh）：OpenAI 相容 API
```

**沒有 cluster、沒有多節點、沒有分散式。** 一進程一模型；要換模型就是換 profile。

兩台 Halo 另有 tailnet 入口：`tailscale serve` 把 Strix
`100.88.111.217:1235` 轉發到 `192.168.23.217:1235`、Gorgon
`100.88.111.207:1235` 轉發到 `192.168.23.207:1235`，LiteLLM 仍只綁
`HOST_LAN_IP`，只有 tailnet 內裝置可連，沒有 Funnel。見 [TAILSCALE.md](TAILSCALE.md)。

## 檔案落點

| 內容 | 路徑 |
|---|---|
| repo | `~/workspace/ai-halopoint-runtime-manager` |
| CLI | `~/bin/halopoint` → repo `bin/halopoint` |
| 主機設定 | `~/docker-stacks/config/halopoint.env`（600，不進 git） |
| 模型 | `/mnt/m88/halopoint_models/<model>/`（nvme0，冷資料） |
| stack（compose + .env + cache） | `~/docker-stacks/halopoint-<profile>/`（nvme1） |
| log | `~/docker-stacks/logs/halopoint-<profile>/` |

## 日常指令

```bash
halopoint list
halopoint use gufo-35b      # 等到 /ready 才返回
halopoint status
halopoint smoke                    # 兩次請求，看 cache_n
halopoint logs
halopoint stop
```

`use` 會先做 preflight：port 是否被佔用、`MemAvailable` 與 GTT 是否足夠、
模型是否存在且通過 `models.lock`、其他 profile 是否在跑（會先停掉）。

## 主機專屬覆寫（per-host override）

repo 的 `runtimes.d/*.conf` 是所有主機共用的基準。若某台機器要不同設定（例如
Gorgon Halo 記憶體更大），**不要改 repo**，改用主機專屬覆寫：

```bash
# 這台主機專用，不進 git
mkdir -p ~/docker-stacks/config/runtimes.d
$EDITOR ~/docker-stacks/config/runtimes.d/gufo-35b.conf
```

覆寫檔會在 repo 的 profile **之後**被 source，只需寫要覆蓋的欄位：

```bash
CONTEXT="1048576"
SESSIONS="1"
MAX_TOKENS="262144"
```

`halopoint litellm render` 也會讀這份覆寫，所以 LiteLLM 宣告的
`max_input_tokens` / `max_output_tokens` 會跟著該主機的實際設定走，不會出現
「服務是 256K、LiteLLM 說 1M」的不一致。

目前兩台的差異：

| 項目 | Strix（repo 預設） | Gorgon（本機覆寫） |
|---|---|---|
| `gufo-35b` context × sessions | 4 × 256K | **4 × 1M** |
| `gufo-35b` 輸出上限 | 65,536 | **262,144** |
| KV 成本 | 20 GiB | **80 GiB**（1M × 20 KiB × 4，lazy commit；實測 reserved 57 GiB） |
| C4 併發吞吐 | 163 tok/s | 165 tok/s（4×256K 時為 195） |

## 每個 profile 可獨立調整的參數

`runtimes.d/*.conf` 是**一條 profile 一個檔案**，`hp_render_compose` 只讀該檔案的値，
不存在「兩條模型共用參數」。目前 `gufo-35b` 與 `gufo-27b` 的値大多相同是巧合，不是耦合。

| 參數 | 影響 | 目前 35b / 27b |
|---|---|---|
| `CONTEXT` | 每請求可用 token（輸入+輸出共用） | 262144 / 262144 |
| `MAX_TOKENS` | 伺服器端預設輸出上限（Gufo `-n`） | 65536 / 65536 |
| `SESSIONS` | 同時計算的請求數 | 4 / 1 |
| `REASONING_EFFORT` | 思考強度（prompt 的一部分，改了會破前綴快取） | low / xhigh |
| `SPECULATIVE` + `DFLASH_FILE` | 投機解碼 | mtp / dflash2 |
| `CACHE_RAM_BYTES` / `CACHE_DISK_BYTES` | 快取預算 | 8 GiB / 32 GiB ｜ 8 GiB / 16 GiB |
| `MAX_CONNECTIONS` / `MAX_PENDING` | HTTP 併發與佇列 | 64 / 24 ｜ 32 / 16 |
| `PORT` / `BIND_ADDR` | 只綁 loopback | 1934 / 1935 |
| `MODEL_SUBDIR` / `MODEL_FILE` / `MMPROJ_FILE` | 權重 | Qwen4 ｜ Qwen3.8 |
| `MODE` | shared / exclusive | 皆 shared |
| `KV_KIB_PER_TOKEN` | 記憶體估算 | 20 ｜ 64 |

獨立調整（例：把 27B 的輸出上限降成 32768）：

```bash
# 只改 runtimes.d/gufo-27b.conf 的 MAX_TOKENS="32768"
halopoint restart gufo-27b        # 只重啟這一條，35b 不受影響
```

唯一共用的是主機層 `~/docker-stacks/config/halopoint.env`
（`HOST_LAN_IP`、`MODEL_ROOT`、`STACK_ROOT`、`VIDEO_GID`、`RENDER_GID`、預設 profile）——
這些本來就該全機一致。

## Profile 參數

| 參數 | 值 | 理由 |
|---|---|---|
| image | `0.41.0` | 不用 `latest`；0.41.0 才為 Qwen4 加入 DFlash2，並修掉兩個長上下文 bug |
| `--sessions` | 4 | 同時計算的請求數；**每個 session 各佔一份完整 context** |
| `--context` | 262144 | 每請求 256K；不是全域池 |
| `--speculative` | `mtp` / `dflash2` | mtp 用模型內建頭（已同步 2026-12-07）；dflash2 需 0.22 GiB drafter |
| `--reasoning-effort` | 35b=`high`、27b=`xhigh` | Qwen4 只有 `low`/`high`/`xhigh`（`medium` 會映射成 `high`）；27B 的 chat template 預設就是 `xhigh`。**固定**；逐請求變動會讓前綴快取全失效 |
| `--cache-ram-bytes` | 4 GiB | 必須明設，否則自動吃「可用 RAM 一半、上限 32 GiB」 |
| `--cache-disk` | 32 GiB | 重啟後前綴還原；**一個目錄只能給一個 server** |
| `--max-pending` | 24 | 佇列滿回 429，讓上游 failover |
| `--stall-timeout-ms` | 120000 | GPU hang 轉成 `device_lost` 退出，交給 restart policy |
| container restart | `on-failure:3` | GPU hang 會自動救；主機重開不會自己起來（手動管理） |

## 記憶體預算（128 GB 機種）

單模型（worker）：

| 項目 | GiB |
|---|---:|
| 權重（shard1 23.02 + shard2 10.73） | 33.75 |
| mmproj | 0.84 |
| KV（4 × 256K × 20 KiB） | 20.00 |
| RAM 快取（8 GiB，覆蓋完整 256K） | 8.00 |
| 系統餘裕 | 8.00 |
| **合計** | **≈ 70.6** |
| GTT 可用（本機目前） | 100 |

兩模型常駐（`gufo-35b` + `gufo-27b`，各 1×/4×256K）：

| 項目 | GiB |
|---|---:|
| worker：33.75 + 0.84 + KV 20 + cache 8 | 62.59 |
| architect：16.18 + 0.87 + KV 16 + cache 8 | 41.05 |
| 系統餘裕 | 8.00 |
| **合計** | **≈ 111.6** |
| GTT（2026-12-09 已設 112） | 112 → **餘裕僅 0.4** |

> 估算偏保守（實測 worker idle 只佔 GTT 38.2 GiB，KV 是 lazy commit）。若兩條一起
> 起來時真的不足，先降 architect 的 `CACHE_RAM_BYTES` 到 6 GiB（省 2 GiB），
> 仍不足再把 GTT 提到 116（`amdgpu.gttsize=118784 ttm.pages_limit=30408704`）。

## 記憶體模型（2026-12-10 實測校正）

上面的表格是**規劃用**的總和，實測後發現必須分成兩本帳：

| 位置 | 內容 | 兩模型實測 |
|---|---|---|
| **GTT** | 權重 + mmproj + drafter + 引擎工作緩衝（scratch） | **68.0 GiB**（權重 51.6 + scratch ≈16.4） |
| **host RAM** | KV（lazy commit）+ `cache-ram` + OS | 隨 prompt 長度成長 |

驗證方式：對 `gufo-27b` 送一個 104,898 token 的 prompt，
**GTT 完全沒變（68.0 → 68.1 GiB），但 `MemAvailable` 少了 5.3 GiB**。
也就是 KV 進的是 host 記憶體，不是 GTT（引擎回報 `state_reserved=16 GiB`、
`state_mapped=0`、`state_outstanding=14 GiB`）。

因此：

* **GTT 預算**只看「權重 + mmproj + drafter + scratch」，
  `halopoint use` 現在用 `hp_estimate_gpu_mib` 單獨檢查（每人 scratch 約 6 GiB）。
* **host 預算**看「KV + cache-ram + OS」，
  對比 `MemAvailable`；shared profile 不足時只警告（KV 尚未 commit）。
* 舊版把 KV／cache／OS 都加進 GTT 需求，會高估約 40 GiB，已修正。

> Gufo **不支援 KV cache 量化**（沒有 llama.cpp 的 `-ctk/-ctv`），所以 KV 一律以
> f16 計算：Qwen4 20 KiB/token、Qwen3.8-27B 64 KiB/token。
> `--cache-ram-bytes` 太小會在啟動時出現 `ram_budget_below_context`：
> 256K context 實測需要 **約 6.7 GiB** 的 checkpoint 預算，所以設 8 GiB。

`halopoint use` 會用同一套公式算一次，不足就**拒絕啟動**並列出缺口。

## 分階段上線

| 階段 | 動作 | 驗收 |
|---|---|---|
| P1 | `use`（先確認 4×256K 能載入） | 無 OOM、`/ready` 200 |
| P2 | `smoke` 兩次 | 第二次 `cache_n > 0` |
| P3 | `bench` | C1/C4 tok/s 有紀錄 |
| P4 | 滿載觀察 30 分鐘 | `/slots` 無長期等待、`MemAvailable` 不低於 2 GiB |

## 觀測端點

| 端點 | 用途 |
|---|---|
| `GET /ready` | 模型可服務（載入中所有路由回 503） |
| `GET /health` | 行程活著 |
| `GET /props` | 實際 ctx / sessions / 版本 |
| `GET /slots` | 每個 session 在做什麼 |
| `GET /metrics` | Prometheus：吞吐、佇列、快取命中、投機接受率 |

## 疑難排解

| 症狀 | 處理 |
|---|---|
| 容器啟動即退出，`unknown option` | 0.40.0 起 CLI 嚴格解析；比對版本與旗標 |
| `503 device_lost`，exit 75 | GPU 重置；`on-failure` 會重啟，持續發生請看 `dmesg` |
| `503 insufficient_memory` | 可用 RAM 太低；下修 `CONTEXT`／`SESSIONS`／`CACHE_RAM_BYTES` |
| `507 insufficient_memory_permanent` | prompt 永遠塞不進 context，調降 `--context` |
| `429` | 佇列滿（`--max-pending`），設計行為 |
| 第二輪仍很慢、`cache_n≈0` | 前綴被破壞：tools 順序、system prompt、reasoning effort |
| 讀不到 GPU | 不在 `video`/`render` 群組；或 compose 用了群組「名稱」而非 GID |
| 掛載後模型不見 | `/mnt/m88` 未掛載；compose 已設 `create_host_path: false` 會直接報錯 |

## 安全

* Gufo **沒有認證、會忽略 API key**。因此只綁 `HOST_LAN_IP:1235`，不要 `0.0.0.0`。
* 要給更多機器用，前面放反向代理（TLS + 存取控制 + 速率限制）或走 SSH 通道。
* 兩台 Halo 的跨網段入口是 Tailscale（tailnet only，無 Funnel），不改綁定、不開 `0.0.0.0`；見 [TAILSCALE.md](TAILSCALE.md)。
* 本專案不做開機常駐：沒有 systemd unit，重開機後由使用者手動 `halopoint use`。
