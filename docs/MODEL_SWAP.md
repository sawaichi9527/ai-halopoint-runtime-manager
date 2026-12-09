# 換模型版本（halopoint models update）

換 `gufo-35b` / `gufo-27b` 這類模型的版本時，要同步四件事，缺一就會出現
「服務跑著舊檔、`models.lock` 說新檔、文件寫第三個版本」的情況：

1. 模型檔案（可能 2–3 個：主檔、mmproj、drafter）
2. `models.lock` 的 sha256
3. 執行中的容器（必須重啟才會讀到新檔）
4. 文件裡的 digest 與量測紀錄

`halopoint models update` 一次處理 1–3，第 4 項刻意留給人（避免自動宣稱數字）。

## 用法

```bash
halopoint models check  gufo-35b    # 只比對（唯讀，不改任何東西）
halopoint models update gufo-27b    # 有新版才動作
halopoint models rollback gufo-27b  # 還原上一次 update 前的版本
```

`check` 會逐檔顯示 `CURRENT / REMOTE / STATUS`，有差異時 exit code 非 0，可放進 CI 或 cron 檢查。

## update 做什麼

```text
1. 用 HF API（MODEL_REPO @ MODEL_REV）取每個檔案的 LFS sha256 與大小
2. 與 models.lock 比對；全部相同 → 直接結束（不重啟、<1 秒）
3. 下載到 <model dir>/.incoming（支援續傳）
4. 逐檔驗 sha256，不符就中止（服務完全沒被動到）
5. 停止 profile（替換執行中的檔案必須先停）
6. 把舊檔 reflink 備份到 <model dir>/.previous/<UTC>/（含 models.lock 快照）
7. 換上新檔、重寫 models.lock（保留註解、依路徑排序）
8. `models verify --force` 全量驗證
9. 重新啟動 profile 並等 /ready
```

任何一步失敗都會停在該步，**不會留下「檔案換了但 lock 沒換」的半套狀態**——
lock 只在所有檔案驗證通過後才重寫。

## profile 需要什麼

```bash
MODEL_REPO="SC117/Qwen4-35B-A3B-abliterated-UD-GGUF"
MODEL_REV="main"                     # 建議之後 pin 到 commit sha
DFLASH_REPO="gufo-org/Qwen4-35B-A3B-DFlash2-GGUF"   # 只有需要 drafter 的 profile
# 選用：MMPROJ_REPO / MMPROJ_REMOTE_FILE / DFLASH_REMOTE_FILE
```

**檔名必須與 profile 的 `MODEL_FILE` / `MMPROJ_FILE` / `DFLASH_FILE` 相同。**
上游若改檔名，請先改 profile（這是刻意的人工步驟，避免自動改名造成混亂）。

## 換版本後的檢查清單

1. `halopoint models check <profile>` 應顯示 `up-to-date`
2. `halopoint doctor` 全綠
3. `halopoint smoke <profile>`：`cache_n > 0`
4. `halopoint capabilities <profile>`：工具呼叫／vision／JSON 輸出四項全過
5. `halopoint quality <profile>`（若換的是 35b）：正確率沒有退步
6. 把新的 digest 與量測寫進 `docs/MODEL_QWEN4_ABLIT.md`、`docs/BENCHMARKS.md`、`handoff.md`
7. commit + push（Forgejo / GitHub）

## 備份與還原

* 備份在 `<MODEL_ROOT>/<model dir>/.previous/<UTC>/`，使用 reflink 時幾乎不佔空間。
* `rollback` 取**最新**一份備份還原（含 models.lock），並重新啟動。
* 備份不會自動清理；確認新版本穩定後，可自行刪掉舊的 `.previous/*`。

## 注意

* 換版本會讓前綴快取失效（模型變了），第一次回應會是冷的。
* LiteLLM 的別名（`gufo-35b` / `gufo-27b`）與 port 都不變，**客戶端不需要改設定**；
  換檔期間服務中斷約 30–60 秒，LiteLLM 會把請求導向 `aeon`。
