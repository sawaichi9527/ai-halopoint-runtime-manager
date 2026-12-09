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
              ├─ aeon       192.168.23.215:1235   GB10 叢集（model id `aeon`）
              ├─ lmstudio   192.168.23.217:1234   同機 LM Studio（JIT 載入）
              └─ bbu        192.168.23.161:1234   小算力（LFM3-Omni-2B-Abliter8）
```

**Gufo 只綁 loopback**，對外只剩 LiteLLM。客戶端的 `base_url` 仍是
`http://192.168.23.217:1235/v1`，與 Phase 1 相同。

## 金鑰與資料庫

| 檔案／服務 | 說明 |
|---|---|
| `~/docker-stacks/config/litellm.env` | 600，不進 git；master key、salt、PG 密碼、三個後端金鑰 |
| `halopoint-litellm-db` | `postgres:16-alpine`，只綁 `127.0.0.1:5433` |
| Admin UI | `http://192.168.23.217:1235/ui`，用 master key 登入 |

有了 Postgres，UI 可以**新增／撤銷每人一把的 virtual key** 並看用量
（prompt/completion tokens、延遲、估算費用）。不要 DB 也能跑，但只能共用一把 key。

`LITELLM_SALT_KEY` 一旦設定就**不要改**——它用來加密 DB 裡的金鑰，換了舊 key 會解不開。

## 指令

```bash
halopoint litellm start      # 渲染 + 起 postgres 與 litellm，等 /health 200
halopoint litellm status     # 容器、/health、各後端 /ready
halopoint litellm test gufo-35b   # 錯 key → 401、正確 key → 200
halopoint litellm logs
halopoint litellm stop       # 保留 pgdata
```

## fallback 行為

```yaml
fallbacks:
  gufo-35b: [aeon, lmstudio, bbu]
  gufo-27b: [aeon, lmstudio, bbu]
context_window_fallbacks:
  gufo-27b: [aeon]
```

* 觸發條件：5xx、429（Gufo 佇列滿）、timeout。
* **串流中斷無法切換**：SSE 開始後才失敗，客戶端只會看到截斷。
* **服務回來怎麼偵測**：`background_health_checks` 每 30 秒探測，
  健康後下一個請求就回到主線；`cooldown_time=60` 是被動保險。
* `request_timeout: 900`：27B 的 105K prefill 實測 249 秒，不能設太短。

## 已知限制

| 限制 | 說明 |
|---|---|
| LM Studio 同機 | 與 Gufo 共用 GTT；Gufo 還活著時 LM Studio 幾乎載不進模型，真正有效的是 Gufo 掛掉的情境 |
| aeon 的 model id | 固定 `aeon`；後端跑哪條 lane 由 GB10 叢集決定，不一定是 Qwen4 |
| BBU 無認證 | llama-server 不理 `Authorization`，`BBU_API_KEY` 只是佔位字串 |
| UI 需要 DB | 沒有 Postgres 時 UI 不能管理 key |

## 疑難排解

| 症狀 | 處理 |
|---|---|
| `litellm` 起不來，log 有連線錯誤 | `halopoint litellm status` 看 postgres 是否 healthy |
| `/health` 回 401 | 少帶 `Authorization: Bearer <master key>` |
| 請求一直落到 aeon | 主線在冷卻或被 health check 標為 unhealthy；`halopoint litellm status` 看 healthy_endpoints |
| 401 但 key 正確 | `litellm.env` 改過但沒重啟：`halopoint litellm restart` |
| 27B 請求 timeout | 提高 `request_timeout`，或縮短 prompt |
