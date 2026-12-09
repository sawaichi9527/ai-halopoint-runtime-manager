# Handoff

## Current status

2026-12-09：**`gufo-35b` 已在 Strix Halo 上線並驗證**（`http://192.168.23.217:1235/v1`，
model id `gufo-35b`）。單模型、4×256K、內建 MTP。兩模型常駐與 LiteLLM fallback 屬 Phase 2。

## Completed

- SSH 金鑰 `~/.ssh/id_ed25519_halopoint` 已裝入 `halopoint`（192.168.23.217），
  `~/.ssh/config` 有 `Host halopoint`。
- repo 於 `~/workspace/ai-halopoint-runtime-manager`（Forgejo `origin` + GitHub `github`），
  `~/bin/halopoint` symlink 完成。
- 模型改為 **SC117 UD-Q4_K_XL**（`a61b6957…`，含 2026-12-07 MTP；shard2 與 Q4_K_M 共用）。
  原因：Gufo 的 Qwen4 provider 只接受 expert 張量 Q4_K/Q5_K/Q6_K/Q5_1/Q8_0，
  UD-Q4_K_M 有 16 個 `IQ4_XS` 會被拒絕。
- `halopoint use gufo-35b` → `/ready` 18 秒、`load_completed` 21.5 秒。
- `halopoint smoke`：PASS，第二次 `cache_n=51`。
- `halopoint bench`：C1 86.8 / C2 113.5 / C3 145.9 / C4 174.6 aggregate tok/s
  （thinking off：83.6 / 109.6 / 137.5 / 163.6）。
- 投機解碼 A/B（n=2、每次乾淨重啟）：**MTP 在 C2–C4 一致較快**
  （C4 197.8/197.5 vs 187.6/177.3），DFlash2 接受率較高（67% vs 62.5%）但吞吐較低。
- 權重 A/B（n=2）：abliterated 與官方 MTP 接受率相同（62.5% vs 62.1%），
  C2–C4 在噪聲內；C1 官方低約 9%（兩次重現）。
- C1 多 prompt 矩陣（8 段）：abliterated mean 117.1 / 官方 120.8，跨 prompt stdev 24–26
  → 先前單一 prompt 的 9% 差異是取樣偏差，不是 abliteration 代價。
- Prefill：3,281 tok/s @3.3K，3,214 @26K，2,833 @105K，2,752 @160K（256K 冷 prompt ≈ 90–95 s）。
- 30 分鐘 soak（C=4）：886 請求、0 error、aggregate 125.7 tok/s、p50 8.01 s／p95 11.88 s、
  MemAvailable 最低 72,640 MiB、GTT 全程 38.2 GiB 無漂移。
- **GRUB 已改**：`amdgpu.gttsize=114688`、`ttm.pages_limit=29360128`（112 GiB），
  `/boot/grub/grub.cfg` 已驗證；備份 `/etc/default/grub.bak-20261209-234221`。
  **尚未重開機**，目前執行中的仍是 100 GiB。
- 新增 `gufo-27b`（Qwen3.8-27B abliterated，huihui-ai `ebbc66b4…`），
  1×256K、`reasoning xhigh`、`speculative off`；模型下載中。
'- **2026-12-10 重開機完成**：GTT 已生效為 **112 GiB**（114688 MiB），VRAM 仍 2 GiB。
- `gufo-27b` 部署完成：Qwen3.8-27B abliterated（huihui `ebbc66b4…`）+ DFlash2
  （z-lab pinned drafter `1a25c568…`），`:1236`、1×256K、`speculative=dflash2`。
- **雙模型共存**：`gufo-35b`（:1235）+ `gufo-27b`（:1236）同時 ready，
  GTT 68.8/112 GiB、MemAvailable 44 GiB，兩邊 smoke 皆 PASS。
