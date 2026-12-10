# ComfyUI（外部 stack）

ComfyUI 不是 Gufo 的一部分，它是你自己維護的既有 stack。halopoint 用
**`ENGINE=compose`** 包裝它，只做「啟動／停止／看狀態／看 log」，不改它的
compose、不改 project name、不搬檔案。

## 目前位置（Gorgon Halo）

```text
stack    ~/docker-stacks/comfyui-gfx1151-rocm/
compose  docker-compose.yml（project name = 目錄名 comfyui-gfx1151-rocm）
影像     forgejo.example.com/chohan/comfyui-gfx1151-rocm:rocm10.1-py312-torch2.12-comfyui0.45.0
埠       0.0.0.0:8188
模型     /mnt/m88/ai_models（與 LM Studio 共用，231 GB）
```

## 指令

```bash
halopoint use    comfyui      # 啟動（等 :8188 回應）
halopoint status comfyui      # 容器與健康狀態
halopoint logs   comfyui      # follow log
halopoint stop   comfyui      # 只停 ComfyUI，不影響 LLM
```

## 與 `service` 的關係（刻意的不對稱）

| 指令 | 是否包含 ComfyUI | 原因 |
|---|---|---|
| `halopoint service up` | **否** | 生圖／生影片是獨立工作流，不該被 LLM 啟動連帶拉起 |
| `halopoint service down` | **是** | 「全部收工」要保證 GPU／記憶體被釋放 |
| `halopoint service status` | 顯示（唯讀） | 讓你知道它是否在跑 |

## 為什麼不改它的 compose

* project name 由目錄名決定；若改 `-p`，會產生**新的容器**並把舊的變成孤兒。
* 它有 `.env`、`asset-profiles.json`、`custom_nodes`，都是你的資產，搬進 repo 只會
  增加同步負擔。
* 它的 `restart: on-failure` 本來就不會在開機時自動啟動，符合本專案「手動管理」原則。

## 記憶體共存

Gorgon Halo（192 GB、GTT 160 GiB）下：

| 服務 | 約略佔用 |
|---|---:|
| `gufo-35b` + `gufo-27b` | 68 GiB GTT |
| ComfyUI（載入模型後） | 依模型 8–24 GiB |

`halopoint doctor` 會在 ComfyUI 執行時提示目前 GTT 使用量，但**不做硬性阻擋**——
是否同時跑由你決定。

## 疑難排解

| 症狀 | 處理 |
|---|---|
| `:8188` 不回 200 | `halopoint logs comfyui`；若是模型載入中，等 1–2 分鐘 |
| 啟動失敗、port 被佔用 | `ss -ltn | grep 8188`；確認沒有舊容器殘留 |
| 顯示 `absent` | 尚未啟動；`halopoint use comfyui` |
| 與 LLM 一起跑時 OOM | 先 `halopoint stop comfyui`，或降低 LLM 的 `SESSIONS`/`CONTEXT` |
