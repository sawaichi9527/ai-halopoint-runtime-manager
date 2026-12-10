#!/usr/bin/env bash
# =====================================================================
# hp-doctor.sh — 主機 / 模型 / 容器健康檢查
#
# 只讀取狀態並印出可執行的修正指令；不會修改 BIOS、grub、防火牆或 docker。
# 有 FAIL 時 exit 1；只有 WARN 時 exit 0。
# =====================================================================
set -Eeuo pipefail

SELF="$(readlink -f -- "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "${SELF}")" && pwd)"
# shellcheck source=hp-common.sh
source "${SCRIPT_DIR}/hp-common.sh"

FAILS=0
ok()   { printf '[ OK ] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*"; }
fail() { printf '[FAIL] %s\n' "$*"; FAILS=$(( FAILS + 1 )); }
info() { printf '[info] %s\n' "$*"; }

echo "=== halopoint doctor ==="
echo "host: $(hostname)  $(uname -srm)"
echo

echo "--- 設定 ---"
if hp_host_env_exists; then
  ok "halopoint.env: ${HP_HOST_ENV}"
  hp_load_host_env
else
  fail "缺少主機設定 ${HP_HOST_ENV}（cp config/halopoint.env.example 後編輯）"
fi
echo

echo "--- OS / kernel / firmware ---"
os_ver="$(. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-unknown}")"
info "OS: ${os_ver}"

kver="$(uname -r)"
kmaj="${kver%%.*}"
rest="${kver#*.}"; kmin="${rest%%.*}"
if (( kmaj > 6 || (kmaj == 6 && kmin >= 18) )); then
  ok "kernel ${kver}（Gufo 需求 ≥ 6.18.4）"
else
  warn "kernel ${kver} 低於建議值 6.18.4（仍可執行，但長上下文風險較高）"
fi

fw="$(dpkg-query -W -f='${Version}' linux-firmware 2>/dev/null || echo unknown)"
fw_digits="$(printf '%s' "${fw}" | tr -cd '0-9' | cut -c1-8)"
if [[ "${fw_digits}" =~ ^[0-9]{8}$ ]] && (( fw_digits >= 20260110 )); then
  ok "linux-firmware ${fw}"
else
  warn "linux-firmware ${fw}（建議 ≥ 20260110）"
fi
echo

echo "--- GPU / 裝置 ---"
if [[ -e /dev/kfd ]]; then ok "/dev/kfd 存在"; else fail "/dev/kfd 不存在（amdgpu 驅動未載入？）"; fi
render_nodes="$(ls /dev/dri/renderD* 2>/dev/null | tr '\n' ' ')"
if [[ -n "${render_nodes}" ]]; then ok "render node: ${render_nodes}"; else fail "找不到 /dev/dri/renderD*"; fi

gtt_mib="$(hp_gtt_total_mib)"
vram_mib="$(hp_vram_total_mib)"
if (( gtt_mib > 0 )); then
  info "GTT ${gtt_mib} MiB / VRAM ${vram_mib} MiB"
  if (( gtt_mib < 110000 )); then
    warn "GTT 低於 110 GiB；兩模型常駐需要 112 GiB（GRUB 已於 2026-12-09 設定，重開機後生效）"
  else
    ok "GTT 大小足夠（兩模型預算約 111.6 GiB）"
  fi
else
  fail "讀不到 mem_info_gtt_total"
fi
if (( vram_mib > 1024 )); then
  warn "BIOS UMA 目前 ${vram_mib} MiB（可設最小值就設；MS-S1 Max 395 BIOS v1.11 最低只能 1 GiB）"
else
  ok "BIOS UMA ${vram_mib} MiB（本平台 BIOS 允許的最小值；1 GiB 亦可接受）"
fi
echo

echo "--- 權限 ---"
if id -nG | tr ' ' '\n' | grep -qx video; then ok "使用者在 video 群組"; else fail "使用者不在 video 群組（sudo usermod -aG video,render \$USER）"; fi
if id -nG | tr ' ' '\n' | grep -qx render; then ok "使用者在 render 群組"; else fail "使用者不在 render 群組"; fi
info "ulimit -l = $(ulimit -l)（容器以 memlock: -1 覆蓋，主機值僅供參考）"
echo

echo "--- Docker ---"
if hp_docker_ok; then
  ok "docker $(docker --version 2>/dev/null | awk '{print $3}' | tr -d ,) / compose $(docker compose version --short 2>/dev/null || echo '?')"
else
  fail "docker 不可用（服務未啟動或使用者不在 docker 群組）"
fi
echo

