#!/usr/bin/env bash
# =====================================================================
# hp-litellm.sh — LiteLLM 入口層（Phase 2）
#
#   halopoint litellm render     只重建 compose / config
#   halopoint litellm start      起 postgres + litellm
#   halopoint litellm stop       停（保留 pgdata）
#   halopoint litellm restart
#   halopoint litellm status     容器、/health、各後端狀態
#   halopoint litellm logs       follow
#   halopoint litellm test [alias]   發一發，看實際回應與延遲
#
# 金鑰：~/docker-stacks/config/litellm.env（600，不進 git）
# =====================================================================
set -Eeuo pipefail

SELF="$(readlink -f -- "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "${SELF}")" && pwd)"
# shellcheck source=hp-common.sh
source "${SCRIPT_DIR}/hp-common.sh"

hp_load_host_env

LITELLM_DIR="${STACK_ROOT}/halopoint-litellm"
LITELLM_ENV="${STACK_ROOT}/config/litellm.env"
LITELLM_IMAGE="${HP_LITELLM_IMAGE:-docker.litellm.ai/berriai/litellm@sha256:fa0193a7d76e0c23df25d7dc1012724a18e833267242572001a7b470f4e1c982}"
LITELLM_PORT="${HP_LITELLM_PORT:-1235}"
LITELLM_CONTAINER="halopoint-litellm"
PG_CONTAINER="halopoint-litellm-db"
LITELLM_URL="http://${HOST_LAN_IP}:${LITELLM_PORT}"

compose() { docker compose --env-file "${LITELLM_ENV}" -p halopoint-litellm -f "${LITELLM_DIR}/docker-compose.yml" "$@"; }

require_env() {
  [[ -r "${LITELLM_ENV}" ]] || hp_die "找不到 ${LITELLM_ENV}
  mkdir -p \"$(dirname "${LITELLM_ENV}")\"
  cp ${HP_REPO}/config/litellm.env.example ${LITELLM_ENV}
  chmod 600 ${LITELLM_ENV}
  # 填好 LITELLM_MASTER_KEY / LITELLM_SALT_KEY / POSTGRES_PASSWORD / AEON_API_KEY"
  # shellcheck disable=SC1090
  set -a; source "${LITELLM_ENV}"; set +a
  : "${LITELLM_MASTER_KEY:?litellm.env 缺少 LITELLM_MASTER_KEY}"
  : "${LITELLM_SALT_KEY:?litellm.env 缺少 LITELLM_SALT_KEY}"
  : "${POSTGRES_PASSWORD:?litellm.env 缺少 POSTGRES_PASSWORD}"
}

profile_field() {
  # profile_field <id> <VAR>：讀 repo profile，再套用主機覆寫
  (
    set +u
    # shellcheck disable=SC1090
    source "${HP_REPO}/runtimes.d/$1.conf"
    ov="${STACK_ROOT}/config/runtimes.d/$1.conf"
    # shellcheck disable=SC1090
    [[ -f "${ov}" ]] && source "${ov}"
    printf '%s' "${!2:-}"
  )
}

fallback_block() {
  # 產生 litellm_settings 的 fallback 段落。
  # LITELLM_FALLBACKS 留空 = 嚴格模式（超額 429）；"aeon,bbu" = 依序 fallback。
  local chain="${LITELLM_FALLBACKS:-}" list
  if [[ -z "${chain}" ]]; then
    cat <<'YAML'
  fallbacks: []
  context_window_fallbacks: []
  num_retries: 0                     # 超額/失敗直接浮現，不默默重試
YAML
    return 0
  fi
  list="$(printf '%s' "${chain}" | sed 's/,/, /g')"
  cat <<YAML
  fallbacks:
    - gufo-35b: [${list}]
    - gufo-27b: [${list}]
  context_window_fallbacks:
    - gufo-27b: [${chain%%,*}]
  num_retries: 1
YAML
}

