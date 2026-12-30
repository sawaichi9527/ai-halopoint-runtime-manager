# LiteLLM 入口層（Phase 2）

## 為什麼有這一層

Gufo **沒有認證**，而且一次只能服務一個模型。要同時提供
`gufo-35b` 與 `gufo-27b`、又要保護端點、還要在故障時改走備援，
就需要一個閘道。LiteLLM 同時解決三件事：**Bearer key**、**多模型別名**、**有順序的 fallback**。

## 架構

```text
clients ──► LiteLLM 192.168.23.217:1235  (API + /ui)
              │
              ├─ gufo-35b   127.0.0.1:1934   本機 Qwen4-35B-A3B（4×256K, MTP）
              ├─ gufo-27b   127.0.0.1:1935   本機 Qwen3.8-27B（1×256K, DFlash2）
              ├─ aeon       192.168.23.215:1234   GB10 叢集（model id `aeon`，1M ctx）
              └─ bbu        192.168.23.161:1234   小算力（model id 是完整 gguf 路徑）
```

**Gufo 只綁 loopback**，對外只剩 LiteLLM。客戶端的 `base_url` 仍是
`http://192.168.23.217:1235/v1`，與 Phase 1 相同。

兩台 Halo 各另有 tailnet 入口：LiteLLM 仍只綁各台的 `HOST_LAN_IP:1235`，由
`tailscale serve --tcp=1235` 轉發到 Strix `100.88.111.217:1235`、
Gorgon `100.88.111.207:1235`（tailnet only，無 Funnel）。
詳見 [TAILSCALE.md](TAILSCALE.md)。

## 版本

- Image（兩台同 digest）：`docker.litellm.ai/berriai/litellm@sha256:3da50b8ad7c69c7188b1da1bde3c42f0b60d87abdf4d931a374e916dfc041c31`
  （LiteLLM **1.116.0**，2026-12-30 由 1.115.1 升級；這是 OCI index digest；linux/amd64 manifest 為 `afa95922…`）。
- 既有 `config.yaml`、`litellm.env`、compose 參數不變；只更新 image digest（`scripts/hp-litellm.sh` 第 26 行預設值）。
- 升級動機（2026-12-30）：上游 1.116.0 於 2026-12-29 23:57 UTC（台北 12-30 07:57）發布，PyPI latest 亦為 1.116.0。
  1.117.0-rc.1 是 prerelease（不採用）；同日另有 LTS 分支 1.108.36（7 PR／3 fixes），與 1.115.x 線無關、不動。
  - 1.116.0 release notes 有 1 條 `security(proxy)` 修正（#59546）與 10 個標 `!` 的 breaking 變更
    （spend accounting、MCP hub、Terraform、cost 計算、proxy model update 等）；本部署只用
    basic OpenAI 相容 chat、fallback、`max_parallel_requests`，未使用 MCP／Terraform／Supabase／Vertex，未踩到。
  - 沒有新增 GitHub security advisory（最新仍是 12-18 那批，1.114.1 已修）；
    仍存在 GHSA-mpqq-3cc5-fgh2（low、無 patched 版本）。
- 1.116.0 升級注意：
  - 新增 1 個 migration `20261220000200_memory_text_index`，兩台重啟時由 prisma migrate deploy 自動套用（全部成功）。
  - 註：`docker manifest inspect --verbose` 顯示的是 linux/amd64 platform manifest digest（`sha256:afa959…`）；
    本 repo pin 的是 `docker buildx imagetools inspect` 的 top-level OCI index digest（= RepoDigests，`sha256:3da50b8a…`）。
- **影像取得方式**：Strix 直接 `docker pull`（PULL_RC=0）；Gorgon 依既有經驗不走 registry，
  直接由 Strix `docker save`（565,710,848 B）→ `scp` → `docker load`，md5 雙端一致（`7592fbf3…`）；
  load 後 RepoDigests 為相同 index digest `3da50b8a…`。兩端 tar 已清除。
  （Strix → Gorgon 的 SSH 金鑰沿用 2026-12-26 建立的那把：Strix `~/.ssh/id_ed25519` 已在 Gorgon authorized_keys。）
