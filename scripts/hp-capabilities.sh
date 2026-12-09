#!/usr/bin/env bash
# =====================================================================
# hp-capabilities.sh — 驗證模型對外能力（工具、視覺、結構化輸出）
#
#   halopoint capabilities [profile]
#
# 四項檢查，全部走 OpenAI 相容 API（不經 LiteLLM，直接打 profile 的 port）：
#   1. tool call（tool_choice=auto）→ 應回 tool_calls
#   2. tool_choice=required        → 必須回 tool_calls
#   3. vision（1x1 PNG data URI）  → 應回答顏色
#   4. response_format=json_object → 應回合法 JSON
#
# 換模型版本後（models update）建議跑一次，確認能力沒有退化。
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

echo "profile: ${HP_PROFILE_ID} (${SERVED_MODEL_NAME})  ${HP_BASE_URL}"
echo

python3 - "${HP_BASE_URL}" "${SERVED_MODEL_NAME}" <<'PY'
import base64, json, sys, urllib.error, urllib.request

base, model = sys.argv[1], sys.argv[2]
URL = base.rstrip("/") + "/chat/completions"
fails = 0

def call(body):
    body = dict(body, stream=False, temperature=0,
                chat_template_kwargs={"enable_thinking": False})
    req = urllib.request.Request(URL, data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=600) as r:
            return json.load(r), None
    except urllib.error.HTTPError as e:
        return None, f"HTTP {e.code} {e.read().decode()[:140]}"

def report(name, ok, detail):
    global fails
    print(("PASS  " if ok else "FAIL  ") + name.ljust(26) + str(detail))
    if not ok:
        fails += 1

tools = [{"type": "function", "function": {
    "name": "get_weather", "description": "Get current weather for a city",
    "parameters": {"type": "object",
                   "properties": {"city": {"type": "string"}, "unit": {"type": "string"}},
                   "required": ["city"]}}}]

d, err = call({"model": model, "max_tokens": 512,
               "messages": [{"role": "user", "content": "What is the weather in Kyoto? Use the get_weather tool."}],
               "tools": tools, "tool_choice": "auto"})
if err:
    report("tool call (auto)", False, err)
else:
    ch = d["choices"][0]
    tcs = ch["message"].get("tool_calls") or []
    name = tcs[0]["function"]["name"] if tcs else "-"
    args = tcs[0]["function"]["arguments"] if tcs else ""
    report("tool call (auto)", bool(tcs), f"finish={ch.get('finish_reason')} {name} {args[:60]}")

d, err = call({"model": model, "max_tokens": 256,
               "messages": [{"role": "user", "content": "Tell me about Kyoto."}],
               "tools": tools, "tool_choice": "required"})
if err:
    report("tool_choice=required", False, err)
else:
    tcs = d["choices"][0]["message"].get("tool_calls") or []
    report("tool_choice=required", bool(tcs), f"tool_calls={len(tcs)}")

png = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
uri = "data:image/png;base64," + base64.b64encode(png).decode()
d, err = call({"model": model, "max_tokens": 32,
               "messages": [{"role": "user", "content": [
                   {"type": "text", "text": "What colour is this image? One word."},
                   {"type": "image_url", "image_url": {"url": uri}}]}]})
if err:
    report("vision input", False, err)
else:
    ans = (d["choices"][0]["message"].get("content") or "").strip()
    report("vision input", "red" in ans.lower(), repr(ans[:40]))

d, err = call({"model": model, "max_tokens": 128,
               "messages": [{"role": "user", "content": "Return JSON with keys a and b, values 1 and 2. Only JSON."}],
               "response_format": {"type": "json_object"}})
if err:
    report("json_object", False, err)
else:
    txt = d["choices"][0]["message"].get("content") or ""
    try:
        obj = json.loads(txt)
        report("json_object", True, str(obj)[:60])
    except Exception:
        report("json_object", False, repr(txt[:60]))

print()
print(("全部通過" if fails == 0 else f"{fails} 項失敗"))
sys.exit(0 if fails == 0 else 1)
PY
