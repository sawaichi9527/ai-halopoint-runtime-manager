#!/usr/bin/env bash
# =====================================================================
# hp-quality.sh — 同一組題目比較不同 reasoning effort 的品質與延遲
#
#   halopoint quality [profile] [low high ...]
#   HP_QUALITY_TOKENS=2048 halopoint quality gufo-35b low high xhigh
#
# 每題都有**程式化判分**（數值、JSON 欄位、關鍵字、選項），不靠人眼。
# 每題都送 `reasoning_effort`，其餘取樣固定 temperature=0。
# =====================================================================
set -Eeuo pipefail

SELF="$(readlink -f -- "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "${SELF}")" && pwd)"
# shellcheck source=hp-common.sh
source "${SCRIPT_DIR}/hp-common.sh"

hp_load_host_env
id="${1:-$(cat "${HP_STATE_DIR}/last-profile" 2>/dev/null || echo "${HP_DEFAULT_PROFILE}")}"
shift || true
efforts="${*:-low high}"
hp_load_profile "${id}"

curl -sf -m 3 -o /dev/null "${HP_READY_URL}" || hp_die "服務未就緒：${HP_READY_URL}"

echo "profile : ${HP_PROFILE_ID} (${SERVED_MODEL_NAME})  ctx=${CONTEXT}"
echo "efforts : ${efforts}   max_tokens=${HP_QUALITY_TOKENS:-2048}"
echo

python3 - "${HP_BASE_URL}" "${SERVED_MODEL_NAME}" "${efforts}" "${HP_QUALITY_TOKENS:-2048}" <<'PY'
import json, re, sys, time, urllib.request

base, model, efforts_s, max_tokens = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
efforts = efforts_s.split()

def num_in(text, target):
    return bool(re.search(rf"(?<![\d.]){re.escape(str(target))}(?![\d])", text.replace(",", "")))

TASKS = [
    ("math-change",
     "Pens cost $2.50 each and notebooks $4.75 each. I buy 6 pens and 4 notebooks and pay with $50. "
     "How much change do I get? Answer with the number only.",
     lambda t: num_in(t, "16")),
    ("code-trace",
     "What does this Python expression print? print(sum(i*i for i in range(4))) Answer with the number only.",
     lambda t: num_in(t, "14")),
    ("json-shape",
     'Return ONLY a JSON object for name "Ada", age 36, tags ["math","code"]. No prose.',
     lambda t: (lambda d: d.get("name") == "Ada" and d.get("age") == 36 and sorted(d.get("tags", [])) == ["code", "math"])(
         json.loads(re.search(r"\{.*\}", t, re.S).group(0)))),
    ("sql-top3",
     "Write one SQL query returning the top 3 customers by total revenue from orders(customer_id, total). "
     "Use GROUP BY, ORDER BY DESC and LIMIT 3.",
     lambda t: all(k in t.upper() for k in ("GROUP BY", "ORDER BY", "DESC", "LIMIT 3"))),
    ("logic",
     "All Bloops are Razzies. Some Razzies are Lazzies. Can we conclude that some Bloops are Lazzies? "
     "Answer yes or no only.",
     lambda t: re.match(r"^\W*(no)\b", t.strip(), re.I) is not None),
    ("unit",
     "How many bytes are in exactly 3.5 GiB? Answer with the integer only.",
     lambda t: num_in(t, "3758096384")),
    ("reverse",
     "Reverse the characters of 'stressed' and reply with only the result.",
     lambda t: "desserts" in t.lower()),
    ("mcq",
     "Which sort has O(n log n) average time: A) bubble sort B) merge sort C) insertion sort D) linear search. "
     "Reply with the letter only.",
     lambda t: re.match(r"^\W*(B)\b", t.strip(), re.I) is not None),
    # --- 有鑑別力的題目 ---
    ("debug-fix",
     "This function is wrong:\n"
     "def total(nums):\n    s = 0\n    for i in range(len(nums)):\n        s += nums[i]\n"
     "    return s / (len(nums) - 1)\n"
     "For nums=[4, 6, 8] it should return the arithmetic mean. What is the correct value? "
     "Answer with the number only.",
     lambda t: num_in(t, "6")),
    ("tool-json",
     'Call the tool get_weather with city "Kyoto" and unit "celsius". Reply with ONLY this JSON shape: '
     '{"name": <tool name>, "arguments": {"city": ..., "unit": ...}}',
     lambda t: (lambda d: d.get("name") == "get_weather"
                and d.get("arguments", {}).get("city") == "Kyoto"
                and str(d.get("arguments", {}).get("unit")).lower() == "celsius")(
         json.loads(re.search(r"\{.*\}", t, re.S).group(0)))),
    ("schedule",
     "Task A starts Monday 2026-12-14 and takes 3 working days (Mon-Fri only). Task B starts on the next "
     "working day after A finishes and takes 2 working days. On which date does B finish? "
     "Answer with the date only in YYYY-MM-DD form.",
     lambda t: "2026-12-18" in t),
    ("retrieve-long", None, lambda t: "AX-4471" in t),
]

