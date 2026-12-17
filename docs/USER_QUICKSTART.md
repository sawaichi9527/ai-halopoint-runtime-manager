# 使用者快速卡（只需要這四個指令）

```bash
halopoint service up        # 開機後：整組啟動（gufo-35b + LiteLLM；27b 按需）
halopoint service down      # 關機前：整組停止
halopoint service status    # 現在有沒有在跑、對外入口是否正常
```

單一服務（很少需要）：

```bash
halopoint restart <profile>     # 例如 halopoint restart gufo-35b
halopoint stop    <profile>
halopoint use     <profile>     # 啟動並等到 ready
halopoint status  <profile>
```

profile 只有四個：`gufo-35b`（主力）、`gufo-27b`（architect）、
`gufo-35b-df2`（A/B）、`gufo-35b-stock`（官方權重對照）。

## 對外連線

```text
base_url : http://192.168.23.217:1235/v1
model    : gufo-35b 或 gufo-27b
header   : Authorization: Bearer <key>      ← 沒有 key 會 401
```

兩台 Halo 的 tailnet 入口（model 與 header 同上）：

```text
Strix  : http://100.88.111.217:1235/v1
Gorgon : http://100.88.111.207:1235/v1
```

同區網（`192.168.35.0/24`）但沒有 Tailscale 的電腦，可經 Haruhi 代理
（model 與 header 同上）：

```text
Strix  : http://192.168.35.12:1234/v1
Gorgon : http://192.168.35.12:1235/v1
```

## 出問題時

**不要自己下指令去修。** 把下面三樣貼給 AI（OpenCode / 其他 agent）：

1. `halopoint service status` 的輸出
2. 你看到的錯誤訊息（或客戶端畫面）
3. 發生前你做了什麼（例如剛重開機、剛換模型）

AI 會讀 `docs/AI_TROUBLESHOOTING.md` 處理；那份文件裡有完整的判斷流程與修復步驟。
