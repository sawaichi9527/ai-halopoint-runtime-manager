#!/usr/bin/env bash
# =====================================================================
# hp-soak.sh — 壓力浸泡測試
#
# 固定併發連續送請求，回報：總請求數、錯誤數與錯誤碼分佈、aggregate tok/s、
# 延遲 p50/p95、以及量測期間的 MemAvailable 最低點與 GTT 使用最高點。
#
#   halopoint soak                                   # 30 分鐘、C=4
#   HP_SOAK_MINUTES=10 HP_SOAK_CONCURRENCY=4 halopoint soak
#   HP_SOAK_TOKENS=512 halopoint soak
# =====================================================================
set -Eeuo pipefail

SELF="$(readlink -f -- "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "${SELF}")" && pwd)"
# shellcheck source=hp-common.sh
source "${SCRIPT_DIR}/hp-common.sh"

hp_load_host_env
id="${1:-$(cat "${HP_STATE_DIR}/last-profile" 2>/dev/null || echo "${HP_DEFAULT_PROFILE}")}"
hp_load_profile "${id}"

curl -sf -m 3 -o /dev/null "${HP_READY_URL}" || hp_die "服務未就緒：${HP_READY_URL}"

echo "profile    : ${HP_PROFILE_ID}  ctx=${CONTEXT} sessions=${SESSIONS}"
echo "soak       : ${HP_SOAK_MINUTES:-30} min, concurrency ${HP_SOAK_CONCURRENCY:-4}, ${HP_SOAK_TOKENS:-256} tokens"
echo "伺服器併發上限 sessions=${SESSIONS}；超過的請求會排隊（429 表示佇列滿）"
echo

python3 - "${HP_BASE_URL}" "${SERVED_MODEL_NAME}" \
  "${HP_SOAK_MINUTES:-30}" "${HP_SOAK_CONCURRENCY:-4}" "${HP_SOAK_TOKENS:-256}" <<'PY'
import json, os, statistics, sys, threading, time, urllib.error, urllib.request

base, model = sys.argv[1], sys.argv[2]
minutes, conc, out_tokens = int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5])
deadline = time.time() + minutes * 60

PROMPTS = [
    "Explain how prefix caching works for a coding agent and when it breaks.",
    "Write a bash function that retries a command with exponential backoff.",
    "Summarize the difference between KV cache and prompt cache in an LLM server.",
    "Given a 128 GB unified memory box, sketch a memory budget for a 35B MoE model.",
    "Write a short review checklist for a docker compose file serving an LLM.",
    "Explain why a streaming SSE proxy must not buffer responses.",
    "Describe three failure modes of a single-node GPU inference service.",
    "Write a SQL query for daily p95 latency from a requests table.",
    "Compare arithmetically: 4 sessions x 256K tokens at 20 KiB/token.",
    "Explain what a speculative decoding acceptance rate of 62% implies.",
]

lock = threading.Lock()
lat, outs, errs, codes = [], 0, 0, {}
tps_samples = []
min_avail, max_gtt = 10**9, 0
start = time.time()

def mem_snapshot():
    global min_avail, max_gtt
    try:
        with open("/proc/meminfo") as f:
            for line in f:
                if line.startswith("MemAvailable:"):
                    min_avail = min(min_avail, int(line.split()[1]))
                    break
        g = "/sys/class/drm/card1/device/mem_info_gtt_used"
        if os.path.exists(g):
            with open(g) as f:
                max_gtt = max(max_gtt, int(f.read().strip()))
    except OSError:
        pass

def worker(idx):
    global outs, errs
    i = idx
    while time.time() < deadline:
        prompt = PROMPTS[i % len(PROMPTS)] + f"\n\n(soak {i})"
        body = json.dumps({
            "model": model,
            "messages": [{"role": "user", "content": prompt}],
            "max_tokens": out_tokens,
            "temperature": 0.7,
            "stream": False,
            "chat_template_kwargs": {"enable_thinking": False},
        }).encode()
        req = urllib.request.Request(base + "/chat/completions", data=body,
                                     headers={"Content-Type": "application/json"})
        t0 = time.time()
        try:
            with urllib.request.urlopen(req, timeout=1800) as r:
                d = json.load(r)
            t = d.get("timings", {})
            o = t.get("predicted_n") or 0
            ms = t.get("predicted_ms") or 0
            with lock:
                lat.append(time.time() - t0)
                globals()["outs"] = globals()["outs"] + o
                if ms:
                    tps_samples.append(o / (ms / 1000))
        except urllib.error.HTTPError as e:
            with lock:
                globals()["errs"] = globals()["errs"] + 1
                codes[e.code] = codes.get(e.code, 0) + 1
            time.sleep(0.5)
        except Exception:
            with lock:
                globals()["errs"] = globals()["errs"] + 1
                codes["exc"] = codes.get("exc", 0) + 1
            time.sleep(1.0)
        i += conc

threads = [threading.Thread(target=worker, args=(k,), daemon=True) for k in range(conc)]
for t in threads:
    t.start()

last = 0
while time.time() < deadline:
    time.sleep(15)
    mem_snapshot()
    el = int(time.time() - start)
    if el // 60 > last:
        last = el // 60
        with lock:
            n = len(lat) + errs
            p50 = statistics.median(lat) if lat else 0
        print(f"  [{el//60:>2}m] requests={n:<4} errors={errs:<3} "
              f"latency p50={p50:5.2f}s  MemAvail={min_avail//1024} MiB  "
              f"GTT={max_gtt/1073741824:.1f} GiB", flush=True)

for t in threads:
    t.join()
mem_snapshot()
elapsed = time.time() - start

with lock:
    n_ok = len(lat)
    total = n_ok + errs
    agg = outs / elapsed if elapsed else 0
    print()
    print(f"requests      : {total}  ok={n_ok}  errors={errs}" +
          (f"  codes={codes}" if codes else ""))
    print(f"aggregate     : {agg:7.1f} tok/s over {elapsed/60:.1f} min ({outs} tokens)")
    if lat:
        s = sorted(lat)
        p50 = statistics.median(s)
        p95 = s[min(len(s) - 1, int(len(s) * 0.95))]
        print(f"latency       : p50 {p50:6.2f}s  p95 {p95:6.2f}s  max {max(s):6.2f}s")
    if tps_samples:
        print(f"per-request   : p50 {statistics.median(tps_samples):5.1f} tok/s  "
              f"min {min(tps_samples):5.1f}  max {max(tps_samples):5.1f}")
    print(f"MemAvailable  : min {min_avail//1024} MiB")
    print(f"GTT used      : max {max_gtt/1073741824:.1f} GiB")
PY
