#!/usr/bin/env bash
# =====================================================================
# hp-common.sh — halopoint 共用層（被 bin/halopoint 與 scripts/hp-* source）
#
# 設計原則（對照 ai-gb10-cluster-runtime-manager）：
#   - runtimes.d/*.conf 是唯一權威；本檔只負責載入、驗證與渲染
#   - 不在腳本裡硬寫任何 per-model 分支
#   - 主機專屬設定放 ~/docker-stacks/config/halopoint.env（不進 git）
# =====================================================================
set -Eeuo pipefail

# ---- 路徑 ------------------------------------------------------------
HP_SELF="${BASH_SOURCE[0]}"
HP_SCRIPTS_DIR="$(cd "$(dirname "${HP_SELF}")" && pwd)"
HP_REPO="$(cd "${HP_SCRIPTS_DIR}/.." && pwd)"
HP_RUNTIMES_DIR="${HP_REPO}/runtimes.d"
HP_CMD="${HP_CMD:-$(basename "${HP_SELF}")}"

HP_HOST_ENV="${HALOPOINT_ENV:-${HOME}/docker-stacks/config/halopoint.env}"

# ---- 輸出 ------------------------------------------------------------
hp_die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
hp_warn() { printf 'WARN:  %s\n' "$*" >&2; }
hp_info() { printf '%s\n' "$*"; }

# ---- 主機設定 --------------------------------------------------------
hp_host_env_exists() { [[ -r "${HP_HOST_ENV}" ]]; }

hp_require_host_env() {
  if ! hp_host_env_exists; then
    cat >&2 <<EOF
ERROR: 找不到主機設定 ${HP_HOST_ENV}

請先建立（範例在 repo 的 config/halopoint.env.example）：
  mkdir -p "\$(dirname ${HP_HOST_ENV})"
  cp "${HP_REPO}/config/halopoint.env.example" "${HP_HOST_ENV}"
  chmod 600 "${HP_HOST_ENV}"
  \$EDITOR "${HP_HOST_ENV}"
EOF
    exit 1
  fi
}

# shellcheck disable=SC1090
hp_load_host_env() {
  hp_require_host_env
  # shellcheck source=/dev/null
  source "${HP_HOST_ENV}"
  : "${HOST_LAN_IP:?halopoint.env 缺少 HOST_LAN_IP}"
  : "${MODEL_ROOT:?halopoint.env 缺少 MODEL_ROOT}"
  : "${STACK_ROOT:?halopoint.env 缺少 STACK_ROOT}"
  : "${VIDEO_GID:?halopoint.env 缺少 VIDEO_GID}"
  : "${RENDER_GID:?halopoint.env 缺少 RENDER_GID}"
  HP_STATE_DIR="${HP_STATE_DIR:-${STACK_ROOT}/.halopoint}"
  HP_LOG_ROOT="${HP_LOG_ROOT:-${STACK_ROOT}/logs}"
  HP_DEFAULT_PROFILE="${HP_DEFAULT_PROFILE:-qwen4-ablit-mtp}"
  mkdir -p "${HP_STATE_DIR}" "${HP_LOG_ROOT}"
}

# ---- profile ---------------------------------------------------------
hp_profile_file() { printf '%s/%s.conf\n' "${HP_RUNTIMES_DIR}" "$1"; }

hp_profile_exists() { [[ -r "$(hp_profile_file "$1")" ]]; }

hp_require_profile() {
  local id="${1:-}"
  [[ -n "${id}" ]] || hp_die "缺少 profile 名稱"
  hp_profile_exists "${id}" || {
    hp_warn "找不到 profile: ${id}"
    hp_info "可用 profile:"
    hp_profile_list_ids | sed 's/^/  - /' >&2
    exit 1
  }
}