- 升級前備份（兩台同目錄名 `~/docker-stacks/backups/20261230-litellm-1.116.0/`）：
  Strix `litellm-db.sql.gz` 48,151,799 B、Gorgon 39,335,171 B，皆 gzip 驗證通過＋舊 compose／config／script／git-head。
- 升級後驗證（2026-12-30）：
  - **Strix**：容器內 `litellm 1.116.0`；healthy = gufo-35b／aeon／bbu；gufo-27b 刻意未跑 → unhealthy；
    `halopoint litellm test gufo-35b` 0.16 s → `model=gufo-35b`、gufo-27b 2.67 s → `model=aeon`（fallback 正常）；
    錯 key 401。DB row counts 升級前後一致（verification_tokens 1、users 1、spend_logs 94513→94547，增量為健康檢查）；
    log 零 error。
  - **Gorgon**：容器內 `litellm 1.116.0`；**四條**後端全 healthy（gufo-35b／gufo-27b／aeon／bbu）；
    `halopoint litellm test` 35b 0.16 s、27b 0.41 s 皆正確、錯 key 401；
    DB row counts 不變（verification_tokens 0、users 0、spend_logs 70876→70888）；log 零 error。
- 重開機後驗證（2026-12-30；使用者執行 `halopoint service down → reboot → halopoint service up`）：
  - Strix：`litellm 1.116.0`、healthy = gufo-35b／aeon／bbu（gufo-27b 刻意未跑 → unhealthy）、
    `litellm test` 35b 0.29 s → gufo-35b、27b 2.60 s → aeon；log 零 error。
  - Gorgon：`litellm 1.116.0`、四條後端全 healthy；`litellm test` 35b 0.16 s、27b 0.32 s；log 零 error。
  - 兩台 tailnet 對向 `/health/liveliness` 均 200；`tailscaled` active；`/v1/models` 皆 4 個 alias。
- 舊 image 清除（2026-12-30，使用者同意）：兩台 `docker.litellm.ai/berriai/litellm:1.115.1`
  （`77a58296…`）已 `docker rmi`，現役只剩 1.116.0（`3da50b8a…`）與 gufo 0.45.0；回滾需重新 pull
  （Gorgon 可再走 Strix `docker save/scp/load`）。其他未關聯的舊 image 未動。
- 歷史（1.115.1，2026-12-26）：`…@sha256:77a58296…`（1.114.1 升級）；1.115.x 的
  migration（`20261210090000_organization_budget_email`）與 1.115.1 的 PgBouncer sidecar 注意事項皆已完成／不受影響；
  2026-12-16～18 的 advisory 批次（含 9.9／9.8 critical）1.114.1 已全修；
  Gorgon 當時的 registry pull 路徑不穩，也是經 Strix `docker save/scp/load` 傳輸。
  詳見 git 歷史（commit `bce9231`、`72f4824`、`27c9012`、`28c18e5`）。
- 歷史（1.114.1，2026-12-19）：
  - 1.113.7/1.114.1 起 client 的 `Content-Type` 需與 body 一致（JSON 用
    `application/json`），否則 key 檢查可能回 401/403。
  - 官方 Docker image 已含 `meteorjson`；只有 pip 安裝才需 `litellm[proxy]`。
  - 新可選參數（本部署未啟用）：`stream_ttft_timeout`、
    `--reset_pipelined_requests`、`use_spend_logs_ledger`、`user_url_*`（MCP 用）。

## 金鑰與資料庫

| 檔案／服務 | 說明 |
|---|---|
| `~/docker-stacks/config/litellm.env` | 600，不進 git；master key、salt、PG 密碼、兩個後端金鑰（aeon、bbu） |
| `halopoint-litellm-db` | `postgres:16`，只綁 `127.0.0.1:5433` |
| Admin UI | `http://192.168.23.217:1235/ui`，用 master key 登入 |

