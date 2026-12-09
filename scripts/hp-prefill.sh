#!/usr/bin/env bash
# =====================================================================
# hp-prefill.sh — 長 prompt prefill 實測
#
# 關掉前綴重用（cache_prompt:false）、只生成 1 token，量測真正的 prefill
# 吞吐（tok/s）。官方 Qwen4 Q4 約 3,300 tok/s，可用來校正。
#
#   halopoint prefill
#   HP_PREFILL_LENGTHS="4096 32768 131072 200000" halopoint prefill
#
# 注意：256K 的 prompt 會佔用一個 session 的完整 context，量測期間不要同時
# 對服務跑其他負載。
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

MAX_CTX="${CONTEXT}"
echo "profile: ${HP_PROFILE_ID}  ctx=${CONTEXT}  (prefill, cache_prompt=false)"
echo

python3 - "${HP_BASE_URL}" "${SERVED_MODEL_NAME}" "${HP_PREFILL_LENGTHS:-4096 32768 131072}" "${MAX_CTX}" <<'PY'
import json, sys, time, urllib.request

base, model, lengths_s, max_ctx = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
lengths = [int(x) for x in lengths_s.split()]

# 以穩定的散文重複填充；每個長度用不同的開頭，避免任何意外的前綴重用
UNIT = ("The quick brown fox jumps over the lazy dog while the engineer watches the "
        "memory gauge and waits for the prefill to finish. ")

def make_prompt(tokens):
    # 約 4 字元/token 的粗估，最後長度以伺服器回報的 prompt_n 為準
    text = UNIT * max(1, int(tokens * 4 / len(UNIT)) + 1)
    return f"[run {tokens}]\n" + text

print(f"{'target':>8} {'prompt_n':>9} {'prefill_s':>10} {'tok/s':>9}")
for n in lengths:
    if n >= max_ctx:
        print(f"{n:>8} {'skipped':>9}  (>= ctx {max_ctx})")
        continue
    body = json.dumps({
        "model": model,
        "messages": [{"role": "user", "content": make_prompt(n)}],
        "max_tokens": 1,
        "temperature": 0.0,
        "stream": False,
        "cache_prompt": False,
        "chat_template_kwargs": {"enable_thinking": False},
    }).encode()
    req = urllib.request.Request(base + "/chat/completions", data=body,
                                 headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=3600) as r:
        d = json.load(r)
    wall = time.time() - t0
    t = d.get("timings", {})
    prompt_n = t.get("prompt_n") or 0
    pms = t.get("prompt_ms") or 0
    tps = (prompt_n / (pms / 1000)) if pms else 0.0
    print(f"{n:>8} {prompt_n:>9} {pms/1000:>10.1f} {tps:>9.1f}   (wall {wall:.1f}s)")
PY
