# Tailscale 入口（Strix Halo / Gorgon Halo）

> 範圍：兩台 Halo 主機 — Strix Halo（`mobius`，`192.168.23.217`）與
> Gorgon Halo（`mobiusGorgonHalo`，`192.168.23.207`），皆在同一個 tailnet。
> 另有一台 Haruhi（`192.168.35.12`，Tailscale `100.88.111.12`）作為區網
> 電腦的 TCP 代理，見〈區網電腦經 Haruhi 連線〉。部署日期：2026-12-17。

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

沒有 Tailscale 的區網電腦則經 Haruhi（`192.168.35.12`）的 systemd + `socat`
代理入口連入；概念架構見〈區網電腦經 Haruhi 連線〉。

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

## 區網電腦經 Haruhi 連線（沒有 Tailscale 的裝置）

Haruhi（`192.168.35.12`，Tailscale `100.88.111.12`、
`haruhi.tailfd3639.ts.net`）也是同一個 tailnet 的節點。它用 systemd + `socat`
在自己的區網 IP 上轉發 TCP，讓 `192.168.35.0/24` 沒有 Tailscale 的電腦也能
連到兩台 Halo 的 LiteLLM：

| 目標 | Haruhi 區網入口 | 只綁 Haruhi 區網 IP | tailnet target |
|---|---|---|---|
| Gorgon Halo | `http://192.168.35.12:1235/v1` | `192.168.35.12:1235` | `mobiusgorgonhalo.tailfd3639.ts.net:1235` |
| Strix Halo | `http://192.168.35.12:1234/v1` | `192.168.35.12:1234` | `mobius.tailfd3639.ts.net:1235` |

兩台 Halo 的 tailnet 入口都是 `:1235`，同一個 Haruhi 區網 IP 不能重複綁同一個
port，所以區網入口分開：Strix `:1234`、Gorgon `:1235`。API 路徑、model id、
Bearer key 不變（各台 master key 不同）；Gorgon/Strix 看到的來源是 Haruhi 的
tailnet IP。

Haruhi 的 Tailscale 是 1.106.6（Ubuntu 26.04 `resolute` 官方 apt repo，
`tailscaled` enabled + active），沒有 `tailscale serve` 設定、沒有 Funnel；
它只是 tailnet 節點，不是 subnet router 或 exit node。

### 概念架構

沒有自訂程式碼：systemd 管程序的啟動、重啟與日誌，`socat` 做 L4 TCP 轉發，
`tailscaled` 提供 Haruhi 的 tailnet 身分與到 Halo 的傳輸路徑；應用層認證仍由
各台 Halo 的 LiteLLM 負責。

```text
區網電腦（沒有 Tailscale）
  │  HTTP :1234（Strix）／:1235（Gorgon）＋ Bearer key
  ▼
Haruhi eno1 192.168.35.12
  │  systemd → socat（只 bind 192.168.35.12）
  │  每個 TCP 連線 fork；重新解析 target 的 MagicDNS
  ▼
Haruhi tailscale0 100.88.111.12
  │  WireGuard；tailnet ACL 只放行 tcp:1235
  ▼
Halo tailscale0:1235 → tailscale serve → Halo LiteLLM（192.168.23.207／.217:1235）
  │  Bearer key 驗證、model id 與模型路由
  └──────────── 回應沿原路回去 ────────────
```

| 元件 | 責任 |
|---|---|
| systemd | 開機啟動、異常重啟、日誌、sandbox；不處理封包 |
| `socat` | accept 區網連線、對 tailnet target 建立 TCP 連線、雙向轉發 |
| `tailscaled` | Haruhi 的 tailnet 位址與加密路由；不改變 ACL |
| `tailscale serve`（Halo） | Halo tailnet `:1235` → `HOST_LAN_IP:1235` |
| LiteLLM | Bearer key 認證、model 路由；區網代理不介入 |

- 方向是「區網裝置 → tailnet 服務」。Tailscale 的 subnet router 是 tailnet →
  實體網段，Serve 是 tailnet → 節點服務；這個方向沒有內建功能，所以在 Haruhi
  上用一個一般的 tailnet 節點做 TCP proxy，不啟用 subnet router / exit node。
