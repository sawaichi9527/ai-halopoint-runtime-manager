# Changelog

格式參考 [Keep a Changelog](https://keepachangelog.com/)，版本號遵循
[Semantic Versioning 2.0](https://semver.org/)。

* **MAJOR**：破壞性變更（CLI 語意、profile 格式、對外契約改變，需人工遷移）
* **MINOR**：向後相容的新功能（新指令、新 profile、新引擎）
* **PATCH**：修正、參數微調、文件

## [Unreleased]

### Changed
- LiteLLM 1.115.1 → 1.116.0（**Strix＋Gorgon**，image index digest `3da50b8a…`，2026-12-30）；既有 config／env／compose 參數不變；1 個新 migration 自動套用（`20261220000200_memory_text_index`）；兩台升級前 DB 備份、升級後 `/health`／`litellm test` 通過（Strix healthy = gufo-35b／aeon／bbu，27b 依設計 fallback aeon；Gorgon 四條全 healthy）；log 零 error。1.116.0 有 `security(proxy)` 修正 #59546 與 10 個 breaking-marked 變更（本部署未使用 MCP／Terraform／Vertex 等）；1.117.0-rc.1 未採用、LTS 1.108.36 未動；Gorgon 影像由 Strix `docker save/scp/load`（md5 `7592fbf3…`）。
- 後續（2026-12-30）：使用者執行 `halopoint service down → reboot → halopoint service up`；兩台 LiteLLM 1.116.0 正常啟動、`/health` 與 `litellm test` 通過、log 零 error、tailnet 對向 health 200；之後依指示刪除兩台舊 `litellm:1.115.1` image（`77a58296…`），回滾需重新 pull。
- 清除舊 image（2026-12-26，兩台）：`gufo-runtime:0.43.0`（`c4595aab…`）與 litellm 1.114.1（`978a6546…`）；已無容器引用，各釋放約 9 GB。
- Gufo runtime 0.43.0 → 0.45.0（**Strix 2026-12-26、Gorgon 2026-12-27** 均已升級並驗證）；4 個 profile 的 `IMAGE` tag 更新（build `3b440f2`）；Strix MTP C1 106.8 / C2 167.0 / C3 219.1 / C4 266.6 tok/s，Gorgon（1M×4）MTP C1 110.4 / C2 176.0 / C3 231.1 / C4 277.2；兩台 DFlash2 對照皆只在 C2 微幅領先（Strix +3.7%、Gorgon +2.6%）、接受率較低（Strix 60.4%、Gorgon 60.6% vs MTP 70.9%／70.8%）→ **預設維持 MTP**；Gorgon 0.45.0 image 經 Strix SSH 串流載入（ghcr pull 卡住）；gufo-27b 兩台均為 0.45.0（Strix 短暫驗證後停、Gorgon 常駐）。
- LiteLLM 1.114.1 → 1.115.1（**Strix＋Gorgon**，image digest `77a58296…`，2026-12-26）；既有 config／env／compose 參數不變；1 個新 migration 自動套用（`20261210090000_organization_budget_email`）；兩台升級前 DB 備份、升級後 /health／實測驗證通過（Strix 的 27b 刻意不同步運行、Gorgon 四條後端全 healthy）；Gorgon 的 registry pull 路徑不穩，影像改經 Strix `docker save/scp/load` 傳輸（md5 驗證）。安全比對：2026-12-16～18 advisory 批次（含 9.9／9.8 critical）1.114.1 已全部修復，升級属 bug fixes。

- 文件：`docs/LITELLM.md` 新增「可選設定評估（1.114.x）」——`stream_ttft_timeout`、`use_spend_logs_ledger`、`--reset_pipelined_requests`、`model_info.mode` 目前皆未啟用、原因與未來重評估條件。
- LiteLLM 1.113.0 → 1.114.1（image digest `978a6546…`）；既有 config／env／compose 參數不變，升級前 DB 備份與 migration dry-run 通過（9 個 pending）；1.114.1 無新增 migration。
- Gufo runtime 升級 0.41.0 → 0.43.0（含 0.42 的穩定性修正與 0.43 的 per-slot `/metrics`）。
- `--max-request-bytes` 32 MiB → 128 MiB（對齊 0.43 預設）。
- 新增 `CACHE_DISK_MAX_AGE`（renderer 支援與 profile 預設 24h；Strix 覆寫 168h）。
- 共用快取預設：gufo-35b 14 GiB RAM / 64 GiB disk；gufo-27b 18 GiB RAM / 32 GiB disk，
  依官方 sizing 消除 `ram_budget_below_context`。
- 平台覆寫與 TTL 依據記錄於 `docs/PLATFORM_OVERRIDES.md`。

### Added

- Haruhi（`192.168.35.12`，Tailscale `100.88.111.12`）以 systemd + `socat` 提供
  區網代理，讓沒有 Tailscale 的同區網電腦連到兩台 Halo 的 LiteLLM：Strix `:1234`、
  Gorgon `:1235`（只綁 Haruhi 區網 IP；tailnet ACL 維持只放行 `tcp:1235`）。
  概念架構與失敗邊界見 `docs/TAILSCALE.md`。
- Tailscale ACL 限制 tailnet 只放行 `tcp:1235`（Strix / Gorgon 兩台）；
  其他 port 從 tailnet 不可達，區網流量不受影響。
- 文件：`docs/TAILSCALE.md` 記錄 Strix / Gorgon Halo 的 Tailscale 入口
  （apt repo 安裝、`tailscale serve --tcp=1235`、tailnet 位址與驗證）；
  LiteLLM 綁定與 compose 未變，tailnet only、無 Funnel。
- fallback 政策改為主機設定：`litellm.env` 的 `LITELLM_FALLBACKS`
  （留空＝嚴格模式 429；`"aeon,bbu"`＝依序 fallback）。Gorgon 留空、
  Strix 用 `aeon,bbu`，同一份 repo 可維持兩台不同策略。
- `gufo-35b` 的 `max_parallel_requests` 改為跟隨 profile 的 `SESSIONS`：
  Strix 6（4 基本 + 2 溢出，對應 hermes-agent 的 4+2 slot）、Gorgon 4。

### Removed

- LiteLLM 的 `lmstudio` 後端已從 `model_list` 與 fallback 鏈移除
  （`gufo-35b` / `gufo-27b` → `aeon` → `bbu`），`litellm.env` 不再需要
  `LM_API_TOKEN` / `LM_MODEL_ID`。
  原因：`background_health_checks` 每 30 秒對 `model_list` 的每個後端送一次
  `chat/completions`（`max_tokens=16`），把同機 LM Studio 列進來會讓它被 JIT
  載入並持續保溫（約 13 GB RSS），且每天約 2,880 次探測會被 `token-monitor`
  記成 LM Studio 用量（2026-12-11 實測：1,095 次 ≈ 31K tokens）。

## [1.2.1] - 2026-12-10

### Fixed

- Gorgon 的 `gufo-35b` 實際是 **4 × 1M**（4 sessions，每路原生 1M），
  不是 1.2.0 記錄的 1 × 1M；輸出上限 262,144 不變。
  實測：`slots=4`、`ctx=1048576`、`state_reserved=58,412 MiB`、
  C4 165.4 tok/s（4×256K 時為 195.5，容量 1M → 4M tokens）。

## [1.2.0] - 2026-12-10

Gorgon Halo 192 GB 客製化：釋放 Qwen4 的原生 1M context。

### Added

- 主機專屬 profile 覆寫：`~/docker-stacks/config/runtimes.d/<id>.conf`
  會在 repo profile 之後套用（不進 git），讓同一份 repo 支援不同主機的差異。
- LiteLLM 的 `model_info.max_input_tokens` / `max_output_tokens` 改為從 profile
  的 `CONTEXT` / `MAX_TOKENS` 渲染，保證與實際服務一致。
- Gorgon Halo（192 GB）客製：`gufo-35b` 為 **1 × 1M context、輸出上限 256K**
  （KV 仍 20 GiB）；Strix 維持 4 × 256K / 64K。

## [1.1.0] - 2026-12-10

支援第二個平台（Gorgon Halo 192 GB）與外部 stack 管理。

### Added

- `ENGINE=compose`：包裝外部既有 stack（不改 compose、不改 project name）。
  `runtimes.d/comfyui.conf` 把 ComfyUI（`:8188`）納入 `use/stop/status/logs`。
- `halopoint service down` 會一併停止 ComfyUI；`service up` 不會啟動它（刻意不對稱）。
- LiteLLM 的 `lmstudio` 後端改為 `@HOST_LAN_IP@`，每台主機指向自己的 LM Studio。
- 第二台主機（Gorgon Halo 192 GB，`mobiusGorgonHalo` / `192.168.23.207`）完成部署：
  BIOS UMA 1 GiB（平台最低）、GTT 160 GiB（`ttm.pages_limit=41943040`）、
  模型以 rsync 從 Strix 複製（123 GB / 18 分 37 秒 / 117 MB/s）。
- LiteLLM 每台主機各自一把 master key；`lmstudio` 後端指向本機。

### Changed

- BIOS UMA 的建議值改為「平台允許的最小值」：AMD 參考 512 MiB，但
  Minisforum MS-S1 Max 395（BIOS v1.11／v1.13）最低只有 **1 GiB**；
  `halopoint doctor` 對 ≤1024 MiB 視為 OK，不再要求 512 MiB。

## [1.0.0] - 2026-12-10

第一個正式版本：單機（Strix Halo 128 GB / Gorgon Halo 192 GB）AI 服務管理。

### Added

- `bin/halopoint` CLI：`service up/down/status/restart`、單一 profile 的
  `use/start/stop/restart/status/logs`、`smoke/bench/c1-matrix/prefill/soak/quality/capabilities`、
  `doctor/models/cache/litellm/env/version/where`。
- `runtimes.d/`：`gufo-35b`（Qwen4-35B-A3B abliterated UD-Q4_K_XL，4×256K，MTP）、
  `gufo-27b`（Qwen3.8-27B abliterated，1×256K，DFlash2）、`gufo-35b-df2`、
  `gufo-35b-stock`（官方權重 A/B）。
- LiteLLM 入口層（`192.168.23.217:1235`）：Bearer key、Admin UI、Postgres 16、
  別名 `gufo-35b`/`gufo-27b`/`aeon`/`lmstudio`/`bbu`，fallback 鏈
  `gufo → aeon → lmstudio → bbu`，背景健康檢查每 30 秒。
- 模型管理：`models check/update/rollback`（遠端 sha256 比對、staging、reflink 備份、
  lock 重寫、驗證、重啟）。
- 快取管理：`cache list`、`cache reset [--purge]`（斷電修復）。
- `scripts/install-cli.sh`：`~/bin` symlink、bashrc PATH、（選用）`/usr/local/bin`。
- 文件：`HOST_SETUP_AMD_HALO`、`DEPLOY_GUFO_v0.41.0`、`MODEL_QWEN4_ABLIT`、`MODEL_SWAP`、
  `LITELLM`、`CLIENTS`、`BENCHMARKS`、`USER_QUICKSTART`、`AI_TROUBLESHOOTING`、`FALLBACK_PLAN`。
- `tests/lint.sh`：bash 語法、profile 必填欄位、`models.lock` 格式、CRLF、機密檔追蹤。

### Changed

- Gufo 只綁 loopback（1934/1935/1936/1937），對外統一由 LiteLLM 代理。
- `halopoint stop|down` 拆分：`stop` 只停單一 profile，`down` 改為整組停止（後改為 `service down` 的別名）。
- 推理參數對齊模型預設：temperature 1.0、top_p 0.95、top_k 20；`gufo-35b` 預設
  `reasoning_effort=low`（可用請求覆寫），`gufo-27b` 為 `xhigh`。
- 伺服器端輸出上限 `--max-tokens 65536`（ctx 的 1/4）；`--max-request-bytes` 32 MiB。
- LiteLLM/Postgres 的 `restart` 改為 `no`：重開機後整組都不會自動起，必須 `service up`。

### Fixed

- 容器指令需以 `gufo` 開頭；`--max-pending`/`--stall-timeout-ms` 屬 `llm` 層級
  （雲端指南的 compose 兩者都錯）。
- readiness 必須探測 `HOST_LAN_IP` 而非 `127.0.0.1`。
- `use` 對「已在執行且設定未變」冪等；設定變更時才重建。
- 共享模式下 `MemAvailable` 不足降為警告（KV 為 lazy commit）。
- `models verify` 以「lock 雜湊 + 檔案 size/mtime」快取，`use` 從 85 秒降到 0.2 秒。
- LiteLLM：改用官方 registry 映像（ghcr tag 缺 node 導致 Prisma 起不來）、
  `config.yaml` 需 644、Postgres 用 named volume、aeon 埠修正為 1234。

### Known limitations

- Gufo 不支援 KV cache 量化（`-ctk/-ctv`），KV 一律 f16。
- `UD-Q4_K_M` 不被 Gufo 接受（expert 含 IQ4_XS），Qwen4 需用 `UD-Q4_K_XL`。
- LM Studio 與 Gufo 互斥，只能當人工備援。
- Gufo 無認證，因此只綁 loopback。
