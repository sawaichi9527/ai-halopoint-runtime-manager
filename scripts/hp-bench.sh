#!/usr/bin/env bash
# =====================================================================
# hp-bench.sh — 吞吐量測（預設 C1 / C2 / C3 / C4）
#
# 固定 prompt、固定輸出長度、temperature 0；每個併發級別先暖機一次不計分。
# 輸出 aggregate tok/s（所有併發合計）與單路 tok/s，並印記憶體現況。
#
#   halopoint bench
#   HP_BENCH_CONCURRENCY="1 2 3 4 8" HP_BENCH_TOKENS=512 halopoint bench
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

OUT_TOKENS="${HP_BENCH_TOKENS:-256}"
THINKING="${HP_BENCH_THINKING:-on}"
CONCURRENCY="${HP_BENCH_CONCURRENCY:-1 2 3 4}"
echo "profile   : ${HP_PROFILE_ID}  ctx=${CONTEXT} sessions=${SESSIONS}  out=${OUT_TOKENS} tok"
echo "image     : ${IMAGE}"
echo "concurrency: ${CONCURRENCY}   thinking: ${THINKING}"
echo

python3 - "${HP_BASE_URL}" "${SERVED_MODEL_NAME}" "${OUT_TOKENS}" "${CONCURRENCY}" "${THINKING}" <<'PY'
import json, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor

base, model, out_tokens, conc, thinking = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5]
levels = [int(x) for x in conc.split()]
prompt = ("Write a concise but complete explanation of how prefix caching works "
          "for a coding agent that resends the whole conversation every turn. "
          "Use plain prose.")

def one(_):
    body = json.dumps({
        "model": model,
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": out_tokens,
        "temperature": 0.0,
        "stream": False,
        **({} if thinking == "on" else {"chat_template_kwargs": {"enable_thinking": False}}),
    }).encode()
    req = urllib.request.Request(base + "/chat/completions", data=body,
                                 headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=3600) as r:
        d = json.load(r)
    wall = time.time() - t0
    t = d.get("timings", {})
    return wall, (t.get("predicted_n") or 0), (t.get("predicted_ms") or 0), (t.get("prompt_n") or 0)

def run(n):
    one(0)                                  # 暖機，不計分
    t0 = time.time()
    with ThreadPoolExecutor(max_workers=n) as ex:
        res = list(ex.map(one, range(n)))
    wall = time.time() - t0
    total = sum(r[1] for r in res) or 0
    agg = total / wall if wall else 0
    per = (res[0][1] / (res[0][2] / 1000)) if res[0][2] else 0
    print(f"C{n}" + ("/off" if thinking != "on" else "") + f": aggregate {agg:7.1f} tok/s | single {per:6.1f} tok/s | "
          f"wall {wall:6.1f}s | {total} tok | prompt_n {res[0][3]}")
    return agg

base_row = None
for n in levels:
    a = run(n)
    if base_row is None:
        base_row = a
    elif base_row:
        print(f"     scaling C{n}/C{levels[0]} = {a/base_row:.2f}x")
PY

echo
echo "--- 記憶體 ---"
echo "GTT total : $(hp_gtt_total_mib) MiB"
gtt_used_f=/sys/class/drm/card1/device/mem_info_gtt_used
[[ -r "${gtt_used_f}" ]] && echo "GTT used  : $(awk -v b="$(cat "${gtt_used_f}")" 'BEGIN{printf "%.1f GiB", b/1073741824}')"
echo "MemAvail  : $(hp_mem_available_mib) MiB"
echo
echo "提示：把本段輸出貼進 docs/BENCHMARKS.md，並註明 image tag、權重 digest、日期。"
