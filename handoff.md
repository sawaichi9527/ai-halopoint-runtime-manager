# Handoff

## Current status

`v1.0.0`（tag `v1.0.0`，commit `4b50d06`）。
Strix Halo 單機（Minisforum MS-S1 Max 395，BIOS **v1.13**）、雙模型常駐、
LiteLLM 為唯一對外入口。BIOS UMA = **1 GiB**（該板最低值），VRAM total 實測
`1073741824`；GTT 仍為 112 GiB（`114688` MiB）。

```text
1235  LiteLLM（API + /ui，Bearer）   127.0.0.1:5433 Postgres 16
1934  gufo-35b  Qwen4-35B-A3B abliterated  4×256K  MTP
1935  gufo-27b  Qwen3.8-27B abliterated    1×256K  DFlash2
```

fallback（依主機，`litellm.env` 的 `LITELLM_FALLBACKS`）：Strix = `gufo-35b` / `gufo-27b`
→ `aeon`（192.168.23.215:1234）→ `bbu`（192.168.23.161:1234）；Gorgon = 留空（超額直接 429）。
同機 LM Studio **不在** `model_list`（2026-12-11 移除，理由見 `docs/LITELLM.md`）。

兩台 Halo 都有 Tailscale 入口：Strix `http://100.88.111.217:1235/v1`、Gorgon
`http://100.88.111.207:1235/v1`（各以 `tailscale serve --tcp=1235` 轉發到自身的
`HOST_LAN_IP:1235`，tailnet only、無 Funnel；見 `docs/TAILSCALE.md`）。
LiteLLM 綁定未變。同區網（`192.168.35.0/24`）沒有 Tailscale 的電腦可經 Haruhi
（`192.168.35.12`，tailnet `100.88.111.12`）的 systemd + `socat` 代理連到兩台
Halo：Strix `:1234`、Gorgon `:1235`（只綁 Haruhi 區網 IP；ACL 不變；見
`docs/TAILSCALE.md`）。

## Completed

**主機與模型**

- SSH 金鑰 `~/.ssh/id_ed25519_halopoint` → `halopoint`（192.168.23.217），`~/.ssh/config` 有 `Host halopoint`。
- repo 在 `~/workspace/ai-halopoint-runtime-manager`（Forgejo `origin` + GitHub `github`），`~/bin/halopoint` symlink。
- GRUB GTT 已改 112 GiB（`amdgpu.gttsize=114688`、`ttm.pages_limit=29360128`），
  2026-12-10 重開機生效（實測 114688 MiB）；備份 `/etc/default/grub.bak-20261209-234221`。
- Qwen4 使用 **UD-Q4_K_XL**（`a61b6957…`，含 2026-12-07 MTP）：Gufo 的 Qwen4 provider
  只接受 expert 張量 Q4_K/Q5_K/Q6_K/Q5_1/Q8_0；`UD-Q4_K_M` 有 16 個 `IQ4_XS` 會被拒。
- Qwen3.8-27B abliterated（huihui `ebbc66b4…`）+ DFlash2（z-lab pinned `1a25c568…`）。

**量測結論**

- 投機解碼 A/B（n=2，乾淨重啟）：**MTP 在 C2–C4 較快**（C4 197.8/197.5 vs 187.6/177.3）；
  DFlash2 接受率較高（67% vs 62.5%）但吞吐較低。
