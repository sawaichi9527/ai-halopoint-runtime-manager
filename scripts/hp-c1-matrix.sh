#!/usr/bin/env bash
# =====================================================================
# hp-c1-matrix.sh — C1（單路）多 prompt 矩陣
#
# 目的：單一段 prompt 的 C1 數字很容易被 prompt 形狀主導。這裡跑一組
# 不同性質的 prompt，看「同一個 profile 內」的變異，以及兩個 profile 之間
# 的差異是否穩定存在。
#
#   halopoint c1-matrix [profile]
#   HP_C1_PROMPTS=12 HP_C1_TOKENS=256 halopoint c1-matrix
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

echo "profile: ${HP_PROFILE_ID} (${SERVED_MODEL_NAME})  ctx=${CONTEXT} sessions=${SESSIONS}"
echo "image  : ${IMAGE}"
echo

python3 - "${HP_BASE_URL}" "${SERVED_MODEL_NAME}" "${HP_C1_TOKENS:-256}" "${HP_C1_PROMPTS:-8}" <<'PY'
import json, statistics, sys, time, urllib.request

base, model, out_tokens, n = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])

PROMPTS = [
    ("prose",   "Explain in plain prose how a Unix pipe works, and why it is useful."),
    ("code",    "Write a Python function that merges two sorted lists in O(n) and explain the edge cases."),
    ("math",    "A train leaves at 09:15 travelling 92 km/h. Another leaves at 09:40 at 118 km/h "
                "on the same route. Show the working and give the meeting time."),
    ("json",    "Produce a JSON object describing a three-service docker compose stack with "
                "image, ports and volumes, then explain one field."),
    ("sql",     "Given orders(id, customer_id, total, created_at), write SQL for the top 5 "
                "customers by revenue in the last 30 days, and explain the index you would add."),
    ("summary", "Summarize the trade-offs of speculative decoding for local LLM inference "
                "in four sentences, then give one concrete recommendation."),
    ("reason",  "A box has 12 red and 8 blue balls. You draw three without replacement. "
                "What is the probability all three are the same colour? Show the steps."),
    ("tool",    "You have a tool `read_file(path)` and must summarize a 300-line config file. "
                "Describe the exact sequence of calls and why you would not read it all at once."),
    ("zh",      "用繁體中文說明前綴快取（prefix cache）為什麼對 coding agent 特別重要，並舉一個具體例子。"),
    ("longform","Write a short design note for a single-node LLM service on an AMD Strix Halo box: "
                "memory budget, concurrency, cache tiers and failure modes."),
    ("debug",   "A service intermittently returns 503 with 'device_lost' after long prompts. "
                "List the three most likely causes in order and how to confirm each."),
    ("compare", "Compare MTP and a separate draft model for speculative decoding: "
                "accuracy, memory cost, and when each wins."),
]

def call(text, idx):
    body = json.dumps({
        "model": model,
        "messages": [{"role": "user", "content": text}],
        "max_tokens": out_tokens,
        "temperature": 0.0,
        "stream": False,
        "chat_template_kwargs": {"enable_thinking": False},
    }).encode()
    req = urllib.request.Request(base + "/chat/completions", data=body,
                                 headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=1800) as r:
        d = json.load(r)
    wall = time.time() - t0
    t = d.get("timings", {})
    out = t.get("predicted_n") or 0
    ms = t.get("predicted_ms") or 0
    return {
        "label": text[:18].replace("\n", " "),
        "prompt_n": t.get("prompt_n") or 0,
        "cache_n": t.get("cache_n") or 0,
        "out": out,
        "tps": (out / (ms / 1000)) if ms else 0.0,
        "wall": wall,
    }

rows = []
for i, (label, text) in enumerate(PROMPTS[:n], 1):
    r = call(text, i)
    r["name"] = label
    rows.append(r)
    print(f"  {i:2}. {label:9} prompt_n={r['prompt_n']:>6} cache_n={r['cache_n']:>6} "
          f"out={r['out']:>4}  {r['tps']:6.1f} tok/s")

v = [r["tps"] for r in rows if r["tps"] > 0]
print()
print(f"n={len(v)}  mean={statistics.mean(v):6.1f}  median={statistics.median(v):6.1f}  "
      f"stdev={statistics.pstdev(v):5.1f}  min={min(v):6.1f}  max={max(v):6.1f}")
PY
