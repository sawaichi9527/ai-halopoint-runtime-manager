# Tailscale 入口（Strix Halo / Gorgon Halo）

> 範圍：兩台 Halo 主機 — Strix Halo（`mobius`，`192.168.23.217`）與
> Gorgon Halo（`mobiusGorgonHalo`，`192.168.23.207`），皆在同一個 tailnet。
> 部署日期：2026-12-17。

## 為什麼有這一層

兩台主機的 LiteLLM 都只綁區網位址 `HOST_LAN_IP:1235`（見
[CLIENTS.md](CLIENTS.md)「為什麼只綁 LAN IP」）。要從區網以外連線，又不把
Gufo / LiteLLM 改成 `0.0.0.0`，就在 host 層加 Tailscale，並用
`tailscale serve` 以 TCP 轉發把各台的 LiteLLM 1235 給 tailnet。

**LiteLLM、Gufo、Postgres 的綁定與 compose 都沒有改動**；Tailscale 只是
在 `tailscale0` 介面上多開一個入口。

## 架構

```text
tailnet 裝置（筆電／手機／其他主機）
 ├─ http://100.88.111.217:1235/v1
 │     ▼ tailscaled@Strix（tailscale0:1235）
 │     ▼ tcp://192.168.23.217:1235
 │   LiteLLM 192.168.23.217:1235（host network，Bearer key）
 │     ├─ gufo-35b  127.0.0.1:1934   Qwen4-35B-A3B
 │     ├─ gufo-27b  127.0.0.1:1935   Qwen3.8-27B
 │     ├─ aeon      192.168.23.215:1234（GB10）
 │     └─ bbu       192.168.23.161:1234
 │   Postgres 16  127.0.0.1:5433
 └─ http://100.88.111.207:1235/v1
       ▼ tailscaled@Gorgon（tailscale0:1235）
       ▼ tcp://192.168.23.207:1235
     LiteLLM 192.168.23.207:1235（host network，Bearer key）
       ├─ gufo-35b  127.0.0.1:1934   Qwen4-35B-A3B
       ├─ gufo-27b  127.0.0.1:1935   Qwen3.8-27B
       ├─ aeon      192.168.23.215:1234（GB10）
       └─ bbu       192.168.23.161:1234
     Postgres 16  127.0.0.1:5433
```

（`tailscale serve` 的 TCP 轉發是 tailnet only、無 Funnel。）

每台各有兩個入口並存：

| 主機 | 區網入口 | Tailscale 入口 | MagicDNS |
|---|---|---|---|
| Strix Halo | `http://192.168.23.217:1235/v1` | `http://100.88.111.217:1235/v1` | `http://mobius.tailfd3639.ts.net:1235/v1` |
| Gorgon Halo | `http://192.168.23.207:1235/v1` | `http://100.88.111.207:1235/v1` | `http://mobiusgorgonhalo.tailfd3639.ts.net:1235/v1` |

API 路徑、model id、Bearer key 與區網入口完全相同（各台的 master key 不同）；
Tailscale 只換了網路路徑，沒有新增認證層。

## 主機設定

| 項目 | Strix Halo | Gorgon Halo |
|---|---|---|
| hostname | `mobius` | `mobiusGorgonHalo` |
| LAN IP | `192.168.23.217` | `192.168.23.207` |
| OS / kernel | Ubuntu 26.04.1 LTS（resolute）/ 7.0.0-48-generic | 同左 |
| Tailscale | 1.106.6，官方 apt repo（`pkgs.tailscale.com/stable/ubuntu`，`resolute`） | 同左 |
| daemon | `tailscaled.service`（systemd，enabled + active，開機自動起） | 同左 |
| Tailnet IP | `100.88.111.217`（IPv6 `fd7a:115c:a1e0::e136:d929`） | `100.88.111.207`（IPv6 `fd7a:115c:a1e0::ca36:6f15`） |
| MagicDNS | `mobius.tailfd3639.ts.net` | `mobiusgorgonhalo.tailfd3639.ts.net` |
| 介面 | `tailscale0` | `tailscale0` |
| 管理方式 | CLI（`tailscale` / `tailscaled`），**未安裝桌面 App** | 同左 |
| 對外 | tailnet only；**沒有啟用 Funnel** | 同左 |

