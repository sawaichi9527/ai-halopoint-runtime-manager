#!/usr/bin/env bash
# =====================================================================
# install-cli.sh — 讓 halopoint 在任何情境都能用（每台機器跑一次）
#
#   ./scripts/install-cli.sh
#
# 做三件事：
#   1. ~/bin/halopoint → repo/bin/halopoint（與 gb10 慣例一致）
#   2. ~/.bashrc 補上 ~/bin 的 PATH（互動 shell）
#   3. 若可寫或有 sudo，建立 /usr/local/bin/halopoint
#      （非互動 SSH、cron、systemd、任意 cwd 都能直接找到）
#
# 可重複執行；已存在的正確 symlink 不會被改動。
# =====================================================================
set -Eeuo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${REPO}/bin/halopoint"
[[ -x "${CLI}" ]] || { echo "ERROR: 找不到 ${CLI}" >&2; exit 1; }

echo "repo: ${REPO}"

# --- 1. ~/bin -------------------------------------------------------
mkdir -p "${HOME}/bin"
if [[ -L "${HOME}/bin/halopoint" && "$(readlink -f "${HOME}/bin/halopoint")" == "${CLI}" ]]; then
  echo "[ok]   ~/bin/halopoint 已存在"
else
  ln -sfn "${CLI}" "${HOME}/bin/halopoint"
  echo "[add]  ~/bin/halopoint -> ${CLI}"
fi

# --- 2. ~/.bashrc PATH ----------------------------------------------
BASHRC="${HOME}/.bashrc"
if grep -q '>>> halopoint PATH >>>' "${BASHRC}" 2>/dev/null; then
  echo "[ok]   ~/.bashrc 已有 PATH 區塊"
else
  {
    echo ""
    echo "# >>> halopoint PATH >>>"
    echo 'case ":$PATH:" in *":$HOME/bin:"*) ;; *) [ -d "$HOME/bin" ] && PATH="$HOME/bin:$PATH" ;; esac'
    echo "# <<< halopoint PATH <<<"
  } >> "${BASHRC}"
  echo "[add]  ~/.bashrc PATH 區塊"
fi

# --- 3. /usr/local/bin ----------------------------------------------
LINK=/usr/local/bin/halopoint
if [[ -L "${LINK}" && "$(readlink -f "${LINK}")" == "${CLI}" ]]; then
  echo "[ok]   ${LINK} 已存在"
elif [[ -w /usr/local/bin ]]; then
  ln -sfn "${CLI}" "${LINK}"
  echo "[add]  ${LINK} -> ${CLI}"
else
  echo "[todo] ${LINK} 需要 sudo："
  echo "       sudo ln -sfn ${CLI} ${LINK}"
fi

echo
echo "--- 驗證（乾淨環境）---"
env -i HOME="${HOME}" PATH=/usr/local/bin:/usr/bin:/bin "${CLI}" version || true
echo
echo "--- 驗證（任意目錄、登入 shell）---"
( cd / && bash -lc 'command -v halopoint && halopoint where' ) || true