hp_profile_list_ids() {
  local f
  for f in "${HP_RUNTIMES_DIR}"/*.conf; do
    [[ -e "${f}" ]] || continue
    basename "${f}" .conf
  done
}

HP_PROFILE_REQUIRED=(
  RUNTIME_ID ENGINE IMAGE DISPLAY_NAME MODEL_SUBDIR MODEL_FILE
  SERVED_MODEL_NAME CONTEXT SESSIONS PORT SPECULATIVE
  CACHE_RAM_BYTES CACHE_DISK_BYTES RESTART_POLICY
)

# 載入 profile 並推導所有路徑；呼叫前不應假設任何變數存在
hp_load_profile() {
  local id="$1" f
  f="$(hp_profile_file "${id}")"
  # 清掉上一份 profile 的殘留（同一 shell 內切換時）
  unset RUNTIME_ID ENGINE IMAGE DISPLAY_NAME MODEL_SUBDIR MODEL_FILE \
        ROLE MODE MMPROJ_FILE DFLASH_FILE SERVED_MODEL_NAME CONTEXT SESSIONS PORT \
        SPECULATIVE DFLASH_MODEL REASONING_EFFORT CACHE_RAM_BYTES \
        CACHE_DISK_BYTES CACHE_DISK_MAX_AGE RESTART_POLICY MAX_CONNECTIONS MAX_PENDING \
        STALL_TIMEOUT_MS KV_KIB_PER_TOKEN BIND_ADDR MAX_TOKENS MAX_REQUEST_BYTES \
        MODEL_REPO MODEL_REV MMPROJ_REPO MMPROJ_REV MMPROJ_REMOTE_FILE \
        DFLASH_REPO DFLASH_REV DFLASH_REMOTE_FILE

  # shellcheck source=/dev/null
  source "${f}"

  # 主機專屬覆寫（不進 git）：~/docker-stacks/config/runtimes.d/<id>.conf
  local override="${STACK_ROOT}/config/runtimes.d/${id}.conf"
  if [[ -f "${override}" ]]; then
    # shellcheck source=/dev/null
    source "${override}"
    HP_PROFILE_OVERRIDE=1
  else
    HP_PROFILE_OVERRIDE=0
  fi

  HP_PROFILE_ID="${RUNTIME_ID:?profile ${id} 缺少 RUNTIME_ID}"
  HP_PROFILE_NAME="${DISPLAY_NAME:-${RUNTIME_ID}}"
  HP_ENGINE="${ENGINE:-gufo}"
  HP_MODE="${MODE:-exclusive}"
  HP_CONTAINER="halopoint-${HP_PROFILE_ID}"
  HP_PROJECT="halopoint-${HP_PROFILE_ID}"
  HP_LOG_DIR="${HP_LOG_ROOT}/halopoint-${HP_PROFILE_ID}"

  if [[ "${HP_ENGINE}" == "compose" ]]; then
    # 外部既有 stack：直接用它的 compose 與目錄，不改 project name
    : "${STACK_DIR:?profile ${id} 缺少 STACK_DIR}"
    : "${COMPOSE_FILE:?profile ${id} 缺少 COMPOSE_FILE}"
    HP_EXT_STACK_DIR="${STACK_DIR}"
    HP_EXT_COMPOSE_FILE="${STACK_DIR}/${COMPOSE_FILE}"
    HP_EXT_AVAILABLE=0
    [[ -f "${HP_EXT_COMPOSE_FILE}" ]] && HP_EXT_AVAILABLE=1
    HP_BIND_ADDR="${BIND_ADDR:-${HOST_LAN_IP}}"
    HP_READY_URL="${HEALTH_URL:-http://${HP_BIND_ADDR}:${PORT}/}"
    HP_BASE_URL="http://${HP_BIND_ADDR}:${PORT}"
    HP_STACK_DIR="${STACK_DIR}"
    HP_CACHE_DIR=""
    HP_COMPOSE_FILE="${HP_EXT_COMPOSE_FILE}"
    HP_ENV_FILE=""
    HP_MODEL_DIR=""; HP_MODEL_PATH=""; HP_MMPROJ_PATH=""; HP_DFLASH_PATH=""
    HP_KV_KIB_PER_TOKEN=0
    HP_PID_FILE="${HP_STATE_DIR}/boot.${HP_PROFILE_ID}.pid"
    return 0
  fi

  local k
  for k in "${HP_PROFILE_REQUIRED[@]}"; do
    [[ -n "${!k:-}" ]] || hp_die "profile ${id} 缺少必填欄位 ${k}"
  done

  HP_MODEL_DIR="${MODEL_ROOT}/${MODEL_SUBDIR}"
  HP_MODEL_PATH="${HP_MODEL_DIR}/${MODEL_FILE}"
  HP_MMPROJ_PATH=""
  [[ -n "${MMPROJ_FILE:-}" ]] && HP_MMPROJ_PATH="${HP_MODEL_DIR}/${MMPROJ_FILE}"
  HP_DFLASH_PATH=""
  [[ -n "${DFLASH_FILE:-}" ]] && HP_DFLASH_PATH="${HP_MODEL_DIR}/${DFLASH_FILE}"

  HP_STACK_DIR="${STACK_ROOT}/halopoint-${HP_PROFILE_ID}"
  HP_CACHE_DIR="${HP_STACK_DIR}/cache"
  HP_COMPOSE_FILE="${HP_STACK_DIR}/docker-compose.yml"
  HP_ENV_FILE="${HP_STACK_DIR}/.env"
  HP_BIND_ADDR="${BIND_ADDR:-${HOST_LAN_IP}}"
  HP_BASE_URL="http://${HP_BIND_ADDR}:${PORT}/v1"
  HP_READY_URL="http://${HP_BIND_ADDR}:${PORT}/ready"
  HP_KV_KIB_PER_TOKEN="${KV_KIB_PER_TOKEN:-20}"
  HP_EXT_AVAILABLE=1
  HP_PID_FILE="${HP_STATE_DIR}/boot.${HP_PROFILE_ID}.pid"
}

# ---- docker ----------------------------------------------------------
hp_docker_ok() {
  command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1
}

hp_require_docker() {
  hp_docker_ok || hp_die "docker 不可用（檢查 docker 服務與使用者群組）"
}

hp_compose() { docker compose -p "${HP_PROJECT}" -f "${HP_COMPOSE_FILE}" "$@"; }

# 外部 stack（ENGINE=compose）：不要改 project name，沿用目錄名
hp_ext_project() { basename "${HP_EXT_STACK_DIR}"; }
hp_ext_compose() {
  docker compose --project-directory "${HP_EXT_STACK_DIR}" -f "${HP_EXT_COMPOSE_FILE}" "$@"
}

hp_container_state() {
  if [[ "${HP_ENGINE}" == "compose" ]]; then
    local st
    st="$(docker ps -a --filter "label=com.docker.compose.project=$(hp_ext_project)" \
          --format '{{.State}}' 2>/dev/null | head -1)"
    echo "${st:-absent}"
    return
  fi
  docker inspect -f '{{.State.Status}}' "${HP_CONTAINER}" 2>/dev/null || echo "absent"
}

# ---- 主機量測 --------------------------------------------------------
hp_mem_available_mib() {
  awk '/^MemAvailable:/ {printf "%d", $2/1024}' /proc/meminfo
}

hp_mem_total_mib() {
  awk '/^MemTotal:/ {printf "%d", $2/1024}' /proc/meminfo
}

hp_gtt_total_mib() {
  local f
  f="$(ls /sys/class/drm/card*/device/mem_info_gtt_total 2>/dev/null | head -1)"
  [[ -n "${f}" ]] || { echo 0; return; }
  awk -v b="$(cat "${f}")" 'BEGIN {printf "%d", b/1048576}'
}