有了 Postgres，UI 可以**新增／撤銷每人一把的 virtual key** 並看用量
（prompt/completion tokens、延遲、估算費用）。不要 DB 也能跑，但只能共用一把 key。

`LITELLM_SALT_KEY` 一旦設定就**不要改**——它用來加密 DB 裡的金鑰，換了舊 key 會解不開。

## 驗證（2026-12-10 初版；後端集合於 2026-12-11 更新）

| 檢查 | 結果 |
|---|---|
| `/health` | 200；healthy = `gufo-35b`、`gufo-27b`、`aeon`、`bbu` |
| 錯 key | **401**（0.01 s） |
| 正確 key + `model=gufo-35b` | 200，`model=gufo-35b`，0.30 s |
| 正確 key + `model=gufo-27b` | 200，`model=gufo-27b`，0.76 s |
| `GET /v1/models` | `gufo-35b, gufo-27b, aeon, bbu` |
| `/ui` | 307（導向登入） |
| **fallback**：停掉 `gufo-35b` | 同一個請求 → **`model=aeon`**，3.41 s |
| **恢復**：重啟 `gufo-35b` 後 20 s | 回到 **`model=gufo-35b`**，0.30 s |

## 移除同機 LM Studio 後的驗證（2026-12-11）

| 檢查 | Strix | Gorgon |
|---|---|---|
| `/health` | 200；healthy = `gufo-35b`、`gufo-27b`、`aeon`、`bbu`；unhealthy 空 | 同左 |
| `GET /v1/models` | `gufo-35b, gufo-27b, aeon, bbu` | 同左 |
| `halopoint litellm test gufo-35b` | — | 錯 key 401、正確 key `model=gufo-35b`（0.15 s） |
| LM Studio 探測 | — | 重啟前最後一次 10:09:43；之後 75 秒 0 次（原本每 30 秒一次） |

## 指令

```bash
halopoint litellm start      # 渲染 + 起 postgres 與 litellm，等 /health 200
halopoint litellm status     # 容器、/health、各後端 /ready
halopoint litellm test gufo-35b   # 錯 key → 401、正確 key → 200
halopoint litellm logs
halopoint litellm stop       # 保留 pgdata
```

## 重啟策略（重要）

LiteLLM 與 Postgres 都是 **`restart: "no"`**：開機或 Docker 重啟時**不會**自動起來。

理由：只讓入口自己起來、後端（Gufo）卻不在，客戶端會被**靜默地**導向 `aeon`，
看起來「有服務」但其實不是本機模型。寧可整組都不在，讓你明確知道要跑
`halopoint service up`。

Gufo 端維持 `on-failure:3`（GPU hang 會自癒，但重開機不會自己起來）。

## fallback 行為（依主機設定）

`litellm.env` 的 `LITELLM_FALLBACKS` 決定這一台要不要 fallback：

| `LITELLM_FALLBACKS` | 渲染結果 | 主機 |
|---|---|---|
| 留空 | `fallbacks: []`、`num_retries: 0` → 超額直接 429 | Gorgon |
| `aeon,bbu` | `gufo-35b`/`gufo-27b` → `aeon` → `bbu`、`num_retries: 1`、`context_window_fallbacks: gufo-27b → aeon` | Strix |

理由：Gorgon 的 aeon 配額要留給長上下文任務，靜默 fallback 會偷走配額、
也讓用量歸屬失真；Strix 則需要備援。

* 觸發條件：5xx、429（Gufo 佇列滿）、timeout。
* **串流中斷無法切換**：SSE 開始後才失敗，客戶端只會看到截斷。
* **服務回來怎麼偵測**：`background_health_checks` 每 120 秒探測，
  健康後下一個請求就回到主線；`cooldown_time=60` 是被動保險。