# 長上下文檢索題：把 needle 埋在約 20K token 的填充文字中
UNIT = ("The quarterly operations review covered staffing, budget lines, vendor contracts, "
        "facility maintenance, and the migration of internal dashboards. ")
FILLER = UNIT * 600                      # ≈ 90K 字元 ≈ 22K token
NEEDLE = ("Note for the archive: the access code for project Halcyon is AX-4471 and it must "
          "not be shared outside the review committee. ")
_mid = len(FILLER) // 2
LONG_PROMPT = (FILLER[:_mid] + "\n\n" + NEEDLE + "\n\n" + FILLER[_mid:] +
               "\n\nQuestion: What is the access code for project Halcyon? "
               "Answer with the code only.")

for i, (name, prompt, check) in enumerate(TASKS):
    if name == "retrieve-long":
        TASKS[i] = (name, LONG_PROMPT, check)

def ask(task_prompt, effort):
    body = json.dumps({
        "model": model,
        "messages": [{"role": "user", "content": task_prompt}],
        "max_tokens": max_tokens,
        "temperature": 0.0,
        "stream": False,
        "reasoning_effort": effort,
    }).encode()
    req = urllib.request.Request(base + "/chat/completions", data=body,
                                 headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=1800) as r:
        d = json.load(r)
    wall = time.time() - t0
    usage = d.get("usage") or {}
    detail = usage.get("completion_tokens_details") or {}
    return {
        "text": d["choices"][0]["message"].get("content") or "",
        "wall": wall,
        "out": usage.get("completion_tokens") or 0,
        "reason": detail.get("reasoning_tokens") or 0,
        "finish": d["choices"][0].get("finish_reason"),
    }

summary = {}
for effort in efforts:
    print(f"=== effort={effort} ===")
    passed = 0
    times, outs, reasons = [], [], []
    for name, prompt, check in TASKS:
        try:
            r = ask(prompt, effort)
            ok = check(r["text"])
        except Exception as e:
            r = {"wall": 0, "out": 0, "reason": 0, "finish": f"ERR {e}"}
            ok = False
        passed += bool(ok)
        times.append(r["wall"]); outs.append(r["out"]); reasons.append(r["reason"])
        print(f"  {'PASS' if ok else 'FAIL'}  {name:12} {r['wall']:6.2f}s  "
              f"out={r['out']:>4} reason={r['reason']:>4} finish={r['finish']}")
    n = len(TASKS)
    print(f"  => {passed}/{n} correct   mean {sum(times)/n:.2f}s/題   "
          f"total out {sum(outs)} tok (reasoning {sum(reasons)})")
    summary[effort] = (passed, n, sum(times) / n, sum(outs), sum(reasons))
    print()

print("=== 對照 ===")
print(f"{'effort':>8} {'correct':>8} {'mean s':>8} {'out tok':>8} {'reason':>8}")
for e, (p, n, t, o, rs) in summary.items():
    print(f"{e:>8} {p:>4}/{n:<3} {t:>8.2f} {o:>8} {rs:>8}")
PY
