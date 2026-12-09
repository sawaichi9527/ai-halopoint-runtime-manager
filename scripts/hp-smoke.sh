#!/usr/bin/env bash
# =====================================================================
# hp-smoke.sh — 冒煙測試：同一段 prompt 連送兩次，檢查前綴快取是否生效
#
# 判讀：第二次的 timings.cache_n 應 > 0（代表前綴命中）。若接近 0，
# 通常是 tools / system prompt / reasoning effort 不一致造成的。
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

python3 - "${HP_BASE_URL}" "${SERVED_MODEL_NAME}" <<'PY'
import json, sys, time, urllib.request

base, model = sys.argv[1], sys.argv[2]
prompt = ("You are running a smoke test on a local AMD Halo box. "
          "Summarize in one short sentence why KV cache reuse matters for coding agents.")

def call(n):
    body = json.dumps({
        "model": model,
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": 512,
        "temperature": 0.0,
        "stream": False,
    }).encode()
    req = urllib.request.Request(base + "/chat/completions", data=body,
                                 headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=300) as r:
        data = json.load(r)
    wall = time.time() - t0
    t = data.get("timings", {})
    pred_n = t.get("predicted_n", 0) or 0
    pred_ms = t.get("predicted_ms", 0) or 0
    tps = (pred_n / (pred_ms / 1000)) if pred_ms else 0
    msg = (data.get("choices") or [{}])[0].get("message", {}).get("content", "")
    print(f"  #{n}: wall={wall:6.2f}s  prompt_n={t.get('prompt_n',0):>6}  "
          f"cache_n={t.get('cache_n',0):>6}  out={pred_n:>4} tok  {tps:6.1f} tok/s")
    return t.get("cache_n", 0), msg

print("smoke: 第 1 次（冷）")
c1, msg = call(1)
print("smoke: 第 2 次（同 prompt，應命中前綴）")
c2, _ = call(2)

print()
if c2 > 0:
    print(f"PASS: 前綴快取生效（cache_n={c2}）")
else:
    print("WARN: 第 2 次 cache_n=0，前綴未被重用")
    print("      檢查 tools 順序、system prompt（含時間/工作目錄）、reasoning effort 是否變動")
    sys.exit(1)

if not msg.strip():
    print("WARN: 回應內容為空（thinking 吃滿 max_tokens；提高 --max-tokens 或關閉 thinking）")
PY