- 權重 A/B（n=2）：abliterated 與官方 **MTP 接受率相同**（62.5% vs 62.1%），C2–C4 在噪聲內。
- C1 多 prompt 矩陣（8 段）：mean 117.1 vs 120.8，跨 prompt stdev 24–26 → 單點 9% 差異是取樣偏差。
- Prefill：3,281 tok/s @3.3K → 2,752 @160K；27B 599 @6.6K（官方 649 的 92%）→ 421 @105K。
- 30 分鐘 soak（C=4）：886 請求、0 error、125.7 tok/s、p50 8.01 s、GTT 全程無漂移。
- 記憶體模型校正：GTT 只放權重+mmproj+scratch（兩模型 68 GiB）；KV/cache 在 host（lazy commit）。
- Gorgon MTP vs DFlash2 A/B（2026-12-16，n=3，4×1M、`gufo-27b`/`comfyui` 停止）：
  **MTP 在 C1–C4 全部較快**（C4 201.1 vs 187.3），接受率 61.8% vs 60.8%；
  維持 MTP 預設，DFlash2 不替換。詳見 `docs/BENCHMARKS.md`。

**入口與維運**

- LiteLLM 入口（`docker.litellm.ai/berriai/litellm@sha256:fa0193a7…`）+ Postgres 16（`127.0.0.1:5433`）；
  金鑰在 `~/docker-stacks/config/litellm.env`（600）。
- fallback 實測：停 35b → `model=aeon`（3.41 s）；恢復 20 s 後回到 `gufo-35b`（0.30 s）。
- LiteLLM/Postgres `restart: "no"`：重開機後**整組都不自動起**，必須 `service up`。
- 整組流程：`halopoint service up|down|status|restart`；完整 down → reboot → up 已驗證
  （開機後 0 容器、up 71 秒、全綠）。
- `models check/update/rollback`、`cache list/reset`、`capabilities`、`install-cli.sh`。
- 文件分工：`USER_QUICKSTART.md`（4 個指令）、`AI_TROUBLESHOOTING.md`（AI runbook）、
  `MODEL_SWAP.md`、`LITELLM.md`；`AGENTS.md` 規定故障先讀 runbook。
- **Strix / Gorgon Halo Tailscale 入口（2026-12-17）**：兩台 host 層安裝
  Tailscale 1.106.6（Ubuntu 26.04 `resolute` 官方 apt repo，`tailscaled` enabled），
  同帳號登入同一個 tailnet：Strix `100.88.111.217`（`mobius.tailfd3639.ts.net`）、
  Gorgon `100.88.111.207`（`mobiusgorgonhalo.tailfd3639.ts.net`）。各台執行
  `tailscale serve --bg --tcp=1235 tcp://<HOST_LAN_IP>:1235` 暴露 LiteLLM，
  tailnet only、無 Funnel。LiteLLM/Gufo/Postgres 綁定與 compose 未改。

- **Haruhi 區網代理（2026-12-17）**：Haruhi（`192.168.35.12`）於 host 層安裝
  Tailscale 1.106.6 並加入同 tailnet（`100.88.111.12`，`haruhi.tailfd3639.ts.net`）；
  以 `gorgon-lan-proxy.service`（區網 `:1235` → `mobiusgorgonhalo...:1235`）與
  `strix-lan-proxy.service`（區網 `:1234` → `mobius...:1235`）— systemd + `socat` —
  讓沒有 Tailscale 的同區網電腦連到兩台 Halo 的 LiteLLM。只綁 Haruhi 區網 IP；
  Haruhi 的 `tailscale0` 沒有 1234/1235 listener；tailnet ACL 維持只放行 `tcp:1235`。
  unit 沒有 `BindsTo`/`Requires`：`tailscaled` 停掉時 proxy 仍 active 但連線失敗且
  無 fallback，恢復後新連線自動成功（`socat` 每次連線解析 MagicDNS）。
  `docs/TAILSCALE.md` 記錄概念架構（systemd 管生命週期、`socat` 做 L4 TCP 轉發、
  `tailscaled` 提供 tailnet 身分與路由；不啟用 subnet router/exit node）。

- **Gorgon Halo（192.168.23.207）** 完成部署：BIOS UMA 1 GiB、GTT 160 GiB、123 GB 模型
  以 rsync 自 Strix 複製、LLM + LiteLLM 上線、ComfyUI 以 `ENGINE=compose` 納管。
  與 Strix 完全獨立，各自一把 LiteLLM master key。

