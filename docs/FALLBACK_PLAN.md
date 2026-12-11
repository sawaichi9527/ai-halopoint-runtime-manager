# Fallback 計畫（Phase 2，**已實作 2026-12-10**）

> 現況：LiteLLM 已在 `192.168.23.217:1235` 運作（Postgres 存 key），
> Gufo 移到 `127.0.0.1:1934`（35b）與 `1935`（27b）。
> 本文件保留設計理由與當時的決策過程；實際設定見 `docs/LITELLM.md`。
> fallback 已實測：停掉 35b → 請求落到 `aeon`（3.41 s）；恢復後 20 s 內回到主線。
> **2026-12-11 更新**：同機 `lmstudio` 已從 `model_list` 與 fallback 鏈移除，
> 現在是 `gufo-35b` / `gufo-27b` → `aeon` → `bbu`（理由見 `docs/LITELLM.md`）。

## 為什麼用 LiteLLM 而不是 Caddy

| 需求 | Caddy | LiteLLM |
|---|---|---|
| Bearer key 驗證 | 可以 | 可以（原生 + 每人一把） |
| 多後端、有順序的 fallback | ❌ | ✅ |
| 冷卻（cooldown）、重試、timeout | ❌ | ✅ |
| 每把 key 額度／用量 | ❌ | ✅ |
| 多模型別名（worker / architect） | ❌ | ✅ |

Caddy 只適合當 TLS/限流的外層；路由與備援交給 LiteLLM。

## 拓撲

```text
clients ──► LiteLLM :1235 ──┬─ gufo-35b       127.0.0.1:18080
                            ├─ gufo-27b       127.0.0.1:18081
                            └─ fallback 鏈（見下）
```

兩個 Gufo 容器在 Phase 2 改成**只綁 loopback**（`PORT=18080` / `18081`、
`BIND_ADDR=127.0.0.1`），對外只剩 LiteLLM。

## fallback 順序（依使用者指定）

```text
gufo-35b → aeon → LMStudio → BBU
```

| 順位 | 名稱 | 位址 | 認證 | 備註 |
|---|---|---|---|---|
| 1 | `gufo-35b` | `127.0.0.1:18080/v1` | 無 | 本機 Gufo |
| 2 | `aeon` | `http://192.168.23.215/v1` | `VLLM_API_KEY` | GB10 叢集，model id `aeon` |
| 3 | `lmstudio` | `http://192.168.23.217:1234/v1` | `LM_API_TOKEN` | 同機 LM Studio |
| 4 | `bbu` | `http://192.168.23.161:1234/v1` | 待確認 | 小型算力 |

```yaml
model_list:
  - model_name: gufo-35b
    litellm_params: { model: openai/gufo-35b, api_base: http://127.0.0.1:18080/v1, api_key: unused }
  - model_name: aeon
    litellm_params: { model: openai/aeon, api_base: http://192.168.23.215/v1, api_key: os.environ/VLLM_API_KEY }
  - model_name: lmstudio
    litellm_params: { model: openai/<lmstudio-model-id>, api_base: http://192.168.23.217:1234/v1, api_key: os.environ/LM_API_TOKEN }
  - model_name: bbu
    litellm_params: { model: openai/<bbu-model-id>, api_base: http://192.168.23.161:1234/v1, api_key: os.environ/BBU_API_KEY }

litellm_settings:
  fallbacks:
    - gufo-35b: ["aeon", "lmstudio", "bbu"]
  context_window_fallbacks:
    - gufo-35b: ["aeon"]          # 超過 256K 的 prompt 直接走 aeon
  num_retries: 1
  request_timeout: 600

router_settings:
  allowed_fails: 2
  cooldown_time: 60
```

`fallbacks` 是**依列出順序**嘗試；`429`（Gufo 佇列滿）、`503`（`device_lost` /
載入中）、timeout 都會觸發換手。

## 服務回來時怎麼偵測

LiteLLM 有兩條路徑，**兩條都要開**：

### 1. 被動：cooldown 到期

失敗的 deployment 進入冷卻（`cooldown_time`，上面設 60 秒）。冷卻到期後，下一個
請求會**再試一次**主模型：

* 成功 → 自動恢復為主線；
* 失敗 → 重新進入冷卻，繼續走 fallback。

代價是「恢復後的第一個請求」可能仍被送到備援，偵測延遲 ≈ `cooldown_time`。

### 2. 主動：背景健康檢查（建議）

```yaml
general_settings:
  background_health_checks: true
  health_check_interval: 30      # 秒；預設 300，這裡調短
  health_check_details: true
```

LiteLLM 會定期對每個 deployment 發測試請求（會花掉少量 token），把結果快取起來，
`GET /health` 直接回上次結果。**健康檢查成功會把 deployment 標回健康**，流量在
下一個請求就會回到主模型，不必等冷卻，也不會有使用者請求白白失敗。

手動查詢：

```bash
curl -s http://127.0.0.1:1235/health -H "Authorization: Bearer $LITELLM_MASTER_KEY" | jq
```

## 三個必須知道的限制

1. **串流中斷不能無痛切換**：一旦開始串流（SSE）才失敗，客戶端會收到截斷；
   fallback 只在連線、首個 token 之前發生作用。
2. **同機 LM Studio 會搶 GTT**：Gufo 還活著、只是回 429 時，LM Studio 沒有記憶體
   可載入，fallback 大概會失敗。真正有效的是 Gufo 掛掉、記憶體釋放之後。
3. **健康檢查會佔用 session**：每 30 秒一次測試請求，在 4 sessions 的 Gufo 上
   影響很小，但 `health_check_interval` 不要設到 5 秒以下。

## 對 repo 的改動（Phase 2 才做）

1. 新增 `runtimes.d/gufo-27b.conf`（1 × 256K）。
2. profile 增加 `MODE=exclusive|shared`；`use` 只停 exclusive 的 profile。
3. 渲染 compose 時多一個 `litellm` service，並產生 `litellm-config.yaml`。
4. `halopoint env` 改印 LiteLLM 的 base_url + key 提示。
5. `doctor` 檢查 LiteLLM `/health` 與 fallback 鏈完整性。
6. `smoke --fallback-test`：停掉 gufo-35b，確認請求落到 aeon。

## 容量前提

worker 4×256K（58.6 GiB）＋ architect 1×256K（37.3 GiB）＋ OS 8 GiB ≈ **104 GiB**，
因此 GTT 需調到 **112 GiB**（見 `docs/HOST_SETUP_AMD_HALO.md`）。
