# 主機前置：AMD Halo（Strix Halo / Gorgon Halo）

本文件說明讓 Gufo 在這台機器上跑得好的**主機層**設定。所有指令都需要 `sudo`，
本專案不會代為修改 BIOS、grub 或防火牆。

## 支援的平台

| 平台 | CPU / GPU | 統一記憶體 | GPU ISA | 狀態 |
|---|---|---|---|---|
| Strix Halo | Ryzen AI Max+ 395 / Radeon 8060S | 128 GB | `gfx1151` | 主要目標 |
| Gorgon Halo | Ryzen AI Max+ PRO 495 / Radeon 8065S | 192 GB | `gfx1151`（同 ISA） | 同一套部署 |

實測（2026-12-10）：

| 主機 | 主機名 | BIOS | MemTotal | VRAM（UMA） | GTT |
|---|---|---|---:|---:|---:|
| Strix Halo | `Mobius` | v1.13 | 127,102,024 kB | 1 GiB | 112 GiB（`gttsize=114688`） |
| Gorgon Halo | `mobiusGorgonHalo` | — | 187,530 MiB | 1 GiB | 160 GiB（`ttm.pages_limit=41943040`） |

Gorgon Halo 是 Strix Halo 的時脈/容量小改版，**ISA 相同**，所以 Gufo 映像與
參數可直接沿用；差別只有記憶體總量與 GTT 數字。

## BIOS

把 iGPU 專用記憶體（UMA Frame Buffer / iGPU Memory Size）設為 **BIOS 允許的最小值**，
其餘交給 Linux 做動態 GTT。

| 平台 | 實測最小值 | 說明 |
|---|---:|---|
| AMD 參考值 | 512 MiB | Gufo 文件建議 |
| **Minisforum MS-S1 Max 395（BIOS v1.13）** | **1 GiB** | BIOS 選單最低只到 1 GiB，沒有 512 MiB 選項（v1.11 起如此，v1.13 相同） |

任何大於最小值的設定（例如 2 GiB、4 GiB）都只是白白從 GTT 預算裡拿走同樣的容量，
對 LLM 推論沒有好處——GTT 是動態的，模型需要多少就映射多少。

檢查：

```bash
cat /sys/class/drm/card*/device/mem_info_vram_total
# 536870912 = 512 MiB；1073741824 = 1 GiB（MS-S1 Max 的最低值）
```

## 核心與韌體

* Linux **6.18.4 以上**（本機 7.0.0-48 ✅）
* linux-firmware **20260110 以上**（本機 20260319 ✅）

## GTT 上限

Gufo 的 RAM 快取會向「未被 session 使用的 GTT」借記憶體，所以 GTT 要盡量貼近
可用 RAM。原則是 **MemTotal 減 4 GiB**。

```bash
# 自動算出本機該用的值
gtt=$(( $(awk '/^MemTotal:/ {print $2}' /proc/meminfo) / 1024 - 4096 ))
echo "amdgpu.gttsize=$gtt ttm.pages_limit=$(( gtt * 256 ))"
```

| 機種 | MemTotal（實測） | 建議 `amdgpu.gttsize` | 建議 `ttm.pages_limit` |
|---|---:|---:|---:|
| 128 GB（Strix Halo） | 127,102,024 kB | 120,027（本專案規劃用 **114,688 = 112 GiB**） | 30,726,912（112 GiB 用 **29,360,128**） |
| 192 GB（Gorgon Halo） | 依 `MemTotal` 計算 | `MemTotal/1024 - 4096` | `gtt × 256` |

套用方式（Ubuntu）：

```bash
sudoedit /etc/default/grub
# GRUB_CMDLINE_LINUX_DEFAULT="... amdgpu.gttsize=120027 ttm.pages_limit=30726912"
sudo update-grub
sudo reboot
```

**兩個參數都要設**：`amdgpu.gttsize` 管 GPU 可映射上限，`ttm.pages_limit` 管 TTM 池。

> 本機原本是 **100 GiB**。**2026-12-09 已改為 112 GiB**（`amdgpu.gttsize=114688`、
> `ttm.pages_limit=29360128`，備份 `/etc/default/grub.bak-20261209-234221`），
> 重開機後生效。單模型約 70.6 GiB，112 GiB 是為兩模型常駐準備的。
> 若兩模型一起跑時仍不足，可提高到 116 GiB（`gttsize=118784`、`pages_limit=30408704`）。

## 權限

```bash
sudo usermod -aG video,render "$USER"     # 之後重新登入
```

容器以 UID/GID **1000** 執行，因此模型目錄與快取目錄必須讓 1000 可讀／可寫。

```bash
ls -l /dev/kfd /dev/dri/renderD*
id            # 應包含 video、render
```

Compose 內使用**數字 GID**（`VIDEO_GID` / `RENDER_GID`），因為 docker 是在
**容器內**解析群組名稱，容器裡沒有 `video` / `render`。

```bash
getent group video render    # 填入 halopoint.env
```

## Tailscale（兩台 Halo）

兩台 Halo 都在 host 層安裝 Tailscale（官方 apt repo，Ubuntu 26.04 `resolute`），
`tailscaled.service` 開機自動起；LiteLLM 的 tailnet 入口由各台執行
`sudo tailscale serve --bg --tcp=1235 tcp://<HOST_LAN_IP>:1235` 提供，
tailnet only、無 Funnel。Tailscale 與 `halopoint service up/down` 無關。
細節、位址與驗證見 [TAILSCALE.md](TAILSCALE.md)。

## 鎖定記憶體

`memlock` 不足時，GPU 工作可能停頓數秒（kernel 忙著搬頁）。

* 容器：compose 已設 `ulimits: memlock: -1`
* 主機（本專案不使用 systemd 常駐，僅供參考）：
  `/etc/security/limits.d/99-halopoint.conf` 內加 `* - memlock unlimited`

本機 `ulimit -l` 是 8192 KB，但因為由 compose 覆蓋，**不影響** Gufo。

## 驗證清單

```bash
halopoint doctor
```

會檢查：kernel、firmware、`/dev/kfd`、render node、群組、GTT/VRAM、docker、
模型與 `models.lock`、port 佔用、LM Studio 是否在跑。

## 不要做的事

* 不要把 NPU（`/dev/accel/accel0`）一起掛進容器：GPU 與 NPU 同時重載可能讓
  部分主機 hang 到需斷電（`amd/xdna-driver#1605`）。
* 不要在主機安裝 ROCm：Gufo 映像自帶 userspace，主機只需要 `amdgpu` 驅動。
* 不要只設 `ttm.pages_limit` 而不設 `amdgpu.gttsize`。