- **Gorgon 專屬調校（4 × 1M context）**：以主機覆寫
  `~/docker-stacks/config/runtimes.d/gufo-35b.conf` 設定
  `CONTEXT=1048576`、`SESSIONS=4`、`MAX_TOKENS=262144`
  （KV 名目 80 GiB，實測 reserved 58 GiB）。
  LiteLLM 已同步宣告 `in=1048576 / out=262144`；Strix 不受影響。

- **MTP vs DFlash2 A/B（Gorgon，2026-12-16）**：暫時以主機覆寫讓 `gufo-35b-df2`
  對齊 4×1M，n=3；MTP 較快，DFlash2 不替換。覆寫已刪除，production 已還原為
  `gufo-35b`（MTP）+ `gufo-27b` + `comfyui`。

## In progress

- 無。

## Next actions

1. 若出現「工具沒被呼叫／回覆很空」：先跑 `halopoint capabilities <profile>`，並確認
   `max_tokens` 是否被 thinking 吃光（27b 預設 `xhigh`）。
2. 決定是否刪除 `UD-Q4_K_M` 舊檔（Gufo 用不到；LM Studio 有自己一份）。
3. 選用：`gufo-35b-deep`（固定 `high` 的 LiteLLM 別名）、`/usr/local/bin/halopoint`（非互動 SSH/cron）。
4. BIOS 已升級到 **v1.13** 並把 UMA 設為 **1 GiB**（該板最低值）；待主機驗證 VRAM=1073741824。
5. 換版本時走 `halopoint models check|update|rollback` + `docs/MODEL_SWAP.md` 的檢查清單。

## Validation evidence

**GitHub → Forgejo 同步（2026-12-18）**

- 命令：`git fetch github --prune` → `4201cbb..8a3fa55 main`；
  `git merge --ff-only github/main` → fast-forward；`git push origin main`
  → `f481179..8a3fa55`
- 驗證：`git ls-remote github refs/heads/main` 與
  `git ls-remote origin refs/heads/main` 皆為
  `8a3fa55c6161dbf35f29a37f5f3dc61118f7fb2c`
- 靜態檢查（Windows PowerShell 等價檢查，2026-12-18 09:18:42 +08:00，
  Duration 0.158 s，exit 0）：LF 23 檔 OK、`models.lock` 11 筆 OK、
  `config/halopoint.env` 未被追蹤；失敗 0 項
- `bash tests/lint.sh`：Windows 環境無 `bash`（not recognized，exit 1，
  Skip）；未在 Linux 主機重跑
- Runtime test：N/A（同步內容僅文件：`AGENTS.md`、`CHANGELOG.md`、
  `README.md`、`docs/*`、`handoff.md`；無程式或執行設定變更）
- Test environment：Windows 工作目錄 `D:\workspace\ai-halopoint-runtime-manager`
  （git）；DUT／firmware N/A
- Artifacts：無
- 未驗證：Linux 上 `./tests/lint.sh`、遠端 Halo runtime

**Haruhi 區網代理（2026-12-17）**

- `systemctl is-enabled gorgon-lan-proxy strix-lan-proxy` → enabled；
  `is-active` → active
- `ss -tlnp` → `192.168.35.12:1235`（Gorgon）、`192.168.35.12:1234`（Strix）；
  `100.88.111.12` 沒有 1234/1235 listener
- Haruhi `curl http://192.168.35.12:1234/health/liveliness` → 200；
  `:1235` → 200
- 兩邊 `/v1/models` 不帶 key → 401
- Haruhi `tailscale debug netmap` PacketFilter → 只有 IPv4/IPv6 `tcp:1235`
- Haruhi `tailscale serve status` → `No serve config`
- 未驗證：未實際停掉 `tailscaled` 測 proxy 的失敗/恢復（依 unit 設定與
  `socat` 每次連線解析 MagicDNS 推得）；未從其他 `192.168.35.x` 實體電腦測試，
  只在 Haruhi 本機以區網 IP 測。
