# 客戶端連線

## 端點

| 項目 | 值 |
|---|---|
| Base URL | `http://<HOST_LAN_IP>:1235/v1`（LiteLLM 入口） |
| Base URL（Tailscale tailnet） | Strix `http://100.88.111.217:1235/v1`、Gorgon `http://100.88.111.207:1235/v1`（MagicDNS 名稱見 [TAILSCALE.md](TAILSCALE.md)） |
| Base URL（Haruhi 區網代理） | Gorgon `http://192.168.35.12:1235/v1`、Strix `http://192.168.35.12:1234/v1`（給同區網、沒有 Tailscale 的電腦；見 [TAILSCALE.md](TAILSCALE.md)） |
| Model ID | `gufo-35b` |
| API Key | **必要**：`Authorization: Bearer <LITELLM_MASTER_KEY>`（無 key → 401） |

`halopoint env` 會直接印出這組設定。

```bash
curl -s -H "Authorization: Bearer $KEY" http://192.168.23.217:1235/v1/models | jq
halopoint litellm test gufo-35b      # 錯 key → 401、正確 key → 200
halopoint smoke                      # 直連 Gufo（127.0.0.1:1934），不經 LiteLLM
```

支援的路由：`/v1/chat/completions`、`/v1/responses`、`/v1/messages`（Anthropic 格式）、
`/v1/completions`、`/tokenize`、`/props`、`/slots`、`/metrics`。

## 思考強度（reasoning effort）

伺服器預設是 **`low`**（求快）。客戶端可在**單一請求**覆寫：

```json
{
  "model": "gufo-35b",
  "messages": [...],
  "reasoning_effort": "high"
}
```

實測（同一個 prompt，經 LiteLLM）：

| 請求 | 輸出 token | reasoning token |
|---|---:|---:|
| 不帶欄位（預設 low） | 61 | 48 |
| `reasoning_effort: high` | 95 | 82 |

⚠️ **不要在同一個對話中途切換**：`reasoning_effort` 是 prompt 的一部分，
換了就是另一個前綴，該對話的前綴快取會失效（整段重算）。請固定在**角色／會話層級**。

若 agent 不方便帶自訂欄位，另一條路是請我在 LiteLLM 增一個別名
（例如 `gufo-35b-deep`，在 `litellm_params` 固定 `high`），客戶端只要換 model 名稱。

## 為什麼只綁 LAN IP

Gufo 沒有認證，且會**忽略** `Authorization` header。因此本專案只把 port 綁在單一
LAN 位址（`HOST_LAN_IP`），不對 `0.0.0.0` 發佈。小團隊區網視為可信任邊界。

若要跨網段，前面加一層反向代理（TLS + 基本認證 + 速率限制），或走 SSH 通道：

```bash
ssh -N -L 1235:127.0.0.1:1235 eye@192.168.23.217
```

兩台 Halo 已用 Tailscale 解決跨網段：`tailscale serve` 在 `tailscale0`
上轉發 1235 到 LiteLLM，實際綁定不變、沒有對 `0.0.0.0` 發佈、沒有 Funnel，
只有 tailnet 內裝置可連（見 [TAILSCALE.md](TAILSCALE.md)）。

同區網（`192.168.35.0/24`）但沒有 Tailscale 的電腦，可經 Haruhi
（`192.168.35.12`）的 systemd + `socat` 代理連線：Gorgon `:1235`、Strix
`:1234`。代理只綁 Haruhi 的區網 IP；Haruhi 的 `tailscale0` 上沒有這兩個
listener，tailnet ACL 維持只放行 `tcp:1235`，SSH / AnyDesk / RustDesk 等
區網服務不需要因此開 tailnet ACL。細節見 [TAILSCALE.md](TAILSCALE.md)。

## Python

```python
from openai import OpenAI

client = OpenAI(base_url="http://192.168.23.217:1235/v1", api_key="unused")
r = client.chat.completions.create(
    model="gufo-35b",
    messages=[{"role": "user", "content": "hello"}],
    max_tokens=2048,
)
print(r.choices[0].message.content)
```

## opencode

```jsonc
{
  "provider": {
    "halopoint": {
      "npm": "@ai-sdk/openai-compatible",
      "options": { "baseURL": "http://192.168.23.217:1235/v1", "apiKey": "unused" },
      "models": {
        "gufo-35b": { "name": "Qwen4 35B-A3B (Halo)" }
      }
    }
  }
}
```

視覺輸入要自己宣告（見下節）：

```jsonc
"gufo-35b": { "name": "Qwen4 35B-A3B", "modalities": { "input": ["text", "image"] } }
```

## hermes-agent / dsh

```yaml
model:
  base_url: http://192.168.23.217:1235/v1
  name: gufo-35b
  api_key: <LITELLM_MASTER_KEY>   # 必填：無 key → 401；向管理者索取，或於 /ui 建立 virtual key
  context_length: 262144          # 與 model_info.max_input_tokens 一致
  supports_vision: true           # 只有需要圖片時
  # 輸出上限：agent.max_tokens ≤ 65536（上游 MAX_TOKENS）
```

> `halopoint env` 會在管理機上印出這組值（含 master key）。
>
> `reasoning_effort` 伺服器預設 `low`（求快）。要固定 `high` 請在 LiteLLM 建別名（例如
> `gufo-35b-deep`），**不要在對話中途切換**——它屬於 prompt 前綴，切換會讓整段前綴快取失效。

## 三個必知的坑

1. **model id 必須完全一致**：Gufo 對不符的 model id 直接回錯（不像 llama.cpp 默默接受）。
2. **thinking 會吃 token**：Qwen4 預設會思考，`max_tokens` 太小會出現
   `finish_reason=length` 且 `content` 為空。格式化輸出請給 ≥1024 tokens，
   或送 `chat_template_kwargs: {"enable_thinking": false}`。
3. **前綴快取很脆弱**：tools 清單順序、system prompt（含時間/工作目錄）、
   reasoning effort 任一變動都會讓 `cache_n` 歸零、整段歷史重算。
   把這些固定在角色層級，不要逐請求改。

## Claude Code

不建議：它每回合都會新增 system message，導致前綴快取完全失效、每輪重算整段
歷史。Codex / OpenAI SDK / opencode / hermes 都正常。

## 與 LM Studio 並存

* LM Studio 在 `:1234`（有 API token），halopoint 在 `:1235`，互不衝突。
  同機 LM Studio **不在 LiteLLM 的 `model_list`**（2026-12-11 移除），要用就直連 `:1234`。
* 但兩者**共用同一塊 GTT**：要跑滿血 Gufo 前，先在 LM Studio unload 模型。
  `halopoint use` 會檢查 `MemAvailable` 並在不足時拒絕啟動。
* 模型檔是兩份獨立副本，任一方刪除都不影響另一方。