if hp_host_env_exists; then
  echo "--- 模型 ---"
  if [[ -d "${MODEL_ROOT}" ]]; then
    ok "MODEL_ROOT ${MODEL_ROOT} ($(df -hT "${MODEL_ROOT}" | awk 'NR==2{print $2", 可用 "$5}'))"
  else
    fail "MODEL_ROOT 不存在: ${MODEL_ROOT}"
  fi

  for p in $(hp_profile_list_ids); do
    if ! (
      hp_load_profile "${p}"
      rc=0
      if [[ -f "${HP_MODEL_PATH}" ]]; then
        ok "${HP_PROFILE_ID}: $(basename "${HP_MODEL_PATH}") $(hp_file_gib "${HP_MODEL_PATH}") GiB"
      else
        fail "${HP_PROFILE_ID}: 缺少 ${HP_MODEL_PATH}（halopoint models ensure ${HP_PROFILE_ID}）"
        rc=1
      fi
      if [[ -n "${DFLASH_FILE:-}" ]]; then
        if [[ -f "${HP_DFLASH_PATH}" ]]; then
          ok "${HP_PROFILE_ID}: drafter $(basename "${HP_DFLASH_PATH}")"
        else
          warn "${HP_PROFILE_ID}: 缺少 drafter（halopoint models download ${HP_PROFILE_ID}）"
        fi
      fi
      exit "${rc}"
    ); then
      FAILS=$(( FAILS + 1 ))
    fi
  done

  if [[ -f "${HP_REPO}/models.lock" ]]; then
    if "${SCRIPT_DIR}/hp-models.sh" verify >/dev/null 2>&1; then
      ok "models.lock 驗證通過"
    else
      warn "models.lock 驗證未通過（halopoint models verify 看細節）"
    fi
  else
    warn "沒有 models.lock（尚未完成模型驗證）"
  fi
  echo

  echo "--- 執行環境 ---"
  for p in $(hp_profile_list_ids); do
    (
      hp_load_profile "${p}"
      if hp_port_listening "${PORT}"; then
        if [[ "$(hp_container_state)" == "running" ]] && curl -sf -m 1 -o /dev/null "${HP_READY_URL}"; then
          ok "${HP_PROFILE_ID}: :${PORT} 已在服務（ready）"
        elif curl -sf -m 1 -o /dev/null "${HP_READY_URL}"; then
          warn "${HP_PROFILE_ID}: :${PORT} 目前由其他 profile 服務中（同一時間只允許一條）"
        else
          warn "${HP_PROFILE_ID}: :${PORT} 被其他行程佔用"
        fi
      else
        ok "${HP_PROFILE_ID}: :${PORT} 空閒"
      fi
    )
  done

  if pgrep -x llama-server >/dev/null 2>&1; then
    warn "LM Studio 的 llama-server 正在執行（會共用 GTT；必要時先 unload 模型）"
  fi
  echo

  echo "--- LiteLLM 入口 ---"
  LITELLM_ENV_F="${STACK_ROOT}/config/litellm.env"
  if [[ -f "${STACK_ROOT}/halopoint-litellm/docker-compose.yml" ]]; then
    cs="$(docker inspect -f '{{.State.Status}}' halopoint-litellm 2>/dev/null || echo absent)"
    ps="$(docker inspect -f '{{.State.Status}}' halopoint-litellm-db 2>/dev/null || echo absent)"
    if [[ "${cs}" == "running" && "${ps}" == "running" ]]; then
      key="$(grep -E '^LITELLM_MASTER_KEY=' "${LITELLM_ENV_F}" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"')"
      code="$(curl -s -o /dev/null -m 4 -w '%{http_code}' -H "Authorization: Bearer ${key}" "http://${HOST_LAN_IP}:1235/health" || true)"
      if [[ "${code}" == "200" ]]; then
        ok "litellm 執行中，/health 200（UI: http://${HOST_LAN_IP}:1235/ui）"
        models="$(curl -s -m 4 -H "Authorization: Bearer ${key}" "http://${HOST_LAN_IP}:1235/v1/models" | python3 -c 'import json,sys;print(",".join(m["id"] for m in json.load(sys.stdin).get("data",[])))' 2>/dev/null || echo '?')"
        info "aliases: ${models}"
      else
        warn "litellm 執行中但 /health 回 ${code}"
      fi
    else
      warn "litellm=${cs} / postgres=${ps}（halopoint litellm start）"
    fi
  else
    info "尚未部署 LiteLLM（Phase 2）；Gufo 直連埠為 1934/1935"
  fi
  echo

  echo "--- 網路 / 存取 ---"
  info "對外入口: ${HOST_LAN_IP}:1235（LiteLLM，需 Bearer）；Gufo 只綁 127.0.0.1（1934/1935）"
  if [[ -r ~/.ssh/authorized_keys ]] && [[ -s ~/.ssh/authorized_keys ]]; then
    ok "SSH authorized_keys 已有 $(wc -l < ~/.ssh/authorized_keys) 把金鑰"
  else
    warn "SSH authorized_keys 是空的（遠端自動化需要金鑰）"
  fi
fi

echo
if (( FAILS > 0 )); then
  echo "結果: ${FAILS} 項 FAIL"
  exit 1
fi
echo "結果: 全部通過（WARN 請自行判斷）"

echo
echo "有問題請把上面輸出貼給 AI，並請它讀："
echo "  docs/AI_TROUBLESHOOTING.md   （分診與修復 runbook）"
echo "使用者只需要：halopoint service up / down / status"