- 文件：`docs/TAILSCALE.md` 補「區網電腦經 Haruhi 連線」與 systemd + `socat`
  概念架構；`docs/CLIENTS.md`、`README.md`、`docs/README.md`、
  `docs/USER_QUICKSTART.md`、`docs/AI_TROUBLESHOOTING.md`、`AGENTS.md`、
  `CHANGELOG.md` 同步補入口說明
- 驗證：`./tests/lint.sh` → exit 0，全部通過（bash 語法、profile 欄位、
  models.lock、LF、機密檔未被追蹤；shellcheck 未安裝故 skip）

**Tailnet ACL 限 tcp:1235（2026-12-17）**

- admin console policy：
  `{"grants":[{"src":["*"],"dst":["*"],"ip":["tcp:1235"]}]}`
  （已移除原本全放行的 `acls` 規則）
- 從 peer 驗證（207 → 217、217 → 207）：只有 `tcp:1235` OPEN；
  `22`、`7070`、`17321`、`21118` 皆 closed
- `tailscale debug netmap` 的 `PacketFilter` 只剩 `0.0.0.0/0` / `::/0`
  的 `1235–1235`（兩台都確認）
- 兩台 `1235 /health/liveliness` → 200；區網 22 與 LiteLLM 仍可連
- 注意：自己連自己的 tailscale IP 走本機路徑，不經 ACL，需從另一台測
- 文件：`docs/TAILSCALE.md` 補「Tailnet ACL」段落；CHANGELOG Unreleased 加條目
- 驗證：`./tests/lint.sh` → exit 0exit 0，全部通過（bash 語法、profile 欄位、models.lock、LF、機密檔未被追蹤；shellcheck 未安裝故 skip）

**Tailscale IP 變更（2026-12-17）**

- 透過 admin console（方法 1）改 IP：Strix 由 `100.83.217.35` →
  `100.88.111.217`；Gorgon 由 `100.88.111.20` → `100.88.111.207`；MagicDNS 不變
- 兩台 `systemctl restart tailscaled`（18:36:59 / 18:37:05）後確認 `tailscale ip -4`
- `tailscale serve status` 自動顯示新 IP；未重設 serve 規則
- 驗證（從 207）：新 IP `100.88.111.207:1235`、`100.88.111.217:1235` →
  `/health/liveliness` 皆 200；舊 IP `100.83.217.35`、`100.88.111.20` →
  000；區網入口 200
- 文件：`docs/TAILSCALE.md` 等 12 檔的 tailnet IP 同步更新，並補「變更 Tailscale IP」段落
- 驗證：`./tests/lint.sh` → exit 0exit 0，全部通過（bash 語法、profile 欄位、models.lock、LF、機密檔未被追蹤；shellcheck 未安裝故 skip）

**Strix / Gorgon Halo Tailscale 入口（2026-12-17）**

- 安裝：兩台 Tailscale 1.106.6（apt repo ubuntu/resolute）；`tailscaled` enabled + active
- tailnet：`tailscale status` → Strix `100.88.111.217 mobius`、Gorgon
  `100.88.111.207 mobiusgorgonhalo`（同 tailnet，sawaichi@）；介面 `tailscale0`
- serve：Strix → `tcp://100.88.111.217:1235`、`mobius.tailfd3639.ts.net:1235`，
  `--> tcp://192.168.23.217:1235`；Gorgon → `tcp://100.88.111.207:1235`、
  `mobiusgorgonhalo.tailfd3639.ts.net:1235`，`--> tcp://192.168.23.207:1235`；
  皆 tailnet only、無 Funnel 規則
- 監聽：兩台 `ss -tlnp` → `tailscale0:1235`（tailscaled）與
  `HOST_LAN_IP:1235`（litellm）；LiteLLM 綁定未改