render() {
  require_env
  mkdir -p "${LITELLM_DIR}"
  chmod 700 "${LITELLM_DIR}"

  local g35ctx g35max g27ctx g27max g35par
  g35ctx="$(profile_field gufo-35b CONTEXT)"; g35max="$(profile_field gufo-35b MAX_TOKENS)"
  g27ctx="$(profile_field gufo-27b CONTEXT)"; g27max="$(profile_field gufo-27b MAX_TOKENS)"
  g35par="$(profile_field gufo-35b SESSIONS)"
  : "${g35ctx:=262144}" "${g35max:=65536}" "${g27ctx:=262144}" "${g27max:=65536}" "${g35par:=4}"

  sed -e "s/@GUFO35_CTX@/${g35ctx}/" -e "s/@GUFO35_MAXTOK@/${g35max}/" \
      -e "s/@GUFO35_PARALLEL@/${g35par}/" \
      -e "s/@GUFO27_CTX@/${g27ctx}/" -e "s/@GUFO27_MAXTOK@/${g27max}/" \
    "${HP_REPO}/stacks/litellm/config.yaml.tmpl" \
    | FALLBACK_BLOCK="$(fallback_block)" awk '
        { if ($0 == "@FALLBACKS_BLOCK@") {
            n = split(ENVIRON["FALLBACK_BLOCK"], L, "\n")
            for (i = 1; i <= n; i++) print L[i]
          } else print }' > "${LITELLM_DIR}/config.yaml"
  chmod 644 "${LITELLM_DIR}/config.yaml"   # 容器以非 root 執行；此檔只含 model_list，無金鑰

  cat > "${LITELLM_DIR}/docker-compose.yml" <<YAML
# 由 halopoint 產生 — 請改 ${HP_REPO}/scripts/hp-litellm.sh
services:
  postgres:
    image: postgres:16
    container_name: ${PG_CONTAINER}
    network_mode: host
    command: ["-c", "listen_addresses=127.0.0.1", "-p", "5433"]
    environment:
      POSTGRES_USER: litellm
      POSTGRES_PASSWORD: \${POSTGRES_PASSWORD}
      POSTGRES_DB: litellm
    volumes:
      - pgdata:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -p 5433 -U litellm"]
      interval: 5s
      timeout: 3s
      retries: 20
    restart: "no"
    logging:
      driver: json-file
      options: { max-size: "20m", max-file: "3" }

  litellm:
    image: ${LITELLM_IMAGE}
    container_name: ${LITELLM_CONTAINER}
    network_mode: host
    depends_on:
      postgres:
        condition: service_healthy
    command:
      - "--config"
      - "/app/config.yaml"
      - "--host"
      - "${HOST_LAN_IP}"
      - "--port"
      - "${LITELLM_PORT}"
    environment:
      DATABASE_URL: "postgresql://litellm:\${POSTGRES_PASSWORD}@127.0.0.1:5433/litellm"
      LITELLM_MASTER_KEY: \${LITELLM_MASTER_KEY}
      LITELLM_SALT_KEY: \${LITELLM_SALT_KEY}
      AEON_API_KEY: \${AEON_API_KEY}
      BBU_API_KEY: \${BBU_API_KEY}
    volumes:
      - ./config.yaml:/app/config.yaml:ro
    restart: "no"
    logging:
      driver: json-file
      options: { max-size: "50m", max-file: "3" }

volumes:
  pgdata: {}
YAML

  chmod 600 "${LITELLM_DIR}/docker-compose.yml"
  hp_info "rendered: ${LITELLM_DIR}/{docker-compose.yml,config.yaml}"
  hp_info "config.yaml 是 644（只含 model_list，無金鑰；金鑰來源是 ${LITELLM_ENV}）"
}

cmd="${1:-status}"
shift || true