'- 27B 效能：AR 12.2 → DFlash2 **25.4 tok/s**（接受率 37%）；Q8 drafter 無改善。
- 27B prefill：6.6K **599 tok/s**（官方 649 的 92%），105K 降到 421；
  35B 同條件 3,008 與 2,833。長度衰減 30% vs 14%，是 dense vs linear-attention 的差異。
- 共存對 prefill 無影響（65K：508 vs 500 tok/s）。
- **記憶體模型校正**：GTT 只放權重+mmproj+scratch（兩模型 68 GiB）；
  KV/cache 在 host。`halopoint use` 已改成分別檢查 `hp_estimate_gpu_mib`
  與 `hp_estimate_host_mib`。'
- 目前線上：`gufo-35b` + `gufo-27b`。'
- MTP 接受率 69.7%（1708/2450）。
- 去審查驗證：兩發探針皆未拒答。
- 修正三個實作問題：容器指令需以 `gufo` 開頭、`--max-pending/--stall-timeout-ms`
  屬 `llm` 層級、readiness 必須探測 `HOST_LAN_IP` 而非 `127.0.0.1`。

## In progress

- 無。

'## Phase 2（2026-12-10 完成）

- Gufo 移到 loopback：`gufo-35b` → `127.0.0.1:1934`、`gufo-27b` → `127.0.0.1:1935`
  （A/B profile 1936 / 1937）。
- LiteLLM 入口：`192.168.23.217:1235`（API + `/ui`），image
  `docker.litellm.ai/berriai/litellm@sha256:fa0193a7…`（ghcr 的 tag 缺 node，Prisma 起不來）。
- Postgres 16（Debian）僅綁 `127.0.0.1:5433`；金鑰在 `~/docker-stacks/config/litellm.env`（600）。
- fallback 鏈 `gufo-35b/gufo-27b → aeon → lmstudio → bbu`，實測：
  停 35b → `model=aeon`（3.41 s）；恢復 20 s 後回到 `gufo-35b`（0.30 s）。
- 錯 key → 401；`/v1/models` 五個別名；`/ui` 307（登入頁）。
- LM Studio 與 Gufo 互斥，屬人工備援（health 顯示 unhealthy 是預期的）。
- aeon 在 **192.168.23.215:1234**（不是 1235）；BBU 的 model id 是完整 gguf 路徑。

## Next actions'

1. 維持 MTP 為預設（已由量測確認）；DFlash2 保留為 A/B profile。
2. 官方權重 vs abliterated 權重的 A/B（分離權重改動對 tok/s 的影響）。
3. Phase 2：`gufo-27b`（Qwen3.8-27B 1×256K）、LiteLLM、fallback 鏈
   `gufo-35b → aeon → LMStudio → BBU`，詳見 `docs/FALLBACK_PLAN.md`。
4. ~~GTT 調到 112 GiB~~（2026-12-10 已完成並重開機，實測兩模型 GTT 68 GiB）。
5. 決定是否刪除 `UD-Q4_K_M` 那組舊檔（Gufo 用不到；LM Studio 有自己的一份）。

## Validation evidence

- Command: `halopoint models verify`
- Executed at: 2026-12-09 20:20 (+08)
- Exit code: 0
- Result: shard1 `a61b6957…`、shard2 `419b9385…`、mmproj `db3ccef7…` 全部 OK
- Command: `halopoint use gufo-35b` → `halopoint smoke` → `halopoint bench`
- Exit code: 0
- Result: `/ready` 18 s；`cache_n=51`；C1–C4 見上；GTT used 38.2 GiB；MTP 69.7%
- Test environment: Ubuntu 26.04.1 / kernel 7.0.0-48 / docker 29.10.1 / compose 5.8.1
- Model: SC117 Qwen4-35B-A3B abliterated UD-Q4_K_XL（blk.40 = 2026-12-07 MTP）
- Remaining unverified scope: DFlash2 A/B、prefill 實測、soak、雙模型常駐、fallback 鏈

