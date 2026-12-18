# AI 問題排除指南（runbook）

> **讀者：AI agent。** 使用者只會回報「不能用」「沒反應」「重開機後怪怪的」。
> 你的工作是照這份文件分診、修復、驗證，並把結果寫回 `handoff.md`。
> 一般使用者不會、也不應該學這些指令。

## 0. 你的行為準則

1. **先蒐證再動手**。不要因為看到一個錯誤就重啟。
2. 破壞性操作（刪資料庫、刪快取、`--purge`、`git push`、改 profile 的 context/sessions）
   **先說明影響並取得同意**。
3. **沒有本輪驗證證據，不得宣稱修好**。每個修復段落都附「最小驗證」，照做。
4. 不要手改 `~/docker-stacks/halopoint-*/docker-compose.yml`——那是渲染產物，
   下一次 `use` 會覆蓋。要改就改 repo 的 `scripts/hp-common.sh` / `scripts/hp-litellm.sh`。
5. 不要把任何金鑰寫進 repo、log 或 commit；金鑰只在
   `~/docker-stacks/config/{halopoint.env,litellm.env}`（皆 600）。
6. Gufo **沒有認證**，它的 port 只能是 `127.0.0.1`（1934/1935…）。
   對外一律經 LiteLLM（1235）。

## 1. 系統結構（先讀這段）

| 元件 | 位址 | 角色 | 重啟策略 |
|---|---|---|---|
| LiteLLM | `192.168.23.217:1235`（API + `/ui`） | 唯一對外入口，Bearer key、別名、fallback | `no`（手動） |
| Postgres 16 | `127.0.0.1:5433` | LiteLLM 的 key／用量資料庫 | `no`（手動） |
| gufo-35b | `127.0.0.1:1934` | Qwen4-35B-A3B（4×256K，MTP） | `on-failure:3` |
| gufo-27b | `127.0.0.1:1935` | Qwen3.8-27B（1×256K，DFlash2） | `on-failure:3` |
| gufo-35b-df2 / -stock | 1936 / 1937 | A/B 用，`exclusive` | `on-failure:3` |

* 對外 `gufo-35b` / `gufo-27b` 是 **LiteLLM 的別名**，不是 Gufo 的 port。
* fallback 鏈：`gufo-35b`、`gufo-27b` → `aeon`（192.168.23.215:1234）→ `bbu`
  （192.168.23.161:1234）。同機 LM Studio 不在鏈上（見 `docs/LITELLM.md`）。
* **重開機後什麼都不會自動起**，必須 `halopoint service up`。
* 兩台 Halo 都有 Tailscale 入口：Strix `http://100.88.111.217:1235`、
  Gorgon `http://100.88.111.207:1235`（Gorgon 的區網位址為 `192.168.23.207`；
  tailnet only，見 `docs/TAILSCALE.md`）。`tailscaled` 是 host 層 systemd
  服務（開機自動起），與 LiteLLM 無關：LiteLLM 沒跑時 tailnet 入口一樣連不上，
  仍要 `halopoint service up`。
* 同區網但沒有 Tailscale 的電腦可走 Haruhi（`192.168.35.12`）代理：
  Strix `:1234`、Gorgon `:1235`（haruhi 的 `strix-lan-proxy` /
  `gorgon-lan-proxy`，host 層 systemd）。Haruhi 的 `tailscaled` 在跑才通；
  `tailscaled` 沒跑時 proxy 仍 active 但連線失敗。健康檢查看
  `http://192.168.35.12:1234/health/liveliness`（Strix）與 `:1235`（Gorgon），
  200 才正常；詳見 `docs/TAILSCALE.md`。

相關檔案：

```text
repo        ~/workspace/ai-halopoint-runtime-manager
profiles    runtimes.d/*.conf
設定        ~/docker-stacks/config/halopoint.env、litellm.env（600）
模型        /mnt/m88/halopoint_models/
部署產物    ~/docker-stacks/halopoint-<profile>/、halopoint-litellm/
log         ~/docker-stacks/logs/
digest      models.lock（repo 內，唯一權威）
```

## 2. 30 秒分診