* `request_timeout: 900`：27B 的 105K prefill 實測 249 秒，不能設太短。

## 併發上限（`max_parallel_requests`）

| deployment | 上限 | 來源 |
|---|---:|---|
| `gufo-35b` | **profile 的 `SESSIONS`** | Strix 6（4 基本 + 2 溢出，給 hermes 壓縮）、Gorgon 4（1M × 4） |
| `gufo-27b` | 1 | 固定 |
| `aeon` | 1 | 固定（保留給長上下文任務） |

`gufo-35b` 的上限跟隨 profile 的 `SESSIONS`，所以兩台不用各自維護一個數字：
Strix 的 6 sessions 是 hermes-agent 的 4 基本 slot 加上 2 個壓縮/溢出院；
Gorgon 沒有這個用法，維持 4。這一層是閘道的最後防線（客戶端另有
`dsh-lane-quota` 先擋），超額請求會排隊而不是把後端打爆。

## 為什麼不再把同機 LM Studio 列入 `model_list`

`background_health_checks` 會對 `model_list` 的**每一個**後端定期送一次
`chat/completions`（`max_tokens=16`；當時是每 30 秒，現在 120 秒）。
把同機 LM Studio 列進來會造成：

* 即使沒人使用，LM Studio 也會被健康檢查觸發 JIT 載入並一直保溫（約 13 GB RSS）。
* 每天約 2,880 次探測請求、約 3 萬 output tokens；`token-monitor` 會把它算成
  LM Studio 用量，形成「沒在用卻有微幅用量」的假象。
* 同機 LM Studio 與 Gufo 共用 GTT，本來就不適合當自動 fallback。

因此 `lmstudio` 已從 `model_list` 與 fallback 鏈移除；需要人工比對時，
直接用 LM Studio 自己的 `:1234`，不經過 LiteLLM。

## 已知限制

| 限制 | 說明 |
|---|---|
| aeon 的 model id | 固定 `aeon`（`/v1/models` 只回這一筆，1,048,576 ctx）；實際跑哪條 lane 由 GB10 叢集決定 |
| BBU 的 model id | 它是 llama-server 的完整路徑：`openai//home/sqa/ai-plug/models/LFM3-Omni-2B-Abliter8-Q4_K_M.gguf`；`Authorization` 不驗證，`BBU_API_KEY` 只是佔位 |
| UI 需要 DB | 沒有 Postgres 時 UI 不能管理 key |

## 疑難排解

| 症狀 | 處理 |
|---|---|
| `litellm` 起不來，log 有連線錯誤 | `halopoint litellm status` 看 postgres 是否 healthy |
| `/health` 回 401 | 少帶 `Authorization: Bearer <master key>` |
| 請求一直落到 aeon | 主線在冷卻或被 health check 標為 unhealthy；`halopoint litellm status` 看 healthy_endpoints |
| 401 但 key 正確 | `litellm.env` 改過但沒重啟：`halopoint litellm restart` |
| 27B 請求 timeout | 提高 `request_timeout`，或縮短 prompt |

## 可選設定評估（LiteLLM 1.114.x，2026-12-19；目前皆未啟用）

原則：**四項都先維持預設（未啟用）**。以下記錄官方語意、本部署現況與未來重評估條件，
供升級時參考。

