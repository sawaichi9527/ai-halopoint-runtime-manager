#!/usr/bin/env bash
# =====================================================================
# hp-models.sh — 模型取得與完整性驗證
#
#   hp-models.sh list                    列出 profile 對應的模型與檔案狀態
#   hp-models.sh verify                  依 models.lock 驗證 sha256
#   hp-models.sh ensure <profile|all>    缺檔就補（先試本機 import，再下載）
#   hp-models.sh import <profile>        從 LMSTUDIO_SOURCE reflink 複製
#   hp-models.sh download <profile>      從 Hugging Face 下載缺的檔案
#
# 設計：Gufo 的 `gufo model install` 會 pin 官方權重並驗 SHA，會排除
# abliterated 版本，所以本專案自己管模型。所有下載都先落到 *.part，
# sha256 通過才改名。
# =====================================================================
set -Eeuo pipefail

SELF="$(readlink -f -- "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "${SELF}")" && pwd)"
# shellcheck source=hp-common.sh
source "${SCRIPT_DIR}/hp-common.sh"

hp_load_host_env

LOCK="${HP_REPO}/models.lock"
LMSTUDIO_SOURCE="${LMSTUDIO_SOURCE:-/mnt/m88/ai_models/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF}"

# HF 來源（固定 repo；revision 用 main，digest 由 models.lock 把關）
HF_REPO="${HF_REPO:-SC117/Qwen4-35B-A3B-abliterated-UD-GGUF}"
HF_DFLASH_REPO="${HF_DFLASH_REPO:-gufo-org/Qwen4-35B-A3B-DFlash2-GGUF}"

hf_url() { printf 'https://huggingface.co/%s/resolve/main/%s\n' "$1" "$2"; }

sha_of() { sha256sum "$1" | awk '{print $1}'; }

expected_sha() {
  # expected_sha <relative-path-from-MODEL_ROOT>
  [[ -f "${LOCK}" ]] || return 1
  awk -v p="$1" '$2 == p {print $1; exit}' "${LOCK}"
}

cmd="${1:-list}"
shift || true