```bash
halopoint service status          # profile 狀態 + LiteLLM /health + 後端 + 記憶體
```

依結果走：

| 觀察 | 往哪走 |
|---|---|
| 全部沒跑 | §4.1 整組啟動 |
| Gufo `running` 但 `ready=-` | §3.1 一直不 ready |
| `list` 裡 `exited` 而不是 `running` | §3.2 容器退出 |
| LiteLLM 沒跑但 Gufo 在跑 | §4.2 只起入口 |
| `/health` 有 unhealthy 的 gufo | §3.3 單一後端不健康 |
| 客戶端 401 | §3.4 認證 |
| 客戶端 429 / 503 | §3.5 過載 / device_lost |
| 一直回 aeon 的答案 | §3.6 靜默 fallback |
| 重開機後「什麼都沒有」 | 這是**預期行為**（§4.1） |

## 3. 症狀 → 原因 → 處置

### 3.1 Gufo `running` 但 `/ready` 一直不回來

```bash
docker logs --tail 60 halopoint-gufo-35b
curl -s http://127.0.0.1:1934/props
```

| log 關鍵字 | 原因 | 處置 |
|---|---|---|
| `No text provider found for model architecture` | 量化型別不被 Gufo 接受（Qwen4 只吃 expert 為 Q4_K/Q5_K/Q6_K/Q5_1/Q8_0） | 換回 UD-Q4_K_XL；見 `docs/MODEL_QWEN4_ABLIT.md` |
| `ram_budget_below_context` | `CACHE_RAM_BYTES` 太小 | 調回 8 GiB（profile） |
| `insufficient_memory` / 主機可用記憶體 < 2 GiB | 與其他服務搶記憶體 | 先 `halopoint service down` 再單獨起 |
| 載入卡住超過 3 分鐘 | 磁碟或快取異常 | §4.3 快取重置 |
| `unknown option` / `unexpected argument` | profile 與 Gufo 版本 CLI 不相容 | 對照 `docs/DEPLOY_GUFO_v0.43.0.md` 與 profile/override |

### 3.2 容器 exit

```bash
docker inspect -f '{{.State.ExitCode}} {{.State.Error}}' halopoint-gufo-35b
```

| Exit | 意義 | 處置 |
|---|---|---|
| 75 / `device_lost` | GPU hang，`on-failure` 會自動重試 3 次 | 仍失敗 → 重開機（GPU 需重置） |
| 1 + 參數錯誤 | profile/compose 與版本不符 | 修 repo 的渲染，再 `halopoint use <profile>` |
| 1 + 檔案不存在 | 模型檔被移走或掛載失敗 | `halopoint models check <profile>`、確認 `/mnt/m88` 已掛載 |

