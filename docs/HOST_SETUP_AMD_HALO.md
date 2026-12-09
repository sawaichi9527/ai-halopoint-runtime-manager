# 主機前置：AMD Halo（Strix Halo / Gorgon Halo）

本文件說明讓 Gufo 在這台機器上跑得好的**主機層**設定。所有指令都需要 `sudo`，
本專案不會代為修改 BIOS、grub 或防火牆。

## 支援的平台

| 平台 | CPU / GPU | 統一記憶體 | GPU ISA | 狀態 |
|---|---|---|---|---|
| Strix Halo | Ryzen AI Max+ 395 / Radeon 8060S | 128 GB | `gfx1151` | 主要目標 |
| Gorgon Halo | Ryzen AI Max+ PRO 495 / Radeon 8065S | 192 GB | `gfx1151`（同 ISA） | 同一套部署 |

Gorgon Halo 是 Strix Halo 的時脈/容量小改版，**ISA 相同**，所以 Gufo 映像與
參數可直接沿用；差別只有記憶體總量與 GTT 數字。

## BIOS

把 iGPU 專用記憶體（UMA Frame Buffer / iGPU Memory Size）設為**最小值 512 MiB**，
其餘交給 Linux 做動態 GTT。

> 目前這台（`Mobius`）是 2 GiB。單模型可運作，但少 1.5 GiB 可用 GTT；
> 依使用者決定，暫不變更，之後手動改 BIOS 即可。

檢查：

```bash
cat /sys/class/drm/card*/device/mem_info_vram_total   # 512 MiB = 536870912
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

> 本機目前是 **100 GiB**（`107374182400` bytes），且 cmdline 沒有 `gttsize`。
> 單模型（約 70.6 GiB）足夠。**兩模型常駐需要 111.9 GiB**，因此規劃調到 112 GiB
> （`amdgpu.gttsize=114688 ttm.pages_limit=29360128`）；若兩邊 cache 都給 8 GiB，
> 112 GiB 幾乎沒有餘裕，實測後若不足再提高到 116 GiB
> （`amdgpu.gttsize=118784 ttm.pages_limit=30408704`）。由使用者手動改 GRUB。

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