'''''## 重開機全流程驗證（2026-12-10，實測）

完整走過一輪「關機 → 重開機 → 啟動」，結果全部符合預期：

| 階段 | 結果 |
|---|---|
| `halopoint service down` | 4 個容器全移除（另清掉兩個 4 小時前的殘留 A/B 容器） |
| `systemctl reboot` | SSH 斷線（預期） |
| 主機回來 | uptime 11 s |
| 開機後 halopoint 容器數 | **0**（`restart: no` 生效，沒有靜默 fallback） |
| `halopoint service up` | **71 秒**完成（35b → 27b → LiteLLM） |
| `service status` | 35b / 27b `running/ready`、litellm + postgres running |
| `/health` | healthy：gufo-35b、gufo-27b、aeon、bbu（lmstudio 預期 unhealthy） |
| `smoke gufo-35b` / `gufo-27b` | PASS，cache_n 51 / 81 |
| `GET /v1/models`（帶 key） | 5 個別名 |
| 無 key 請求 | **401** |
| 記憶體 | MemAvailable 43 GiB，GTT 正常 |

## 文件分工（2026-12-10）'

- `docs/USER_QUICKSTART.md`：給使用者，只有 `halopoint service up/down/status`
  與單一服務的 start/restart/stop/status。
- `docs/AI_TROUBLESHOOTING.md`：給 AI 的 runbook（分診表、症狀→處置、復原程序、
  驗證、不可自行決定的事）。`AGENTS.md` 已規定：使用者回報故障時先讀它。
- `halopoint doctor` 結尾會提示把輸出貼給 AI 並指名該文件。

## 換模型版本（2026-12-10 完成）'

- `halopoint models check|update|rollback <profile>`：以 HF API 取遠端 sha256
  比對 `models.lock`，有差異才下載 → 驗證 → 停服務 → reflink 備份 → 換檔 →
  重寫 lock → 全量驗證 → 重啟。
- 已驗證：兩個 profile `check` 全部 up-to-date；`update` 在無變更時 <1 秒結束且不重啟。
- 詳見 `docs/MODEL_SWAP.md`。

## 開機／關機（方案 A：手動，2026-12-10 決定）'

- 使用者選擇**不做** systemd／cron 自動化，改用整組指令：
  `halopoint service up`（開機後）／`halopoint service down`（關機前）。
- 另有 `halopoint service status`、`halopoint service restart`。
- `service up` 順序：gufo-35b → gufo-27b → LiteLLM（等 `/ready` 與 `/health` 填滿）。
- `service down` 順序：LiteLLM → gufo-27b → gufo-35b（保留 pgdata）。
- 已做完整 down → up 回歸測試：全部容器移除後可完整恢復。

## 備案（未實作）'

- `gufo-35b-deep`：LiteLLM 別名，`litellm_params.extra_body.reasoning_effort=high`，
  給不方便帶自訂欄位的 agent 用。目前判定不需要（客戶端可直接送 `reasoning_effort`），
  需要時再加，`halopoint litellm restart` 即可生效。
- `/usr/local/bin/halopoint` symlink：讓非互動 SSH／cron 不必 `bash -lc`。
  依使用者決定與 gb10 一致，暫不建立。

## Known issues'

- GTT 100 GiB、BIOS UMA 2 GiB：使用者決定暫不調整（單模型足夠）。
- `--cache-ram-bytes` 低於 8 GiB 時啟動會出現 `ram_budget_below_context`
  （256K context 實測需要約 6.7 GiB）。
- K=1 實測 86.8 tok/s 低於官方 125；原因尚未隔離（見 `docs/BENCHMARKS.md`）。
- `halopoint restart` 會先 `down` 再 `use`，期間服務中斷約 30 秒。
- 量測迴圈中曾出現一次 `halopoint use gufo-35b-stock` 失敗（輸出被吞掉未擷取原因），
  重跑即成功；若再發生需保留 stderr 追查。