Tailscale 是 host 層服務，與 `halopoint service up/down` 無關：
`service down` 不會停 tailscaled；反過來 tailscaled 在跑也不代表 LiteLLM
在跑（tailnet 入口會連線失敗，與區網入口行為一致）。

## 安裝（Ubuntu 26.04 / resolute，兩台相同）

```bash
sudo mkdir -p --mode=0755 /usr/share/keyrings
curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/resolute.noarmor.gpg \
  | sudo tee /usr/share/keyrings/tailscale-archive-keyring.gpg >/dev/null
curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/resolute.tailscale-keyring.list \
  | sudo tee /etc/apt/sources.list.d/tailscale.list
sudo apt-get update && sudo apt-get install tailscale
sudo tailscale up        # 在瀏覽器完成登入；headless 可用 --authkey
```

用 apt repo 而非 `curl | sh`：安裝流程可重現、repo 設定留在系統，
且與其他 apt 套件一樣可 `apt upgrade` 更新。

## 暴露 LiteLLM（每台各執行一次）

Strix Halo（217）：

```bash
sudo tailscale serve --bg --tcp=1235 tcp://192.168.23.217:1235
```

Gorgon Halo（207）：

```bash
sudo tailscale serve --bg --tcp=1235 tcp://192.168.23.207:1235
```

- `tailscaled` 在 `tailscale0` 上監聽 1235，轉發到該台 LiteLLM 實際綁定的
  `HOST_LAN_IP:1235`。**不要改 LiteLLM 綁 `0.0.0.0`**（Gufo 無認證；
  本專案只綁 `HOST_LAN_IP`）。
- `--bg` 會把設定存進 tailscaled state，重開機後仍有效。
- 查看：`tailscale serve status`
- 移除：`sudo tailscale serve --tcp=1235 off`
- 沒有 `funnel`：只有 tailnet 內裝置可連。

ComfyUI（Gorgon `:8188`，綁 `0.0.0.0`）在加上 ACL 之前，因綁 `0.0.0.0`
會在 tailnet 上被其他裝置連到；ACL 只放行 `tcp:1235` 後已無法從 tailnet 連。
若之後要提供，需在 ACL 放行 `tcp:8188`（或在 serve 另開入口）。

## Tailnet ACL（只放行 tcp:1235）

2026-12-17 起 tailnet policy 只允許 TCP 1235（其餘 port 一律 deny）：

```json
{
  "grants": [
    {
      "src": ["*"],
      "dst": ["*"],
      "ip": ["tcp:1235"]
    }
  ]
}
```

- ACL 改動在 admin console 的 ACL 頁（`https://login.tailscale.com/admin/acls`）。
  grants 與 `acls` 是累加的；原本全放行的 `acls` 規則必須移除，否則等於沒限制。
- 原本 tailnet 可連到的其他 port（sshd 22、AnyDesk 7070、token-monitor 17321、
  RustDesk 21118、ComfyUI 8188（執行時），以及 UDP 服務）現在都被擋住。
- 區網（`192.168.23.0/24`）流量不受影響。
- 以後若要恢復 tailnet SSH，再加一條 `"ip": ["tcp:22"]` 的 grant。
- 驗證：從**另一台 peer** 測 `217 → 207` 與 `207 → 217`，只有 1235 OPEN
  （22/7070/17321/21118 皆 closed）；兩台的 1235 `/health/liveliness` → 200；
  區網 22 與 LiteLLM 仍可連。注意從自己連自己的 tailscale IP 不經過 ACL
  （本機路徑），要用另一台測試。