case "${cmd}" in
  list)
    for p in $(hp_profile_list_ids); do
      (
        hp_load_profile "${p}"
        printf '%s\n' "${HP_PROFILE_ID}  (${DISPLAY_NAME})"
        printf '  model   : %s %s\n' "${HP_MODEL_PATH}" \
          "$([[ -f "${HP_MODEL_PATH}" ]] && echo "[$(hp_file_gib "${HP_MODEL_PATH}") GiB]" || echo '[missing]')"
        if [[ -n "${DFLASH_FILE:-}" ]]; then
          printf '  drafter : %s %s\n' "${HP_DFLASH_PATH}" \
            "$([[ -f "${HP_DFLASH_PATH}" ]] && echo '[ok]' || echo '[missing]')"
        fi
        if [[ -n "${MMPROJ_FILE:-}" ]]; then
          printf '  mmproj  : %s %s\n' "${HP_MMPROJ_PATH}" \
            "$([[ -f "${HP_MMPROJ_PATH}" ]] && echo '[ok]' || echo '[missing]')"
        fi
      )
    done
    ;;

  verify)
    [[ -f "${LOCK}" ]] || hp_die "沒有 ${LOCK}（先跑 halopoint models ensure）"
    force="${1:-}"
    cache="${HP_STATE_DIR}/models-verified.cache"
    mkdir -p "${HP_STATE_DIR}"

    lock_hash="$(sha256sum "${LOCK}" | awk '{print $1}')"
    listing="$(
      cd "${MODEL_ROOT}" || exit 1
      while IFS= read -r line; do
        [[ "${line}" == \#* ]] && continue
        [[ -z "${line// }" ]] && continue
        p="${line#*  }"
        if [[ -f "${p}" ]]; then
          printf '%s %s\n' "${p}" "$(stat -c '%s-%Y' "${p}")"
        else
          printf '%s MISSING\n' "${p}"
        fi
      done < "${LOCK}"
    )"
    fp="$(printf '%s\n%s\n' "${lock_hash}" "${listing}" | sha256sum | awk '{print $1}')"

    if [[ "${force}" != "--force" && -f "${cache}" && "$(cat "${cache}")" == "${fp}" ]]; then
      echo "cached: models.lock 驗證通過（檔案未變；--force 可強制重算）"
      exit 0
    fi

    ( cd "${MODEL_ROOT}" && sha256sum -c "${LOCK}" ) || exit 1
    printf '%s' "${fp}" > "${cache}"
    echo "verified: ${fp:0:12}（已快取）"
    ;;

  import)
    id="${1:-}"
    hp_require_profile "${id}"
    hp_load_profile "${id}"
    [[ -d "${LMSTUDIO_SOURCE}" ]] || hp_die "找不到來源目錄 ${LMSTUDIO_SOURCE}"
    mkdir -p "$(dirname "${HP_MODEL_PATH}")"

    import_one() {
      local rel="$1" src="$LMSTUDIO_SOURCE/$(basename "$1")" dst="${MODEL_ROOT}/$1" want got
      [[ -f "${dst}" ]] && { echo "exists: ${rel}"; return 0; }
      [[ -f "${src}" ]] || return 1
      want="$(expected_sha "${rel}" || true)"
      echo "copy:   ${rel} (reflink)"
      cp --reflink=auto --preserve=mode,timestamps "${src}" "${dst}.part"
      got="$(sha_of "${dst}.part")"
      if [[ -n "${want}" && "${got}" != "${want}" ]]; then
        hp_die "sha256 不符: ${rel}
  expected ${want}
  actual   ${got}"
      fi
      mv "${dst}.part" "${dst}"
      echo "ok:     ${rel}"
    }

    rel_model="${MODEL_SUBDIR}/${MODEL_FILE}"
    import_one "${rel_model}" || hp_warn "來源沒有 ${rel_model}，稍後用 download"
    [[ -n "${MMPROJ_FILE:-}" ]] && { import_one "${MODEL_SUBDIR}/${MMPROJ_FILE}" || hp_warn "來源沒有 mmproj"; }
    ;;

  download)
    id="${1:-}"
    hp_require_profile "${id}"
    hp_load_profile "${id}"
    needed=0

    fetch() {
      # fetch <repo> <repo-path> <absolute-dest>
      local repo="$1" rpath="$2" dest="$3" want got
      [[ -f "${dest}" ]] && { echo "exists: ${dest}"; return 0; }
      want="$(expected_sha "${dest#${MODEL_ROOT}/}" || true)"
      mkdir -p "$(dirname "${dest}")"
      echo "download: $(hf_url "${repo}" "${rpath}")"
      if [[ -f "${dest}.part" ]]; then
        curl -L -C - --retry 10 --retry-delay 5 --retry-all-errors -# -o "${dest}.part" "$(hf_url "${repo}" "${rpath}")"
      else
        curl -L --retry 10 --retry-delay 5 --retry-all-errors -# -o "${dest}.part" "$(hf_url "${repo}" "${rpath}")"
      fi
      if [[ -n "${want}" ]]; then
        got="$(sha_of "${dest}.part")"
        [[ "${got}" == "${want}" ]] || hp_die "sha256 不符: ${dest}
  expected ${want}
  actual   ${got}"
      else
        hp_warn "models.lock 沒有 ${dest} 的 digest，跳過驗證"
      fi
      mv "${dest}.part" "${dest}"
      echo "ok: ${dest}"
    }

    fetch "${HF_REPO}" "${MODEL_FILE}" "${HP_MODEL_PATH}"
    [[ -n "${MMPROJ_FILE:-}" ]] && fetch "${HF_REPO}" "${MMPROJ_FILE}" "${HP_MMPROJ_PATH}"
    if [[ -n "${DFLASH_FILE:-}" ]]; then
      fetch "${HF_DFLASH_REPO}" "${DFLASH_FILE}" "${HP_DFLASH_PATH}"
    fi
    ;;

  ensure)
    id="${1:-all}"
    if [[ "${id}" == "all" ]]; then ids="$(hp_profile_list_ids)"; else ids="${id}"; fi
    for p in ${ids}; do
      hp_load_profile "${p}"
      "${SELF}" import "${p}" || true
      "${SELF}" download "${p}"
    done
    if [[ -f "${LOCK}" ]]; then "${SELF}" verify; fi
    ;;

  *)
    hp_warn "未知子指令: ${cmd}"
    echo "用法: hp-models.sh list|verify|ensure|import|download [profile]" >&2
    exit 2
    ;;
esac
