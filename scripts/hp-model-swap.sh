#!/usr/bin/env bash
# =====================================================================
# hp-model-swap.sh — 換模型版本並保持「檔案 / models.lock / 服務」同步
#
#   halopoint models check    <profile>   只比對遠端 vs 本機，不改動
#   halopoint models update   <profile>   下載 → 驗證 → 停 → 備份 → 換上 → 改 lock → 驗證 → 啟動
#   halopoint models rollback <profile>   還原上一次 update 前的版本
#
# 前提：profile 內有 MODEL_REPO（及選用的 MODEL_REV、MMPROJ_REPO、DFLASH_REPO）。
# 檔案名稱必須與 profile 的 MODEL_FILE / MMPROJ_FILE / DFLASH_FILE 相同；
# 上游改檔名時請先改 profile，這是刻意的人工步驟。
# =====================================================================
set -Eeuo pipefail

SELF="$(readlink -f -- "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "${SELF}")" && pwd)"
# shellcheck source=hp-common.sh
source "${SCRIPT_DIR}/hp-common.sh"

hp_load_host_env

LOCK="${HP_REPO}/models.lock"

remote_sha() {
  # remote_sha <repo> <rev> <path> -> "sha size"（找不到則空）
  python3 - "$1" "$2" "$3" <<'PY'
import json, sys, urllib.parse, urllib.request
repo, rev, path = sys.argv[1], sys.argv[2], sys.argv[3]
d = path.rsplit("/", 1)[0] if "/" in path else None
url = f"https://huggingface.co/api/models/{repo}/tree/{urllib.parse.quote(rev, safe='')}"
if d:
    url += "/" + urllib.parse.quote(d)
try:
    j = json.load(urllib.request.urlopen(url, timeout=30))
except Exception:
    print("")
    sys.exit(0)
for f in j if isinstance(j, list) else []:
    if f.get("path") == path:
        sha = (f.get("lfs") or {}).get("oid") or ""
        print(f"{sha} {f.get('size', '')}")
        sys.exit(0)
print("")
PY
}

lock_sha() { awk -v p="$1" '$2 == p {print $1; exit}' "${LOCK}" 2>/dev/null || true; }

# 每個元件：rel path（相對 MODEL_ROOT）、絕對 dest、repo、rev、remote path
collect_components() {
  COMP_REL=(); COMP_DEST=(); COMP_REPO=(); COMP_REV=(); COMP_RPATH=()
  COMP_REL+=("${MODEL_SUBDIR}/${MODEL_FILE}")
  COMP_DEST+=("${HP_MODEL_PATH}")
  COMP_REPO+=("${MODEL_REPO:?profile 缺少 MODEL_REPO}")
  COMP_REV+=("${MODEL_REV:-main}")
  COMP_RPATH+=("${MODEL_FILE}")

  if [[ -n "${MMPROJ_FILE:-}" ]]; then
    COMP_REL+=("${MODEL_SUBDIR}/${MMPROJ_FILE}")
    COMP_DEST+=("${HP_MMPROJ_PATH}")
    COMP_REPO+=("${MMPROJ_REPO:-${MODEL_REPO}}")
    COMP_REV+=("${MMPROJ_REV:-${MODEL_REV:-main}}")
    COMP_RPATH+=("${MMPROJ_REMOTE_FILE:-${MMPROJ_FILE}}")
  fi

  if [[ -n "${DFLASH_FILE:-}" ]]; then
    COMP_REL+=("${MODEL_SUBDIR}/${DFLASH_FILE}")
    COMP_DEST+=("${HP_DFLASH_PATH}")
    COMP_REPO+=("${DFLASH_REPO:?profile 缺少 DFLASH_REPO}")
    COMP_REV+=("${DFLASH_REV:-main}")
    COMP_RPATH+=("${DFLASH_REMOTE_FILE:-${DFLASH_FILE}}")
  fi
}