## 驗證（2026-12-17）

```text
$ tailscale status
100.88.111.217   mobius            sawaichi@  linux  -
100.88.111.207   mobiusgorgonhalo  sawaichi@  linux  -

# 217
$ tailscale serve status
|-- tcp://mobius.tailfd3639.ts.net:1235 (tailnet only)
|-- tcp://100.88.111.217:1235
|-- tcp://[fd7a:115c:a1e0::e136:d929]:1235
|--> tcp://192.168.23.217:1235
$ ss -tlnp | grep ':1235'
... 100.88.111.217%tailscale0:1235 ... users:(("tailscaled",...))
... 192.168.23.217:1235 ... users:(("litellm",...))
$ curl http://100.88.111.217:1235/health/liveliness   → 200
$ curl http://192.168.23.217:1235/health/liveliness  → 200

# 207
$ tailscale serve status
|-- tcp://mobiusgorgonhalo.tailfd3639.ts.net:1235 (tailnet only)
|-- tcp://100.88.111.207:1235
|-- tcp://[fd7a:115c:a1e0::ca36:6f15]:1235
|--> tcp://192.168.23.207:1235
$ ss -tlnp | grep ':1235'
... 100.88.111.207%tailscale0:1235 ... users:(("tailscaled",...))
... 192.168.23.207:1235 ... users:(("litellm",...))
$ curl http://100.88.111.207:1235/health/liveliness   → 200
$ curl http://192.168.23.207:1235/health/liveliness  → 200
```

## 變更 Tailscale IP（admin console）

Tailscale IPv4 可由 tailnet 管理員在 admin console 的 Machines → Edit，
或用 API（`POST https://api.tailscale.com/api/v2/device/{deviceId}/ip`）修改；
不能在主機上用 `tailscale up` 指定。2026-12-17 已改為（MagicDNS 不變）：

| 主機 | Tailscale IPv4 |
|---|---|
| Strix Halo（217） | `100.88.111.217` |
| Gorgon Halo（207） | `100.88.111.207` |

**`tailscale serve` 不需要重設**：serve 設定跟著節點身分走，改 IP 後會自動
改用新 IP（`tailscale serve status` 直接顯示新位址；`target` 仍指向 LAN 的
`HOST_LAN_IP:1235`）。實測新 IP `/health/liveliness` → 200，舊 IP → 000。

若 listener 有殘留（`ss -tlnp` 仍見舊 IP），可讓 tailscaled 重新綁定：

```bash
sudo systemctl restart tailscaled                  # 短暫中斷 tailnet；serve 設定保留
# 或：只重設 serve 規則
sudo tailscale serve --tcp=1235 off
sudo tailscale serve --bg --tcp=1235 tcp://<HOST_LAN_IP>:1235
```

客戶端、ACL、監控或文件若有寫死舊 IP，需自行更新；長期請用 MagicDNS 名稱，
避免 IP 變更時要逐處改。

## 疑難排解

| 症狀 | 處理 |
|---|---|
| tailnet 入口 connection refused | `systemctl status tailscaled`；`tailscale serve status` 是否還有 1235 |
| tailnet 入口連不上，區網正常 | 該台 LiteLLM 沒跑（`halopoint service status`）；Tailscale 只是轉發 |
| tailscale 指令說 logged out | `sudo tailscale up`，在瀏覽器重新登入 |
| `tailscale serve` 說 port 被佔用 | 先 `tailscale serve status` 看是不是殘留規則；`sudo tailscale serve --tcp=1235 off` 再重設 |
| 想暫時關掉某台的 tailnet 入口 | 在該台執行 `sudo tailscale serve --tcp=1235 off`（不停 tailscaled，區網入口不受影響） |
| 兩台互相連不到 | `tailscale status` 確認兩台都在同一個 tailnet，且 admin console 沒有 ACL 阻擋 |
