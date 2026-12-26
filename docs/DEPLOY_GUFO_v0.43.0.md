# 部署：Gufo v0.43.0 單機（Qwen4-35B-A3B / Qwen3.8-27B）

> **歷史文件**：此文件記錄 Gufo v0.43.0 的部署。現行版本與升級記錄見
> [DEPLOY_GUFO_v0.45.0.md](DEPLOY_GUFO_v0.45.0.md)。

現行 runtime：`ghcr.io/gufo-org/toolboxes/gufo-runtime:0.43.0`。
0.41.0 時代的完整設計、記憶體預算與歷史量測見
[DEPLOY_GUFO_v0.41.0.md](DEPLOY_GUFO_v0.41.0.md)（歷史文件）；平台專屬設定與
快取 TTL 依據見 [PLATFORM_OVERRIDES.md](PLATFORM_OVERRIDES.md)。

## 拓撲

```
單機（Strix Halo 128 GB / Gorgon Halo 192 GB）
  Gufo 容器（gufo-runtime:0.43.0）
    /models  ←  /mnt/m88/halopoint_models            (ro)
    /cache   ←  ~/docker-stacks/halopoint-<profile>/cache
    :8080    →  127.0.0.1:<PORT>（1934/1935；由 LiteLLM :1235 對外）
  客戶端（hermes-agent / opencode / dsh）：OpenAI 相容 API（LiteLLM :1235）
```

**沒有 cluster、沒有多節點、沒有分散式。** 一進程一模型；要換模型就是換 profile。
tailnet 入口（`tailscale serve` TCP 1235）見 [TAILSCALE.md](TAILSCALE.md)。

## 檔案落點

| 內容 | 路徑 |
|---|---|
| repo | `~/workspace/ai-halopoint-runtime-manager` |
| CLI | `~/bin/halopoint` → repo `bin/halopoint` |
| 主機設定 | `~/docker-stacks/config/halopoint.env`（600，不進 git） |
| 模型 | `/mnt/m88/halopoint_models/<model>/` |
| stack（compose + .env + cache） | `~/docker-stacks/halopoint-<profile>/` |
| 主機專屬覆寫 | `~/docker-stacks/config/runtimes.d/<profile>.conf`（不進 git） |

## 現行 profile 基準（repo `runtimes.d/*.conf`）

| profile | context×sessions | cache-ram | cache-disk | cache TTL | max-request-bytes |
| --- | --- | --- | --- | --- | --- |
| `gufo-35b` | 512K × 6 | 14 GiB | 64 GiB | 24h | 128 MiB |
| `gufo-27b` | 256K × 1 | 18 GiB | 32 GiB | 24h | 128 MiB |
| `gufo-35b-stock` / `gufo-35b-df2` | 256K × 4 | 8 GiB | 32 GiB | 24h | 128 MiB |

平台差異以 host override 覆蓋（Gorgon `gufo-35b`：1M×4、cache-ram 28 GiB；
Strix `gufo-35b`：TTL 168h），實際值見
[PLATFORM_OVERRIDES.md](PLATFORM_OVERRIDES.md)。

## 0.43.0 部署相關變更（對照 0.41.0）

| 項目 | 變更 |
| --- | --- |
| `--max-request-bytes` 預設 | 8 MiB → **128 MiB**；圖片共享預算 = 3/4 × 上限（至少 20 MiB） |
| `--cache-disk-max-age` | **新增**（0.42 起）：磁碟 checkpoint 超過該時段未被儲存或還原即清除；預設不限；RAM checkpoint 不過期；範例 `24h` |
| `--cache-ram-bytes` sizing | 官方建議 ≥ `state/token × context × 1.1`；不足時啟動會警告 `ram_budget_below_context`（更深 checkpoint 只落磁碟） |
| `/metrics` | 新增 `gufo_slot_{prompt_tokens,prefill_seconds,generated_tokens}_total{slot="N"}` |
| 其他 | LoRA/steering 旗標、新模態、TP=2 跨機等（未使用） |

既有 `--sessions`、`--context`、`--max-tokens`、`--speculative`、`--cache-ram-bytes`、
`--cache-disk-bytes`、`--max-connections` 等旗標名稱與語意不變；CLI 不需改動。

## 主機專屬覆寫（per-host override）

repo 的 `runtimes.d/*.conf` 是所有主機共用的基準；某台要不同設定時**不要改 repo**，
寫在 `~/docker-stacks/config/runtimes.d/<profile>.conf`（不進 git），只需列要覆蓋的欄位：

```bash
mkdir -p ~/docker-stacks/config/runtimes.d
$EDITOR ~/docker-stacks/config/runtimes.d/gufo-35b.conf
```

`halopoint render` 會把共用 profile 與覆寫合併後重新產生 compose；本 repo 已支援
`CACHE_DISK_MAX_AGE` 的渲染。

## 管理

```bash
halopoint service up|down|restart|status
halopoint use <profile>        # 啟動並等 /ready（互斥）
halopoint restart <profile>
halopoint status <profile>     # /props /slots / 記憶體 / GTT
halopoint smoke <profile>      # 兩次請求，看 cache_n
halopoint logs <profile>
halopoint doctor
halopoint render <profile>     # 只重建 compose/.env（不啟動）
halopoint litellm start|stop|status|test
```

`use` 的 preflight 會檢查 port、`MemAvailable`、GTT、模型與 `models.lock`；host 估算
只會對 `MODE=shared` profile 給警告，不會擋啟動。`--cache-ram-bytes` 是預算上限，
backing 按需增長，host 壓力時會歸還（`host_pressure_release`）。

（更完整的參數理由、疑難排解與記憶體預算見歷史文件
[DEPLOY_GUFO_v0.41.0.md](DEPLOY_GUFO_v0.41.0.md) 與
[AI_TROUBLESHOOTING.md](AI_TROUBLESHOOTING.md)。）

