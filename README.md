# ai-halopoint-runtime-manager

在 **AMD Halo（Strix Halo 128 GB / Gorgon Halo 192 GB）** 單機上部署與管理
OpenAI 相容 AI 服務。目前引擎是 **Gufo v0.43.0**，模型是 **Qwen4-35B-A3B
abliterated（UD-Q4_K_XL）＋ 2026-12-07 官方 MTP 權重**。

概念上是 `ai-gb10-cluster-runtime-manager` 的單機版：同樣「profile 是唯一權威、
CLI 只是便利層」的分層，但**刻意沒有 cluster**，也**不做開機常駐**——由使用者
用 `halopoint` 手動管理。

**目前版本：v1.0.0**（見 [CHANGELOG.md](CHANGELOG.md)）。

```text
bin/halopoint              唯一入口
runtimes.d/*.conf          宣告式 profile（引擎、模型、ctx、sessions、快取）
scripts/hp-*               up / down / status / smoke / doctor / models / bench
config/halopoint.env.example
models.lock                模型 sha256（驗證用）
docs/                      主機前置、部署、模型來源、client、量測
tests/lint.sh              不需要 GPU 的靜態檢查
```

## 快速開始

```bash
# 1. 主機設定（每台一份，不進 git）
cp config/halopoint.env.example ~/docker-stacks/config/halopoint.env
chmod 600 ~/docker-stacks/config/halopoint.env
$EDITOR ~/docker-stacks/config/halopoint.env      # HOST_LAN_IP、MODEL_ROOT、GID

# 2. 讓 CLI 可用
ln -sfn ~/workspace/ai-halopoint-runtime-manager/bin/halopoint ~/bin/halopoint

# 3. 檢查與取得模型
halopoint doctor
halopoint models download gufo-35b
halopoint models verify

# 4. 啟動
halopoint use gufo-35b
halopoint smoke
```

服務位置：`http://<HOST_LAN_IP>:1235/v1`，model id `gufo-35b`。
兩台 Halo 的入口：

| 主機 | 區網入口 | Tailscale IP | MagicDNS |
|---|---|---|---|
| Strix Halo（217） | `http://192.168.23.217:1235/v1` | `100.88.111.217` | `mobius.tailfd3639.ts.net` |
| Gorgon Halo（207） | `http://192.168.23.207:1235/v1` | `100.88.111.207` | `mobiusgorgonhalo.tailfd3639.ts.net` |

Tailscale 入口為 `http://<Tailscale IP 或 MagicDNS>:1235/v1`，tailnet only（無 Funnel），
見 [docs/TAILSCALE.md](docs/TAILSCALE.md)。詳見 [docs/CLIENTS.md](docs/CLIENTS.md)。

同區網（`192.168.35.0/24`）但沒有 Tailscale 的電腦，可經 Haruhi
（`192.168.35.12`）的 TCP 代理連到兩台 Halo：Strix `http://192.168.35.12:1234/v1`、
Gorgon `http://192.168.35.12:1235/v1`（只綁 Haruhi 區網 IP，ACL 不變；見
[docs/TAILSCALE.md](docs/TAILSCALE.md)）。

## 給使用者（只需要這些）

`halopoint service up` / `down` / `status`，以及單一服務的
`start` / `restart` / `stop` / `status`。詳見 [docs/USER_QUICKSTART.md](docs/USER_QUICKSTART.md)。

**出問題不要自己修**：把 `halopoint service status` 的輸出貼給 AI，它會讀
[docs/AI_TROUBLESHOOTING.md](docs/AI_TROUBLESHOOTING.md) 處理。

## 版本策略

版本號在 `VERSION`（單一來源），發版時同步打 git tag `v<版本>`。

| 層級 | 何時升 |
|---|---|
| MAJOR | 破壞性變更：CLI 語意改變、profile 格式改變、對外契約（port／model id／認證）改變 |
| MINOR | 向後相容的新功能：新指令、新 profile、新引擎 |
| PATCH | 修正、參數微調、文件 |

流程：

```bash
# 1. 在 CHANGELOG.md 把 Unreleased 的內容移到新版本標題下
# 2. 更新 VERSION
# 3. commit
git tag -a v1.0.0 -m "halopoint v1.0.0"
git push origin main --tags && git push github main --tags
```

`halopoint version` 會印出 `VERSION` 內容、git 短 hash 與執行中的容器。

## 指令

| 指令 | 說明 |
|---|---|
| `halopoint service up` | **整組啟動**：`gufo-35b` + LiteLLM（含 `/ready`、`/health` 等待）；`gufo-27b` 改為按需（`halopoint use gufo-27b`） |
| `halopoint service down` | **整組停止**：LiteLLM + Gufo（含按需啟動的 27b；保留 pgdata） |
| `halopoint service status` | 整組狀態：profile、ComfyUI、LiteLLM、後端、記憶體 |
| `halopoint use/stop/status/logs comfyui` | 外部 stack（生圖／生影片），獨立開關；`service down` 會一併停止 |
| `halopoint service restart` | down → up |
| `halopoint list` | 列出 profile 與執行狀態 |
| `halopoint use <profile>` | 啟動並等到 `/ready`（互斥，會先停其他 profile） |
| `halopoint stop [profile]` | 停止 |
| `halopoint restart [profile]` | stop → use |
| `halopoint status [profile]` | 容器、`/props`、`/slots`、GTT、記憶體 |
| `halopoint logs [profile]` | follow log |
| `halopoint smoke [profile]` | 冒煙測試＋前綴快取驗證 |
| `halopoint bench [profile]` | C1–C4 吞吐與 KV 反推 |
| `halopoint c1-matrix [profile]` | 多 prompt 的 C1 矩陣（檢查 prompt 形狀的影響） |
| `halopoint prefill [profile]` | 長 prompt prefill 實測（`cache_prompt:false`） |
| `halopoint soak [profile]` | 壓力浸泡（預設 30 分鐘、C=4） |
| `halopoint env [profile]` | 印出 client 設定 |
| `halopoint doctor` | 主機／模型／容器健康檢查 |
| `halopoint models list\\|verify\\|ensure\\|import\\|download` | 模型管理 |

