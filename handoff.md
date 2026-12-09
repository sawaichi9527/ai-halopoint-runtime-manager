# Handoff

## Current status

2026-12-09：repo 骨架、CLI、profile、文件與靜態檢查已建立；模型 shard1 於主機
背景下載中（`/mnt/m88/halopoint_models/.../shard1.gguf.part`）。尚未第一次啟動容器。

## Completed

- SSH 金鑰 `~/.ssh/id_ed25519_halopoint` 已裝入 `halopoint`（192.168.23.217）的
  `authorized_keys`，`~/.ssh/config` 已有 `Host halopoint`。
- 主機盤點：Ubuntu 26.04.1、kernel 7.0.0-48、firmware 20260319、docker 29.10.1、
  compose v5.8.1、GTT 100 GiB、VRAM 2 GiB、eye ∈ video/render/docker。
- 建立 `bin/halopoint`、`scripts/hp-*`、`runtimes.d/*.conf`、`config/*.example`、
  `models.lock`、`docs/*`、`tests/lint.sh`、`README.md`、`AGENTS.md`。
- 主機目錄：`/mnt/m88/halopoint_models/qwen4-35b-a3b-ablit/`（shard2 與 mmproj 已
  以 reflink 複製，sha256 與 HF 一致）。

## In progress

- shard1 重新下載（整合 2026-12-07 MTP），目標 sha256
  `93808e18f16e4b34ed3a40d016f1eaa4464e520ccc4b247cba1d842d71137f4a`。

## Next actions

1. 下載完成後 `sha256sum` 比對、改名（去掉 `.part`），`halopoint models verify`。
2. `halopoint doctor` 全綠。
3. `halopoint use gufo-35b` → `/ready` 200。
4. `halopoint smoke` 兩次，確認第二次 `cache_n > 0`。
5. `halopoint bench`（mtp），再切 `gufo-35b-df2` 做 A/B（需先下載 drafter）。
6. 把數字寫進 `docs/BENCHMARKS.md`，更新本檔。

## Validation evidence

- Command: `ssh halopoint 'sha256sum …'`（LM Studio 來源檔）
- Executed at: 2026-12-09 18:35 (+08)
- Exit code: 0
- Result: shard1 `2289d497…`（舊 MTP）、shard2 `419b9385…`、mmproj `db3ccef7…`
- Passed / Failed / Skipped: shard2/mmproj 通過；shard1 需重下
- Test environment: Ubuntu 26.04.1 / kernel 7.0.0-48 / docker 29.10.1
- Model: Qwen4-35B-A3B abliterated UD-Q4_K_M（SC117）
- Remaining unverified scope: 服務啟動、前綴快取、吞吐量測

## Known issues

- GTT 100 GiB、BIOS UMA 2 GiB：使用者決定暫不調整（單模型足夠）。
- DFlash2 drafter 尚未下載，`gufo-35b-df2` 目前無法啟動。
- LM Studio 在 `:1234`；要跑滿血 Gufo 前需先 unload 模型。