- 驗證：Strix `curl http://100.88.111.217:1235/health/liveliness` → 200、
  `http://192.168.23.217:1235/health/liveliness` → 200；Gorgon
  `http://100.88.111.207:1235/health/liveliness` → 200、
  `http://192.168.23.207:1235/health/liveliness` → 200
- 文件：新增 `docs/TAILSCALE.md`；README、docs/README、LITELLM、CLIENTS、
  DEPLOY_GUFO、HOST_SETUP、AGENTS、USER_QUICKSTART、AI_TROUBLESHOOTING 補連結／說明
- 驗證：`./tests/lint.sh` → exit 0，全部通過（bash 語法、profile 欄位、models.lock、
  LF、機密檔未被追蹤；shellcheck 未安裝故 skip）

**Gorgon 4 × 1M context 客製（2026-12-10）**

- 覆寫 `~/docker-stacks/config/runtimes.d/gufo-35b.conf`：`CONTEXT=1048576`、
  `SESSIONS=4`、`MAX_TOKENS=262144`（不進 git；Strix 不受影響）
- `/props`：`n_ctx=1048576`、`slots=4`、`max_tokens=262144`
- LiteLLM：`max_input=1048576`、`max_output=262144`（由 profile 渲染）
- 長上下文：`prompt_n=288,060`（超過舊 256K）、prefill 105.1 s、2,740 tok/s
- `smoke` PASS（cache_n 51）、`capabilities` 4/4

**Gorgon MTP vs DFlash2 A/B（2026-12-16）**

- 環境：SC117 UD-Q4_K_XL `a61b6957…`、Gufo 0.41.0、4×1048576、`MAX_TOKENS=262144`；
  `gufo-27b`（依使用者要求）與 `comfyui` 停止
- 指令：`HP_BENCH_THINKING=off HP_BENCH_TOKENS=256 HP_BENCH_CONCURRENCY="1 2 3 4"
  halopoint bench <profile>`，每個 profile 3 次獨立重啟
- 結果：MTP 91.3 / 135.5 / 171.4 / 201.1 tok/s、接受率 61.8%（5,022 / 8,129）；
  DFlash2 87.3 / 132.6 / 164.9 / 187.3 tok/s、接受率 60.8%（5,002 / 8,222）
- `/props`：`n_ctx=1048576`、`slots=4`、`max_tokens=262144`；MTP 載入 log
  `speculative=mtp draft_limit=7`，DFlash2 的 n 上限同為 7（controller clamp）
- 收尾：刪除 `~/docker-stacks/config/runtimes.d/gufo-35b-df2.conf`；`halopoint service up`
  → `halopoint use gufo-27b` → `halopoint use comfyui`；`service status` 三者
  `running/ready`，LiteLLM `/health` 35b/27b healthy，GTT 69.8 GiB / 160 GiB

**LiteLLM fallback 政策改為主機設定（2026-12-14）**

- Strix：`litellm.env` 設 `LITELLM_FALLBACKS="aeon,bbu"`，渲染出
  `gufo-35b`/`gufo-27b` → `aeon` → `bbu`、`num_retries: 1`
- Gorgon：維持嚴格模式（`fallbacks: []`、`num_retries: 0`），只重新渲染；
  `config.yaml` 差異僅註解
- 兩台同步到 `7de8360` + 本次提交，`max_parallel_requests` 35b=4、27b/aeon=1，
  `health_check_interval=120`
- 依 `hermes-workspace`／`hermes-agent-opc-deploy` 的架構（Gufo 6 sessions =
  **4 基本 + 2 溢出/壓縮**），Strix 的 35b 併發上限改為 **6**（跟隨 profile
  的 `SESSIONS`），Gorgon 維持 4；27b/aeon 仍為 1
- 驗證：Strix 以 6 個並行請求打 LiteLLM → **6/6 全部 200**、wall 0.72 s；
  渲染後 caps 為 6/1/1（Gorgon 4/1/1）