hp_vram_total_mib() {
  local f
  f="$(ls /sys/class/drm/card*/device/mem_info_vram_total 2>/dev/null | head -1)"
  [[ -n "${f}" ]] || { echo 0; return; }
  awk -v b="$(cat "${f}")" 'BEGIN {printf "%d", b/1048576}'
}

hp_file_gib() {
  local p="$1"
  [[ -f "${p}" ]] || { echo 0; return; }
  awk -v b="$(stat -c '%s' "${p}")" 'BEGIN {printf "%.2f", b/1073741824}'
}

# 依 profile 估算 GPU（GTT）所需記憶體（MiB）。
# GTT 實際只放「權重 + mmproj + drafter + 引擎工作緩衝」；KV 與 cache-ram 在 host。
hp_estimate_gpu_mib() {
  local weights mmproj draft scratch
  weights=$(awk -v g="$(hp_file_gib "${HP_MODEL_PATH}")" 'BEGIN{printf "%d", g*1024}')
  mmproj=0
  [[ -n "${HP_MMPROJ_PATH}" ]] && mmproj=$(awk -v g="$(hp_file_gib "${HP_MMPROJ_PATH}")" 'BEGIN{printf "%d", g*1024}')
  draft=0
  [[ -n "${HP_DFLASH_PATH}" ]] && draft=$(awk -v g="$(hp_file_gib "${HP_DFLASH_PATH}")" 'BEGIN{printf "%d", g*1024}')
  scratch="${HALOPOINT_SCRATCH_MIB:-6144}"
  echo $(( weights + mmproj + draft + scratch ))
}

# 依 profile 估算 host RAM 所需記憶體（MiB）：KV（lazy commit）+ RAM 快取。
# 不包含 OS 本身，OS 另外由 HALOPOINT_SYSTEM_RESERVE_MIB 計入 MemAvailable 檢查。
hp_estimate_host_mib() {
  local kv cache
  kv=$(( SESSIONS * CONTEXT * HP_KV_KIB_PER_TOKEN / 1024 ))
  cache=$(( CACHE_RAM_BYTES / 1048576 ))
  echo $(( kv + cache ))
}

# 保留舊介面（KV + cache + OS）；新程式碼請用上面兩個分開的估算
hp_estimate_required_mib() {
  local gpu host
  gpu=$(hp_estimate_gpu_mib)
  host=$(hp_estimate_host_mib)
  echo $(( gpu + host + "${HALOPOINT_SYSTEM_RESERVE_MIB:-8192}" ))
}

hp_port_listening() {
  local port="$1"
  ss -ltn 2>/dev/null | awk -v p=":${port}" '$4 ~ p"$" {found=1} END {exit !found}'
}