## Profile

| id | 模型 | 投機解碼 | 用途 |
|---|---|---|---|
| `gufo-35b` | SC117 UD-Q4_K_XL（含 12-07 MTP） | 內建 MTP | 預設 |
| `gufo-35b-df2` | 同上 ＋ DFlash2 drafter | DFlash2 | A/B 比較 |
| `gufo-35b-stock` | unsloth 官方 UD-Q4_K_XL | 內建 MTP | 權重 A/B 基準 |
| `gufo-27b` | Qwen3.8-27B abliterated（huihui） | off（無 MTP） | architect（1×256K、xhigh） |

## 檔案落點

| 內容 | 路徑 | 磁碟 |
|---|---|---|
| repo | `~/workspace/ai-halopoint-runtime-manager` | nvme1 |
| 模型（冷資料） | `/mnt/m88/halopoint_models/` | nvme0 |
| stack／快取／log | `~/docker-stacks/halopoint-<profile>/` | nvme1 |
| 主機設定 | `~/docker-stacks/config/halopoint.env` | nvme1 |

模型與快取分開兩顆 NVMe：讀權重走 nvme0，寫 disk cache 走 nvme1。
與 LM Studio 的 `/mnt/m88/ai_models/` **完全分開**，不會互相覆蓋。

## 兩平台實測（2026-12-10）

同一份 repo、同一組 profile、同樣參數；兩台各跑兩次取平均。條件：**兩顆模型同時常駐**
（生產狀態）、`thinking off`、256 output tokens、同一段 prompt、前綴快取命中。

單位：aggregate tok/s（含所有併發）。

| 指標 | Strix Halo 128 GB<br>GTT 112 GiB | Gorgon Halo 192 GB<br>GTT 160 GiB | 差異 |
|---|---:|---:|---:|
| `gufo-35b` C1 | 83.2 | **86.5** | +4% |
| `gufo-35b` C2 | 107.5 | **131.5** | +22% |
| `gufo-35b` C3 | 131.5 | **159.4** | +21% |
| `gufo-35b` C4 | 163.1 | **195.5** | +20% |
| `gufo-27b` C1 | 23.6 | **25.5** | +8% |

判讀：

- Gorgon 的優勢**大於**紙面頻寬差（273 vs 256 GB/s，僅 +6.7%），主因是記憶體餘裕：
  共存時 Strix 只剩約 32 GiB 可用、Gorgon 還有約 97 GiB。
- **Strix 單模型**時 35b 的 C4 是 197.5；兩模型共存降到 163 → 差距是「並存成本」，
  不是平台本身較慢。
- `gufo-27b` 是 dense 模型，兩平台都在 24–26 tok/s，差異在噪聲邊緣。
- 完整條件、逐次數據與歷史紀錄見 [docs/BENCHMARKS.md](docs/BENCHMARKS.md)。

## 重要限制

* **單機、無 cluster**：不支援多節點、不支援 TP。
* **無認證**：Gufo 忽略 API key，只綁 `HOST_LAN_IP:1235`，不對 `0.0.0.0` 發佈。
* **無常駐**：沒有 systemd unit；重開機後自行 `halopoint use`。
* `restart: on-failure:3`：GPU hang 會自動重啟，但主機重開不會自己起來。
* 與 LM Studio 共用 GTT；要跑滿血前先 unload 模型。

## 文件

* [docs/HOST_SETUP_AMD_HALO.md](docs/HOST_SETUP_AMD_HALO.md) — BIOS、kernel、GTT、權限
* [docs/DEPLOY_GUFO_v0.43.0.md](docs/DEPLOY_GUFO_v0.43.0.md) — 現行版本部署與參數
* [docs/DEPLOY_GUFO_v0.41.0.md](docs/DEPLOY_GUFO_v0.41.0.md) — 歷史：0.41.0 時代部署紀錄
* [docs/MODEL_QWEN4_ABLIT.md](docs/MODEL_QWEN4_ABLIT.md) — 模型來源、MTP 時間線、digest
* [docs/CLIENTS.md](docs/CLIENTS.md) — hermes / opencode / dsh 連線
* [docs/BENCHMARKS.md](docs/BENCHMARKS.md) — 量測紀錄
* [docs/FALLBACK_PLAN.md](docs/FALLBACK_PLAN.md) — Phase 2 設計與 fallback 概念
* [docs/LITELLM.md](docs/LITELLM.md) — LiteLLM 入口層：金鑰、UI、資料庫、疑難排解
* [docs/TAILSCALE.md](docs/TAILSCALE.md) — Strix / Gorgon Halo 的 Tailscale 入口：tailscale serve、tailnet 位址、Haruhi 區網代理、驗證
* [docs/USER_QUICKSTART.md](docs/USER_QUICKSTART.md) — 使用者快速卡（四個指令）
* [docs/AI_TROUBLESHOOTING.md](docs/AI_TROUBLESHOOTING.md) — **AI 用**的問題排除 runbook
* [docs/MODEL_SWAP.md](docs/MODEL_SWAP.md) — 換模型版本：check / update / rollback

## 驗證

```bash
./tests/lint.sh        # bash 語法、profile 欄位、models.lock 格式、CRLF
halopoint doctor       # 主機與模型（需在 Halo 主機上）
```
