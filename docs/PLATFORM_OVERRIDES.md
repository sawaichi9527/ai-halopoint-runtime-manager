# 平台專屬覆寫與快取設定（2026-12-19）

Gufo runtime 現為 **v0.43.0**（`ghcr.io/gufo-org/toolboxes/gufo-runtime:0.43.0`）。
`runtimes.d/*.conf` 是兩台主機共用的基準；平台專屬值依
[DEPLOY_GUFO](DEPLOY_GUFO_v0.41.0.md#主機專屬覆寫per-host-override) 的覆寫機制放在
`~/docker-stacks/config/runtimes.d/<profile>.conf`（不進 git）。

## 共用基準（runtimes.d）

| profile | context×sessions | cache-ram | cache-disk | TTL | max-request-bytes |
| --- | --- | --- | --- | --- | --- |
| `gufo-35b` | 512K × 6 | 14 GiB | 64 GiB | 24h | 128 MiB |
| `gufo-27b` | 256K × 1 | 18 GiB | 32 GiB | 24h | 128 MiB |

- `cache-ram` 依官方 `bytes_per_token × context × 1.1` 選值，消除啟動時
  `ram_budget_below_context`（更深 checkpoint 被迫只落磁碟）警告。
- `--max-request-bytes` 128 MiB 對齊 0.43 預設（圖片共享上限 = 3/4）。
- `--cache-disk-max-age` 為 0.43 新旗標，只作用於**磁碟** checkpoint；RAM checkpoint
  不過期，TTL 以「最後儲存或還原」起算（命中即刷新）。

## Gorgon Halo（192 GiB UMA / 160 GiB GTT）覆寫

`~/docker-stacks/config/runtimes.d/gufo-35b.conf`：

```bash
CONTEXT="1048576"
SESSIONS="4"
MAX_TOKENS="262144"
CACHE_RAM_BYTES="30064771072"   # 28 GiB：1M context × 25,348 B/token ≈ 24.8 GiB +10%
```

- `gufo-27b` 使用共用基準（18 GiB RAM / 32 GiB disk / TTL 24h）。
- **TTL = 24h**：此平台用於 DSH / opencode 等開發執行端（多終端、bursty 會話），
  24h 對齊主流 provider 的最長保留級距（OpenAI 可選 24h、Anthropic 1h）與
  gufo 文件範例；超過一天未再被使用的磁碟 checkpoint 再命中的機會低。

## Strix Halo（128 GiB UMA / 112 GiB GTT）覆寫

`~/docker-stacks/config/runtimes.d/gufo-35b.conf`：

```bash
CACHE_DISK_MAX_AGE="168h"   # 7d
```

- 其餘同共用基準（14 GiB RAM / 64 GiB disk）。
- **TTL = 7d**：此平台服務常駐 hermes-agent（每日 cron、背景情報調查），
  定期命中會刷新 TTL；7d 涵蓋週末或漏跑日不冷掉，磁碟由 64 GiB 上限＋LRU 約束。

## 取捨備註

- `--cache-disk-max-age` 無官方建議值（預設不限、文件範例 24h）。
  以上 24h / 7d 是本部署依用途選定；如需調整直接改覆寫檔並重啟該 profile。
- RAM cache 為按需增長（backing grows on demand），host 壓力時會主動歸還
  （`host_pressure_release`）；覆寫的 `CACHE_RAM_BYTES` 是預算上限，不是即時配置。