# ---- 渲染 compose ----------------------------------------------------
hp_render_compose() {
  local spec_line dflash_line mmproj_line cache_disk_age_line
  spec_line="      --speculative ${SPECULATIVE}"
  dflash_line=""
  [[ -n "${DFLASH_FILE:-}" ]] && dflash_line="      --dflash-model /models/${DFLASH_FILE}"
  mmproj_line=""
  [[ -n "${MMPROJ_FILE:-}" ]] && mmproj_line="      --mmproj /models/${MMPROJ_FILE}"
  cache_disk_age_line=""
  [[ -n "${CACHE_DISK_MAX_AGE:-}" ]] && cache_disk_age_line="      --cache-disk-max-age ${CACHE_DISK_MAX_AGE}"

  mkdir -p "${HP_STACK_DIR}" "${HP_CACHE_DIR}" "${HP_LOG_DIR}"
  chmod 700 "${HP_STACK_DIR}"

  cat > "${HP_COMPOSE_FILE}" <<YAML
# 由 ${HP_CMD} 產生（${HP_PROFILE_ID}）— 請改 repo 的 scripts/hp-common.sh
services:
  llm:
    image: ${IMAGE}
    container_name: ${HP_CONTAINER}
    restart: ${RESTART_POLICY}
    stop_grace_period: 60s
    devices:
      - /dev/kfd:/dev/kfd
      - /dev/dri:/dev/dri
    group_add:
      - "${VIDEO_GID}"
      - "${RENDER_GID}"
    ipc: host
    ulimits:
      memlock: -1
    ports:
      - "${HP_BIND_ADDR}:${PORT}:8080"
    volumes:
      - type: bind
        source: ${HP_MODEL_DIR}
        target: /models
        read_only: true
        bind:
          create_host_path: false
      - type: bind
        source: ${HP_CACHE_DIR}
        target: /cache
        bind:
          create_host_path: false
    logging:
      driver: json-file
      options:
        max-size: "50m"
        max-file: "3"
    command: >
      gufo serve --host 0.0.0.0 --port 8080
      --max-connections ${MAX_CONNECTIONS:-64}
      --max-request-bytes ${MAX_REQUEST_BYTES:-33554432}
      llm
      --model /models/${MODEL_FILE}
      --served-model-name ${SERVED_MODEL_NAME}
      --sessions ${SESSIONS}
      --context ${CONTEXT}
      --max-tokens ${MAX_TOKENS:-65536}
${spec_line}
${dflash_line}
${mmproj_line}
      --reasoning-effort ${REASONING_EFFORT:-low}
      --max-pending ${MAX_PENDING:-24}
      --stall-timeout-ms ${STALL_TIMEOUT_MS:-120000}
      --cache-ram-bytes ${CACHE_RAM_BYTES}
      --cache-disk /cache
      --cache-disk-bytes ${CACHE_DISK_BYTES}
${cache_disk_age_line}
YAML

  # 移除條件式留下的空行
  sed -i '/^$/d' "${HP_COMPOSE_FILE}"
}

hp_write_env_file() {
  cat > "${HP_ENV_FILE}" <<ENV
# 由 ${HP_CMD} 產生（${HP_PROFILE_ID}）— 不要手改，重跑 ${HP_CMD} use 會覆蓋
HP_PROFILE=${HP_PROFILE_ID}
HP_BASE_URL=${HP_BASE_URL}
HP_CONTAINER=${HP_CONTAINER}
HP_MODEL_PATH=${HP_MODEL_PATH}
ENV
  chmod 600 "${HP_ENV_FILE}"
}

# ---- readiness -------------------------------------------------------
hp_wait_ready() {
  local timeout="${1:-900}" start now elapsed
  start=$(date +%s)
  while :; do
    if curl -sf -m 2 -o /dev/null "${HP_READY_URL}"; then
      return 0
    fi
    now=$(date +%s); elapsed=$(( now - start ))
    if (( elapsed >= timeout )); then
      echo "TIMEOUT after ${elapsed}s (${HP_READY_URL})" >&2
      return 1
    fi
    if [[ "$(hp_container_state)" == "exited" ]]; then
      echo "容器已退出，最後 40 行 log:" >&2
      docker logs --tail 40 "${HP_CONTAINER}" >&2 || true
      return 1
    fi
    printf '\r等待 /ready … %ss' "${elapsed}" >&2
    sleep 3
  done
}

# ---- 共用輸出 --------------------------------------------------------
hp_print_endpoint() {
  hp_info "  base_url : ${HP_BASE_URL}"
  hp_info "  model id : ${SERVED_MODEL_NAME}"
  hp_info "  ready    : ${HP_READY_URL}"
}