case "${cmd}" in
  render) render ;;
  start)
    render
    hp_compose_ok() { docker compose version >/dev/null 2>&1; }
    hp_compose_ok || hp_die "docker compose 不可用"
    compose up -d
    hp_info "waiting for ${LITELLM_URL}/health …"
    for _ in $(seq 1 60); do
      code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer ${LITELLM_MASTER_KEY}" "${LITELLM_URL}/health" || true)
      [[ "${code}" == "200" ]] && break
      sleep 2
    done
    [[ "${code}" == "200" ]] || { docker logs --tail 40 "${LITELLM_CONTAINER}" >&2 || true; hp_die "LiteLLM 未就緒（HTTP ${code}）"; }

    # /health 由背景檢查填滿；等它至少列出一個後端，狀態才有意義
    hp_info "等待健康檢查填滿（最多 90s）…"
    for _ in $(seq 1 30); do
      n="$(curl -s -H "Authorization: Bearer ${LITELLM_MASTER_KEY}" "${LITELLM_URL}/health" \
           | python3 -c 'import json,sys;d=json.load(sys.stdin);print(len(d.get("healthy_endpoints",[]))+len(d.get("unhealthy_endpoints",[])))' 2>/dev/null || echo 0)"
      [[ "${n:-0}" -gt 0 ]] && break
      sleep 3
    done
    hp_info "READY  ${LITELLM_URL}/v1   UI: ${LITELLM_URL}/ui"
    ;;
  stop) compose down ;;
  restart) compose down; "${SELF}" start ;;
  status)
    require_env
    echo "litellm : $(docker inspect -f '{{.State.Status}}' "${LITELLM_CONTAINER}" 2>/dev/null || echo absent)  ${LITELLM_IMAGE}"
    echo "postgres: $(docker inspect -f '{{.State.Status}}' "${PG_CONTAINER}" 2>/dev/null || echo absent)"
    echo "url     : ${LITELLM_URL}/v1   ui: ${LITELLM_URL}/ui"
    echo "--- /health ---"
    curl -s -H "Authorization: Bearer ${LITELLM_MASTER_KEY}" "${LITELLM_URL}/health" \
      | python3 -c 'import json,sys
d=json.load(sys.stdin)
print("healthy:", [e.get("model") for e in d.get("healthy_endpoints",[])])
print("unhealthy:", [e.get("model") for e in d.get("unhealthy_endpoints",[])])' 2>/dev/null || echo "(health 查詢失敗)"
    echo "--- 後端直連 ---"
    for u in 127.0.0.1:1934 127.0.0.1:1935; do
      printf '%-16s /ready=%s\n' "${u}" "$(curl -s -o /dev/null -w '%{http_code}' "http://${u}/ready" || echo err)"
    done
    printf '%-22s http=%s\n' "192.168.23.215:1234" "$(curl -s -o /dev/null -m 3 -w '%{http_code}' -H "Authorization: Bearer ${AEON_API_KEY:-}" "http://192.168.23.215:1234/v1/models" || echo timeout)"
    printf '%-22s http=%s\n' "192.168.23.161:1234" "$(curl -s -o /dev/null -m 3 -w '%{http_code}' "http://192.168.23.161:1234/v1/models" || echo timeout)"
    ;;
  logs) docker logs -f --tail 100 "${LITELLM_CONTAINER}" ;;
  test)
    require_env
    alias="${1:-gufo-35b}"
    python3 - "${LITELLM_URL}" "${LITELLM_MASTER_KEY}" "${alias}" <<'PY'
import json, os, sys, time, urllib.error, urllib.request
base, key, alias = sys.argv[1], sys.argv[2], sys.argv[3]
body = json.dumps({
    "model": alias,
    "messages": [{"role": "user", "content": "Reply with the single word: ok"}],
    "max_tokens": 16, "temperature": 0, "stream": False,
    "chat_template_kwargs": {"enable_thinking": False},
}).encode()

def call(auth):
    req = urllib.request.Request(base + "/v1/chat/completions", data=body,
                                 headers={"Content-Type": "application/json", **auth})
    t0 = time.time()
    try:
        with urllib.request.urlopen(req, timeout=900) as r:
            d = json.load(r)
        return time.time() - t0, d
    except urllib.error.HTTPError as e:
        return time.time() - t0, {"error": e.code, "body": e.read().decode()[:200]}

t, d = call({"Authorization": "Bearer wrong-key"})
print(f"wrong key  : {t:5.2f}s -> {d.get('error','?')} (預期 401)")
t, d = call({"Authorization": f"Bearer {key}"})
if "error" in d:
    print(f"right key  : {t:5.2f}s -> ERROR {d['error']} {d.get('body','')}")
    sys.exit(1)
print(f"right key  : {t:5.2f}s -> model={d.get('model')} "
      f"out={d['usage'].get('completion_tokens')} tok")
print(f"content    : {d['choices'][0]['message']['content'][:60]!r}")
PY
    ;;
  *)
    hp_warn "未知子指令: ${cmd}"
    echo "用法: halopoint litellm render|start|stop|restart|status|logs|test" >&2
    exit 2
    ;;
esac
