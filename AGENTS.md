# AGENTS.md

## OpenCode 專案目的

`ai-halopoint-runtime-manager`：在 **AMD Halo 單機**（Strix Halo 128 GB /
Gorgon Halo 192 GB）上部署與管理 OpenAI 相容 AI 服務。

- 目標使用者：專案維護者本人與小型協作團隊（區網）。
- 目前引擎：Gufo v0.41.0；模型：Qwen4-35B-A3B abliterated UD-Q4_K_XL（含 2026-12-07 MTP）。
- OpenCode 的角色：撰寫／修改 CLI、profile、文件，並在 Halo 主機上驗證。
- 成功條件：在 Strix Halo 上 `halopoint use gufo-35b` 能拉起服務、
  `http://<HOST_LAN_IP>:1235/v1` 可用、`halopoint smoke` 證明前綴快取有效，
  且 `mtp` 與 `dflash2` 有可比較的量測數據。

## OpenCode 工作規則

- 修改任何專案檔案前，先讀取本檔與 `handoff.md`。
- **使用者回報故障時，先讀 `docs/AI_TROUBLESHOOTING.md`**，照它的分診流程處理；
  不要憑印象下指令。修完把「症狀／原因／處置／驗證」寫回 `handoff.md`。
- 使用者日常只會用 `halopoint service up/down/status` 與單一服務的
  `start/restart/stop/status`；其餘指令是給 agent 用的，不要要求使用者記。
- 變更保持小而可審閱，且必須與本次要求直接相關。
- 破壞性或不可逆操作前，先列出預計變更的檔案並取得確認。
- **不得存放密碼、API key、token、私鑰或內部憑證**；主機設定只存在
  `~/docker-stacks/config/halopoint.env`（不進 git）。SSH 一律使用金鑰。
- `git push`、部署、刪除、硬體控制、壓力測試等高影響操作前必須詢問。
- 不自動修改 BIOS、grub、防火牆、docker daemon 設定；`doctor` 只偵測並提示。
- 不停止使用者正在使用的 LM Studio；只做偵測與警告。

## 程式碼變更基準

- 先理解受影響的程式路徑再修改；不要在未確認共同成因前只修表象。
- 明確說明會影響實作或驗證結果的假設。
- 需求、安全性、測試目標或硬體行為有歧義時，先詢問。
- 優先重複使用既有腳本與 `hp-common.sh` 的 helper，再考慮新增。
- 優先使用標準函式庫、平台原生功能與已安裝的相依套件。
- 以能滿足實際需求的最小變更為準；不重構無關的程式碼、命名或格式。
- 修改後必須定義並執行對應的驗證。
- **版本**：`VERSION` 是唯一來源（SemVer）；動到功能/行為時先在 `CHANGELOG.md`
  的 `Unreleased` 加條目，發版時才改 `VERSION` 並打 tag。tag 與 push 需先取得同意。

## 專案結構（分層，不可混合）

```text
bin/halopoint          CLI 薄層（只做參數解析與呼叫 hp-*）
runtimes.d/*.conf      profile：唯一權威，不放 per-model 分支到腳本
scripts/hp-common.sh   共用：載入設定、驗證、渲染 compose、等待 /ready
scripts/hp-*.sh        單一職責的子指令
config/*.example       主機設定範本（實際檔在 ~/docker-stacks/config/）
models.lock            模型 sha256（驗證的唯一依據）
docs/                  主機、部署、模型、client、量測
```

規則：

- 不要在 `bin/halopoint` 裡硬寫模型或引擎邏輯。
- 新增引擎（例如 SGLang）＝新增 `runtimes.d/*.conf` 的 `ENGINE` 與對應渲染分支，
  CLI 指令不變。
- 渲染出的 compose／`.env` 只存在 `~/docker-stacks/halopoint-<profile>/`，
  repo 內不保存機器專屬產物。

## 驗證

```bash
./tests/lint.sh        # bash 語法、shellcheck（若裝）、profile 欄位、models.lock、CRLF
halopoint doctor       # 需在 Halo 主機（SSH: halopoint）
halopoint smoke        # 需服務已啟動
halopoint bench        # 需服務已啟動
```

- 沒有本次變更的最新驗證證據，不得聲稱工作已完成、已修正或已通過。
- 記錄實際指令、exit code、通過／失敗數量或觀察結果、image tag、模型 digest、
  以及尚未驗證的範圍。
- 診斷時需閱讀完整失敗輸出。
- 壓力、長時間或會影響正在運行的服務的驗證，執行前必須詢問。

## 專案特定備註

- 平台：Linux（Ubuntu 26.04）+ Docker；腳本一律 bash。
- 主機：`halopoint`（`192.168.23.217`）與 `halopoint-207`（`192.168.23.207`），皆以 SSH 金鑰登入。
- Strix Halo：GTT 112 GiB（`gttsize=114688`）、BIOS UMA 1 GiB（v1.13）；
  Gorgon Halo：GTT 160 GiB（`ttm.pages_limit=41943040`）、BIOS UMA 1 GiB。
- 單機設定差異走 `~/docker-stacks/config/runtimes.d/<id>.conf` 覆寫，不改 repo。
- 模型在 nvme0（`/mnt/m88/halopoint_models`，冷資料），快取在 nvme1（`~/docker-stacks`）。
- `/mnt/m88/ai_models` 屬於 LM Studio，**不改動、不刪除**；只可作一次性唯讀複製來源。
- Gufo 沒有認證：port 只綁 `HOST_LAN_IP`，不可改 0.0.0.0。
- 兩台 Halo 都有 Tailscale 1.106.6：Strix `100.88.111.217`、Gorgon `100.88.111.207`；
  LiteLLM 各經 `tailscale serve --tcp=1235` 給 tailnet（tailnet only，無 Funnel）。
  不要改 LiteLLM/Gufo 的綁定；細節見 `docs/TAILSCALE.md`。
- Haruhi（`192.168.35.12`、tailnet `100.88.111.12`）用 systemd + `socat` 把兩台 Halo
  的 LiteLLM 給同區網沒有 Tailscale 的電腦（Strix `:1234`、Gorgon `:1235`，只綁 Haruhi
  區網 IP）；tailnet ACL 維持只放行 `tcp:1235`，SSH/AnyDesk/RustDesk 等區網服務不需
  放行。Haruhi 的 `tailscaled` 停掉時 proxy 仍 active 但連線失敗。見 `docs/TAILSCALE.md`。
- GTT 與 UMA 依主機而異（見上）；不要假設兩台相同。
- 專案不做開機常駐；不要新增 systemd unit 或 `unless-stopped`，除非使用者明確要求。
- **不要在 `~/` 留下散檔**：暫存腳本放 `/tmp`，需要保留的備份放
  `~/docker-stacks/backups/`，長期產物放 `~/docker-stacks/`。任務結束前檢查
  `find ~ -maxdepth 1 -type f ! -name '.*'` 應為空。
