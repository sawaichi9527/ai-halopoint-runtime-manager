#!/usr/bin/env bash
# =====================================================================
# tests/lint.sh — 不需要 GPU 的靜態檢查
#
#   ./tests/lint.sh
#
# 檢查項目：
#   1. 所有 bash 檔語法正確（bash -n）
#   2. 有 shellcheck 就一起跑（沒有則跳過）
#   3. runtimes.d/*.conf 必填欄位齊全、數值合法
#   4. models.lock 格式正確
#   5. 腳本沒有 CRLF（在 Linux 上執行會壞）
#   6. 沒有把主機設定檔一起提交
# =====================================================================
set -Eeuo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO}"

fails=0
ok()   { printf '[ OK ] %s\n' "$*"; }
bad()  { printf '[FAIL] %s\n' "$*"; fails=$((fails+1)); }
skip() { printf '[skip] %s\n' "$*"; }

echo "=== 1. bash 語法 ==="
shopt -s nullglob
files=(bin/halopoint scripts/*.sh tests/*.sh)
for f in "${files[@]}"; do
  if bash -n "${f}" 2>/tmp/hp_lint_err; then
    ok "${f}"
  else
    bad "${f}: $(cat /tmp/hp_lint_err)"
  fi
done

echo
echo "=== 2. shellcheck ==="
if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck -S warning -x "${files[@]}"; then ok "shellcheck 通過"; else bad "shellcheck 有問題"; fi
else
  skip "未安裝 shellcheck"
fi

echo
echo "=== 3. profile 欄位 ==="
required=(RUNTIME_ID ENGINE IMAGE DISPLAY_NAME MODEL_SUBDIR MODEL_FILE
          SERVED_MODEL_NAME CONTEXT SESSIONS PORT SPECULATIVE
          CACHE_RAM_BYTES CACHE_DISK_BYTES RESTART_POLICY)
for p in runtimes.d/*.conf; do
  [[ -e "${p}" ]] || { skip "沒有 runtimes.d/*.conf"; continue; }
  # 直接 source 取得實際值（避免用 sed 解析引號與行內註解）
  (
    set +u
    # shellcheck source=/dev/null
    source "./${p}"
    if [[ "${ENGINE:-gufo}" == "compose" ]]; then
      for k in RUNTIME_ID ENGINE DISPLAY_NAME STACK_DIR COMPOSE_FILE PORT; do
        [[ -n "${!k:-}" ]] || echo "[FAIL] ${p}: 缺少 ${k}"
      done
      [[ "${PORT:-}" =~ ^[0-9]+$ ]] || echo "[FAIL] ${p}: PORT 不是數字（${PORT:-}）"
      if [[ "${COMPOSE_FILE:-}" == /* || "${COMPOSE_FILE:-}" == *".."* ]]; then
        echo "[FAIL] ${p}: COMPOSE_FILE 應為相對於 STACK_DIR 的路徑（現在是 ${COMPOSE_FILE:-}）"
      fi
    else
      for k in "${required[@]}"; do
        if [[ -z "${!k:-}" ]]; then
          echo "[FAIL] ${p}: 缺少 ${k}"
        fi
      done
      for k in CONTEXT SESSIONS PORT CACHE_RAM_BYTES CACHE_DISK_BYTES; do
        v="${!k:-}"
        [[ "${v}" =~ ^[0-9]+$ ]] || echo "[FAIL] ${p}: ${k} 不是數字（${v}）"
      done
      if [[ "${MODEL_FILE}" == /* || "${MODEL_FILE}" == *".."* ]]; then
        echo "[FAIL] ${p}: MODEL_FILE 必須是相對於 MODEL_SUBDIR 的路徑（現在是 ${MODEL_FILE}）"
      fi
    fi
  ) | tee /tmp/hp_lint_profile
  if [[ -s /tmp/hp_lint_profile ]]; then
    fails=$(( fails + $(wc -l < /tmp/hp_lint_profile) ))
  else
    ok "${p}"
  fi
done

echo
echo "=== 4. models.lock ==="
if [[ -f models.lock ]]; then
  n=0
  while IFS= read -r line; do
    [[ "${line}" =~ ^# ]] && continue
    [[ -z "${line// }" ]] && continue
    if [[ "${line}" =~ ^[0-9a-f]{64}[[:space:]]{2}[^[:space:]].*$ ]]; then
      n=$((n+1))
    else
      bad "models.lock 格式錯誤: ${line}"
    fi
  done < models.lock
  ok "models.lock 條目 ${n} 筆"
else
  bad "缺少 models.lock"
fi

echo
echo "=== 5. 換行格式 ==="
crlf=0
for f in "${files[@]}" runtimes.d/*.conf config/*.example models.lock; do
  [[ -f "${f}" ]] || continue
  if grep -qU $'\r' "${f}" 2>/dev/null; then
    bad "${f} 含 CRLF"; crlf=1
  fi
done
(( crlf == 0 )) && ok "全部為 LF"

echo
echo "=== 6. 機密檔未被追蹤 ==="
if git rev-parse --git-dir >/dev/null 2>&1; then
  if git ls-files --error-unmatch config/halopoint.env >/dev/null 2>&1; then
    bad "config/halopoint.env 不應被 git 追蹤"
  else
    ok "config/halopoint.env 未被追蹤"
  fi
else
  skip "不是 git repo"
fi

echo
if (( fails > 0 )); then
  echo "結果: ${fails} 項失敗"
  exit 1
fi
echo "結果: 全部通過"