do_check() {
  collect_components
  printf '%-52s %-12s %-12s %s\n' FILE CURRENT REMOTE STATUS
  local i cur rem rsha rsize
  local changed=0
  for i in "${!COMP_REL[@]}"; do
    cur="$(lock_sha "${COMP_REL[$i]}")"; cur="${cur:-missing}"
    rem="$(remote_sha "${COMP_REPO[$i]}" "${COMP_REV[$i]}" "${COMP_RPATH[$i]}")"
    rsha="${rem%% *}"; rsize="${rem##* }"
    if [[ -z "${rsha}" ]]; then
      status="remote-not-found"
    elif [[ "${rsha}" == "${cur}" ]]; then
      status="up-to-date"
    else
      status="UPDATE-AVAILABLE (${rsize} bytes)"; changed=1
    fi
    printf '%-52s %-12s %-12s %s\n' "${COMP_REL[$i]}" "${cur:0:12}" "${rsha:0:12}" "${status}"
  done
  return $(( changed == 0 ? 0 : 1 ))
}

do_update() {
  collect_components
  local i to_change=()
  for i in "${!COMP_REL[@]}"; do
    local cur rem
    cur="$(lock_sha "${COMP_REL[$i]}")"
    rem="$(remote_sha "${COMP_REPO[$i]}" "${COMP_REV[$i]}" "${COMP_RPATH[$i]}")"
    rem="${rem%% *}"
    [[ -z "${rem}" ]] && hp_die "遠端找不到 ${COMP_RPATH[$i]}（${COMP_REPO[$i]}@${COMP_REV[$i]}）"
    [[ "${rem}" == "${cur}" ]] || to_change+=("${i}")
  done

  if (( ${#to_change[@]} == 0 )); then
    hp_info "已是最新（models.lock 與遠端一致），無需變更"
    return 0
  fi

  hp_info "需要更新 ${#to_change[@]} 個檔案，先下載到暫存目錄 …"
  local stage="${HP_MODEL_DIR}/.incoming"
  rm -rf "${stage}"; mkdir -p "${stage}"

  for i in "${to_change[@]}"; do
    local url="https://huggingface.co/${COMP_REPO[$i]}/resolve/${COMP_REV[$i]}/${COMP_RPATH[$i]}"
    local tmp="${stage}/$(basename "${COMP_DEST[$i]}")"
    hp_info "download: ${COMP_REPO[$i]}@${COMP_REV[$i]}:${COMP_RPATH[$i]}"
    curl -L -C - --retry 10 --retry-delay 5 --retry-all-errors -# -o "${tmp}" "${url}"
    local want got
    want="$(remote_sha "${COMP_REPO[$i]}" "${COMP_REV[$i]}" "${COMP_RPATH[$i]}")"; want="${want%% *}"
    got="$(sha256sum "${tmp}" | awk '{print $1}')"
    [[ "${want}" == "${got}" ]] || hp_die "sha256 不符：${COMP_RPATH[$i]}
  expected ${want}
  actual   ${got}"
    hp_info "verified: $(basename "${tmp}")"
  done

  # --- 停服務、備份、替換 -------------------------------------------
  hp_info "停止 ${HP_PROFILE_ID}（替換執行中的模型檔）…"
  "${SCRIPT_DIR}/../bin/halopoint" stop "${HP_PROFILE_ID}" >/dev/null 2>&1 || true

  local backup="${HP_MODEL_DIR}/.previous/$(date -u +%Y%m%dT%H%M%SZ)"
  mkdir -p "${backup}"
  cp -a "${LOCK}" "${backup}/models.lock"
  for i in "${to_change[@]}"; do
    if [[ -f "${COMP_DEST[$i]}" ]]; then
      mkdir -p "$(dirname "${backup}/$(basename "${COMP_DEST[$i]}")")"
      cp --reflink=auto -a "${COMP_DEST[$i]}" "${backup}/$(basename "${COMP_DEST[$i]}")"
    fi
  done
  hp_info "備份: ${backup}"

  for i in "${to_change[@]}"; do
    mkdir -p "$(dirname "${COMP_DEST[$i]}")"
    mv "${stage}/$(basename "${COMP_DEST[$i]}")" "${COMP_DEST[$i]}"
  done
  rm -rf "${stage}"

  # --- 重寫 models.lock ---------------------------------------------
  local tmp_lock; tmp_lock="$(mktemp)"
  for i in "${to_change[@]}"; do
    grep -v -E "[[:space:]]${COMP_REL[$i]//\//\\/}$" "${LOCK}" >> "${tmp_lock}" || true
  done
  for i in "${to_change[@]}"; do
    local sha; sha="$(sha256sum "${COMP_DEST[$i]}" | awk '{print $1}')"
    printf '%s  %s\n' "${sha}" "${COMP_REL[$i]}" >> "${tmp_lock}"
  done
  # 保持註解在前、其餘依路徑排序
  {
    grep -E '^#|^$' "${tmp_lock}" || true
    grep -v -E '^#|^$' "${tmp_lock}" | sort -k2
  } > "${LOCK}.new"
  mv "${LOCK}.new" "${LOCK}"
  rm -f "${tmp_lock}"

  hp_info "models.lock 已更新："
  for i in "${to_change[@]}"; do grep -E "[[:space:]]${COMP_REL[$i]//\//\\/}$" "${LOCK}"; done

  "${SCRIPT_DIR}/hp-models.sh" verify --force

  hp_info "重新啟動 ${HP_PROFILE_ID} …"
  "${SCRIPT_DIR}/../bin/halopoint" use "${HP_PROFILE_ID}" | tail -3

  hp_info "完成。請把新的 digest 補進 docs/ 與 handoff.md 後再 commit。"
}

do_rollback() {
  local backup
  backup="$(ls -1d "${HP_MODEL_DIR}"/.previous/* 2>/dev/null | tail -1 || true)"
  [[ -n "${backup}" ]] || hp_die "沒有可還原的備份（${HP_MODEL_DIR}/.previous）"
  hp_info "還原自 ${backup}"
  "${SCRIPT_DIR}/../bin/halopoint" stop "${HP_PROFILE_ID}" >/dev/null 2>&1 || true

  local f base
  for f in "${backup}"/*; do
    base="$(basename "${f}")"
    [[ "${base}" == "models.lock" ]] && continue
    if [[ -f "${HP_MODEL_DIR}/${MODEL_FILE}" && "${base}" == "$(basename "${MODEL_FILE}")" ]]; then
      cp --reflink=auto -a "${f}" "${HP_MODEL_PATH}"
    elif [[ -n "${MMPROJ_FILE:-}" && "${base}" == "$(basename "${MMPROJ_FILE}")" ]]; then
      cp --reflink=auto -a "${f}" "${HP_MMPROJ_PATH}"
    elif [[ -n "${DFLASH_FILE:-}" && "${base}" == "$(basename "${DFLASH_FILE}")" ]]; then
      cp --reflink=auto -a "${f}" "${HP_DFLASH_PATH}"
    fi
  done
  cp -a "${backup}/models.lock" "${LOCK}"
  "${SCRIPT_DIR}/hp-models.sh" verify --force
  "${SCRIPT_DIR}/../bin/halopoint" use "${HP_PROFILE_ID}" | tail -3
  hp_info "還原完成"
}

cmd="${1:-check}"
shift || true
id="${1:-}"
hp_require_profile "${id}"
hp_load_profile "${id}"

case "${cmd}" in
  check)    do_check ;;
  update)   do_update ;;
  rollback) do_rollback ;;
  *) echo "用法: hp-model-swap.sh check|update|rollback <profile>" >&2; exit 2 ;;
esac