| 選項 | 官方語意 | 本部署現況 | 決定／重評估條件 |
|---|---|---|---|
| `stream_ttft_timeout` | streaming 第一個輸出逾時 → retry／fallback；可設在 `litellm_params`（per deployment）或 per request；**數字秒**（字串如 `"2s"` 會被忽略）；hidden reasoning 不算輸出，tool call 開始或 refusal 算；涵蓋 async chat、`/v1/messages`、non-background Responses | 兩台 `request_timeout: 900`；Gorgon `fallbacks: []`、`num_retries: 0`；Strix `gufo-35b → [aeon, bbu]`、`num_retries: 1` | **不啟用**。計時包含 prefill（gufo 官方實測 Qwen3.8-27B 101,545 tokens 冷 prefill 280.4s；我們 context 512K／1M 可能更久）。Gorgon 無 fallback，逾時只提前回錯誤；兩台已有 `request_timeout` 900 與 gufo `--stall-timeout-ms 120000`。要加速 Strix 靜音 stream failover 前，先用 token-monitor 的 TTFT p95/p99 量測最壞 prefill，再只對 Strix `gufo-35b` 設「高於最壞值＋餘裕」 |
| `use_spend_logs_ledger` | 未設／false：Python 普通請求走 spend queues（in-memory／Redis），不寫 ledger row；`true`：每筆都走 SpendLogs ledger。Rust gateway 請求與 customer usage 本來就走 ledger | 無 `LITELLM_RUST_FIRST`、無 Redis、無 customer org；`LiteLLM_SpendLogDelivery` 全部 applied（Gorgon 2,869／Strix 3,103）；`LiteLLM_SpendLogs` 38,657／54,820 筆；virtual key 0／1 把 | **維持未設**。要重新評估：啟用 Rust gateway、使用 customer/team 帳務，或需要每筆請求的 ledger 精確性 |
| `--reset_pipelined_requests` | 預設 off；同一 HTTP/1.1 連線上一個 response 未完又來新 request 時重置連線。另有只記錄不重置的 `--log_pipelined_requests`（`LOG_PIPELINED_REQUESTS=True`）；支援 Uvicorn（h11／httptools）與 `--run_gunicorn`，`--run_hypercorn`／`--run_granian` 會忽略並警告 | 客戶端是標準 OpenAI SDK／curl 類 HTTP/1.1 keep-alive，沒有 pipelining 需求；log 無 `/v1/messages` 流量 | **維持 off**。日後若懷疑 client／proxy pipelining，先只開 `--log_pipelined_requests` 診斷 |
| `model_info.mode` | 官方 PR #55457：**只影響 Rust gateway 的 admit**（`chat`／`completion` 允許 Rust 服務）。Python 路徑下 `/v1/messages` 未設定、`chat`、`completion` 行為相同；`embedding`／`responses`／`batch`／`image_generation` 仍走 Python | 未設 `LITELLM_RUST_FIRST`（走 Python）、無 `/v1/messages` 流量、`model_info` 無 `mode` | **不設**。若未來啟用 Rust gateway，再考慮為 gufo deployments 加 `mode: chat` |

### 本次查驗環境（2026-12-19）

- LiteLLM **1.114.1**；未設 `LITELLM_RUST_FIRST`（Python 路徑）；無 Redis；兩台 `request_timeout: 900`。
- Gorgon：`fallbacks: []`、`context_window_fallbacks: []`、`num_retries: 0`（嚴格模式）。
- Strix：`gufo-35b: [aeon, bbu]`、`gufo-27b: [aeon, bbu]`、`context_window_fallbacks: gufo-27b: [aeon]`、`num_retries: 1`。
- `/v1/messages` 在兩台 LiteLLM log 命中 0 次；pipelined 相關訊息 0 次（旗標未開，本來就不會記錄）。

### 來源

- [PR #55735（stream_ttft_timeout）](https://github.com/BerriAI/litellm/pull/55735)
- [PR #58604（use_spend_logs_ledger）](https://github.com/BerriAI/litellm/pull/58604)
- [PR #55457（model_info.mode / Rust gateway admit）](https://github.com/BerriAI/litellm/pull/55457)
- [CLI Arguments](https://docs.litellm.ai/docs/proxy/cli)、[Server Tuning](https://docs.litellm.ai/docs/proxy/server_tuning)
- [v1.114.0 release notes](https://docs.litellm.ai/release_notes/v1.114.0/v1-114-0)
- [gufo cache.md（冷 prefill 實測）](https://github.com/gufo-org/gufo/blob/v0.43.0/docs/cache.md)