- 驗證：Strix 重啟後 `/health` 200（`gufo-27b` unhealthy 是按需啟動的預期值）、
  `litellm test gufo-35b` 401 / `model=gufo-35b`（0.14 s）、`/v1/models` 4 個別名

**LiteLLM 移除同機 LM Studio 後端（2026-12-11）**

- 症狀：LM Studio 手動關閉、沒有使用模型，但 `token-monitor` 仍顯示微幅 LMStudio 用量
- 原因：LM Studio 其實沒關（12/10 17:11 起執行，`llama-server` 13.2 GB RSS）；
  LiteLLM `background_health_checks: true` + `health_check_interval: 30` 對
  `model_list` 的每個後端每 30 秒送一次 `chat/completions(max_tokens=16)`，
  把 `lmstudio`（`@HOST_LAN_IP@:1234`）也包含在內。模型是被第一個健康檢查
  JIT 載入的，之後一直被保溫
- 規模：每天約 2,880 次；12/11 到 09:25 共 1,095 次 ≈ 31K tokens，
  正好等於 token-monitor 當天歸給 `lmstudio` 的量
- 處置：`lmstudio` 從 `model_list` 與 fallback 移除（`gufo-* → aeon → bbu`），
  `litellm.env` 移除 `LM_API_TOKEN` / `LM_MODEL_ID`
- 驗證：兩台 `/health` 200、healthy = 4 個後端、`/v1/models` 無 `lmstudio`；
  Gorgon 重啟後 LM Studio 75 秒內 0 次請求（重啟前每 30 秒一次）；
  `litellm test gufo-35b` 401 / 200 正常
- LM Studio 本體**未停止**（依規則只偵測不主動關）；GTT 仍被它佔用約 13 GB，
  需要時由使用者自行 Quit

**Gorgon Halo 部署（2026-12-10）**

- BIOS：UMA `Dedicated Graphics Memory` 由 160G → 1G（該板最低 0.5G，取 1G 與 Strix 一致）
- 驗證：`MemTotal 187,530 MiB (183.1 GiB)`、`VRAM 1024 MiB`、`GTT 163,840 MiB (160.0 GiB)`
- 模型：`rsync` 從 217 拉取 123 GB，13 個檔案，117 MB/s，18 分 37 秒
- `halopoint models verify`：11 個檔案全部 OK（46.6 秒，之後快取）
- 首次 `service up` **37 分 9 秒**——幾乎都花在從 ghcr.io 拉 `gufo-runtime` 映像；
  模型載入本身 `load_completed` 35b 36.7 s、27b 25.8 s
- 驗證：`service status` 兩條 Gufo `running/ready`、LiteLLM + Postgres running、
  ComfyUI `running/ready`（`:8188` = 200）
- `smoke` 35b / 27b：PASS（`cache_n` 51 / 81）
- `capabilities` 35b / 27b：各 4/4
- 無 key → **401**；`/v1/models` → `gufo-35b, gufo-27b, aeon, lmstudio, bbu`
- LiteLLM `lmstudio` 後端 = `http://192.168.23.207:1234/v1`（本機，已參數化）

> 2026-12-11 更新：`lmstudio` 已從 `model_list` 與 fallback 鏈移除；上面這行只描述
> 當時的狀態。原因：`background_health_checks` 每 30 秒對每個後端送一次 chat
> completion，會讓沒在用的 LM Studio 一直被 JIT 載入並被 token-monitor 記成用量。

**Strix BIOS v1.13 重開機（2026-12-10）**