### 3.3 單一後端 unhealthy（`/health` 有 unhealthy）

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:1934/ready   # 1935 同理
```

* `000` → 該 Gufo 沒跑：`halopoint use gufo-35b`。
* `503` → 載入中或 device_lost：看 §3.1／§3.2。
* `/health` 只會列出 `gufo-35b`、`gufo-27b`、`aeon`、`bbu`；同機 LM Studio 已不在
  `model_list`，不會再出現 `lmstudio` 的 unhealthy 項目。

### 3.4 客戶端 401

```bash
grep -c LITELLM_MASTER_KEY ~/docker-stacks/config/litellm.env   # 應為 1
halopoint litellm test gufo-35b                                  # 錯 key 401、對 key 200
```

* key 正確仍 401 → 改過 env 沒重啟：`halopoint litellm restart`。
* 使用者忘記 key → 從 `litellm.env` 取（**不要貼到公開頻道**）。

### 3.5 429 / 503

| 代碼 | 意義 | 處置 |
|---|---|---|
| 429 | Gufo 佇列滿（`--max-pending`） | 正常保護；LiteLLM 會 fallback。要更多併發 → 調 `SESSIONS`（注意 host 記憶體預算） |
| 503 `insufficient_memory` | 主機可用 < 約 2 GiB | 停掉不需要的 profile |
| 503 `device_lost` | GPU 重置 | `halopoint restart <profile>`；重複發生 → 重開機 |

### 3.6 答案一直來自 aeon（靜默 fallback）

```bash
halopoint litellm status      # 看 healthy / unhealthy
docker logs --tail 30 halopoint-litellm | grep -i fallback
```

主後端不健康就會一直走備援。修好主後端後，**健康檢查每 30 秒**會把流量帶回；
急的話 `halopoint litellm restart`。

## 4. 復原程序

### 4.1 整組啟動（最常用）

```bash
halopoint service up
```

### 4.2 只起入口（Gufo 已在跑）

```bash
halopoint litellm start
```

### 4.3 快取重置（斷電後起不來的第一招）

```bash
halopoint cache list                       # 先看大小
halopoint cache reset gufo-35b             # 改名為 cache.bak-<UTC>（可逆）
halopoint cache reset gufo-35b --purge     # 確定不要了才刪
```

預設改名而不是刪除，是為了保留現場；確認新快取正常後再手動清舊的 `.bak`。

### 4.4 換回舊模型版本

```bash
halopoint models check  gufo-35b     # 看遠端 vs 本機
halopoint models rollback gufo-35b   # 還原上一次 update 前的檔案與 models.lock
```

### 4.5 資料庫壞掉（最後手段，會遺失 key 與用量）

```bash
docker logs --tail 50 halopoint-litellm-db
docker logs --tail 50 halopoint-litellm | grep -i prisma
```

> 查詢資料庫要指定 socket：`docker exec -it halopoint-litellm-db psql -h 127.0.0.1 -p 5433 -U litellm -d litellm`。
> 直接 `psql` 會找 `/var/run/postgresql/.PG.SQL.5432` 而失敗——那是**客戶端預設值**，
> 不是服務設定；Postgres 只綁 `127.0.0.1:5433`。

若確認 pgdata 損壞：

```bash
halopoint litellm stop
docker volume rm halopoint-litellm_pgdata      # ⚠️ 需使用者同意
halopoint litellm start                        # 重建空資料庫
```

LiteLLM 會重新 migrate；`LITELLM_MASTER_KEY` 仍可用，但**虛擬 key 與用量紀錄消失**。

### 4.6 GPU 卡死

```bash
dmesg | tail -50 | grep -i amdgpu
```

若出現 ring timeout / reset 且無法恢復，**只能重開機**（需使用者同意）。

## 5. 每種修復後的最小驗證

```bash
halopoint service status                 # 或單一：halopoint status <profile>
halopoint smoke gufo-35b                 # cache_n > 0 才算前綴快取正常
halopoint litellm test gufo-35b          # 401 → 200 的路徑
curl -s -H "Authorization: Bearer $KEY" http://192.168.23.217:1235/v1/models | head -c 200
```

至少要有：容器 `running/ready`、`/health` 有 healthy 的目標後端、`smoke` PASS。

## 6. 回歸量測（懷疑變慢時）

```bash
halopoint bench     gufo-35b          # C1–C4
halopoint quality   gufo-35b          # 12 題判分（low vs high）
halopoint prefill   gufo-35b          # 長 prompt prefill
halopoint soak      gufo-35b          # 30 分鐘壓力（會佔用資源）
```

歷史數字在 `docs/BENCHMARKS.md`；差異超過 10% 才值得追。

## 7. 不要自己決定的事

| 情況 | 為什麼要問人 |
|---|---|
| 刪 `pgdata`、`rm -rf` 任何模型或快取備份 | 不可逆 |
| 改 profile 的 `CONTEXT` / `SESSIONS` / `CACHE_RAM_BYTES` | 會改變記憶體預算與併發行為 |
| 改 GTT（`amdgpu.gttsize`）或 BIOS | 需重開機、屬主機層 |
| 新增／更換模型（`models update`） | 會中斷服務，且要人工更新文件 digest |
| `git push` | 依專案規則需同意 |

## 8. 收尾

修完之後：

1. 把「症狀／原因／做了什麼／驗證結果」寫進 `handoff.md`（含指令與輸出摘要）。
2. 若修的是程式（repo 內），`./tests/lint.sh` 要通過。
3. commit 前先確認沒有金鑰被加進去。