- 這是 L4 轉發，不是 HTTP reverse proxy：不終止 TLS、不改寫 path/header、
  不注入或驗證 key、不做快取或負載平衡。LiteLLM 的 API 路徑與認證不變。
- 用 `socat` 而非 DNAT / IP forwarding：只需要開一條明確的 TCP 通道、只 bind
  單一區網 IP，不用開 `ip_forward` 或加 NAT/路由規則；攻擊面較小。
- 區網 client 沒有 tailnet 身分；Gorgon/Strix 看到的是 Haruhi 的 tailnet IP。
  若之後要把區網使用者區分開來，用 LiteLLM virtual key（不要共用 master key）。
- `tailscaled` 停機時 proxy 仍 listening，但新連線無法解析/連到 target；
  恢復後新連線自動成功，見下節。

### systemd / socat

兩個 unit 都在 Haruhi 上，使用已安裝的 `socat`。Gorgon 的
`/etc/systemd/system/gorgon-lan-proxy.service`：

```ini
[Unit]
Description=LAN TCP proxy 192.168.35.12:1235 -> Gorgon Halo tailnet:1235
After=network-online.target tailscaled.service
Wants=network-online.target tailscaled.service

[Service]
DynamicUser=yes
ExecStart=/usr/bin/socat TCP-LISTEN:1235,bind=192.168.35.12,reuseaddr,fork,keepalive TCP4:mobiusgorgonhalo.tailfd3639.ts.net:1235,keepalive
Restart=always
RestartSec=2
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
```

Strix 的 `/etc/systemd/system/strix-lan-proxy.service` 相同，只換下列兩行
（`Description`、`TCP-LISTEN` port 與 target）：

```ini
Description=LAN TCP proxy 192.168.35.12:1234 -> Strix Halo tailnet:1235
ExecStart=/usr/bin/socat TCP-LISTEN:1234,bind=192.168.35.12,reuseaddr,fork,keepalive TCP4:mobius.tailfd3639.ts.net:1235,keepalive
```

啟用：

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now gorgon-lan-proxy strix-lan-proxy
```

- 兩個 proxy 都**只 bind `192.168.35.12`**，不 bind `0.0.0.0`；Haruhi 的
  `100.88.111.12` 上沒有 1234/1235 listener，tailnet ACL 維持只放行 `tcp:1235`。
- 不需要為 SSH / AnyDesk / RustDesk 等區網服務開 tailnet ACL grant；
  這些服務維持只由區網存取。
- Haruhi 的 `ufw` 目前是 inactive；若啟用 UFW，需另外允許區網來源連
  `tcp:1234` / `tcp:1235`。

### tailscaled 停機時

unit 只用 `After=` / `Wants=tailscaled.service`，**沒有** `Requires=` /
`BindsTo=`：

- `tailscaled` 停掉時 proxy 仍會 active、仍監聽區網 port；新連線會因
  MagicDNS 解析不到或沒有 `tailscale0` 路由而失敗，不會 fallback 到公網。
- `tailscaled` 恢復後，新連線自動成功（`socat` 每次連線解析 MagicDNS），
  不需要重啟 proxy；既有連線會斷。
- 因此 `tailscaled` 掛掉時 `systemctl status` 仍會顯示 active；健康檢查要看
  `curl http://192.168.35.12:1234/health/liveliness`（Strix）或
  `curl http://192.168.35.12:1235/health/liveliness`（Gorgon）。

### 驗證（2026-12-17）

- `ss -tlnp` → 只有 `192.168.35.12:1234`、`192.168.35.12:1235`；
  `100.88.111.12` 上沒有 1234/1235。
- 區網入口 `/health/liveliness`：Strix `:1234` → 200、Gorgon `:1235` → 200。
- 區網入口 `/v1/models` 不帶 key：兩邊都 401（Bearer 認證仍有效）。
- `tailscale debug netmap`：PacketFilter 仍只有 IPv4/IPv6 `tcp:1235`。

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