- `cat /sys/class/drm/card1/device/mem_info_vram_total` → `1073741824`（1 GiB，平台最低值）
- `mem_info_gtt_total` → `114688` MiB（112 GiB，GRUB 設定不受 BIOS 影響）
- 開機後 `docker ps -a --filter name=halopoint` → **0 個容器**（`restart: "no"` 生效）
- `halopoint doctor` → `[ OK ] BIOS UMA 已是 1024 MiB`、`[ OK ] GTT 大小足夠`、結果全部通過
- `halopoint service up` → **86 秒**完成；`/health` healthy 4 個後端、`/ready` 1934/1935 皆 200
- `halopoint smoke` 35b / 27b → PASS（`cache_n` 51 / 81）
- 無 key 請求 → **401**

- Command: `./tests/lint.sh`
- Executed at: 2026-12-10（session close）
- Exit code: 0
- Result: 全部通過（bash 語法、profile 欄位、`models.lock` 11 筆、全 LF、機密檔未被追蹤）

- Command: `halopoint doctor`
- Exit code: 0
- Result: 全部通過（GTT 112 GiB；BIOS UMA 2 GiB 當時為 WARN，已於 BIOS 調為 1 GiB）

- Command: `halopoint service status`
- Result: `gufo-35b`、`gufo-27b` 皆 `running/ready`；litellm + postgres running；
  healthy = gufo-35b、gufo-27b、aeon、bbu（`lmstudio` 已於 2026-12-11 移除）
- 後端直連：`127.0.0.1:1934`、`1935` 都 `/ready=200`

- Command: `halopoint smoke gufo-35b` / `halopoint smoke gufo-27b`
- Result: 皆 PASS，第二次 `cache_n` = 51 / 81

- Command: `halopoint capabilities gufo-35b` / `halopoint capabilities gufo-27b`
- Result: 各 4/4 通過（tool call、`tool_choice=required`、vision、`json_object`）

- Command: `halopoint version`
- Result: `v1.0.0`，commit `4b50d06`

- Test environment: Minisforum MS-S1 Max 395，BIOS v1.13，Ubuntu 26.04.1 /
  kernel 7.0.0-48-generic / docker 29.10.1 / compose 5.8.1 /
  GTT 112 GiB (114688 MiB) / BIOS UMA 1 GiB (1073741824)
- Model: SC117 Qwen4-35B-A3B abliterated UD-Q4_K_XL（`a61b6957…`，blk.40 = 2026-12-07 MTP）、
  huihui Qwen3.8-27B abliterated（`ebbc66b4…`）+ z-lab DFlash2（`1a25c568…`）
- LiteLLM image: `docker.litellm.ai/berriai/litellm@sha256:fa0193a7d76e0c23df25d7dc1012724a18e833267242572001a7b470f4e1c982`
- Remaining unverified scope（本次未跑）：
  `bench` / `soak` 在 `--max-tokens 65536`、`--max-request-bytes 32 MiB` 之後未重測；
  LiteLLM Admin UI 實際登入與 virtual key 建立未驗證；
  fallback 在 `restart: "no"` 生效後未重做中斷測試；
  大圖（>8 MiB）經 LiteLLM 的 413 邊界未實測。

## Known issues

- BIOS UMA：MS-S1 Max 395（BIOS v1.13）最低只能 1 GiB，沒有 512 MiB 選項；已設為 1 GiB 並驗證 VRAM=1073741824。
- Gufo 不支援 KV cache 量化；KV 一律 f16，因此 context 與 host 記憶體直接相關。
- `--cache-ram-bytes` 低於 8 GiB 會出現 `ram_budget_below_context`（256K 需約 6.7 GiB）。
- 27B 為 dense：prefill 僅 35B 的 1/5，105K 冷 prompt 約 4 分鐘；decode 25.4 tok/s。
- LM Studio 與 Gufo 互斥，且**已不在 LiteLLM 的 `model_list`**；需要時直接連 `:1234`。
- `halopoint restart <profile>` 期間該 profile 中斷約 20–40 秒；`service restart` 會整組中斷。
- 曾觀察一次 `use` 在量測迴圈中失敗（stderr 被吞），重跑即成功；再發生需保留輸出。
