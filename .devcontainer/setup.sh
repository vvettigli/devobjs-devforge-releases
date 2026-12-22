#!/usr/bin/env bash
set -euo pipefail

REPO="vvettigli/devobjs-devforge-releases"
API_URL="https://api.github.com/repos/${REPO}/releases/latest"
INSTALL_PATH="/usr/local/bin/dfg"

warn_and_exit() {
  echo "[WARN] $1" >&2
  echo "[WARN] Continuing without blocking Codespace startup." >&2
  exit 0
}

if ! command -v curl >/dev/null 2>&1; then
  warn_and_exit "curl is not available in this container."
fi

RELEASE_JSON="$(curl -fsSL -H 'Accept: application/vnd.github+json' "${API_URL}" 2>/dev/null)" || \
  warn_and_exit "Unable to reach ${API_URL} or no release published yet on ${REPO}."

BIN_URL="$(printf '%s' "${RELEASE_JSON}" | grep -oE 'https://[^"]+dfg-[^/"]*-linux-amd64"' | tr -d '"' | head -n 1 || true)"
SHA_URL="$(printf '%s' "${RELEASE_JSON}" | grep -oE 'https://[^"]+dfg-[^/"]*-linux-amd64\.sha256"' | tr -d '"' | head -n 1 || true)"

if [ -z "${BIN_URL}" ] || [ -z "${SHA_URL}" ]; then
  warn_and_exit "Assets dfg-*-linux-amd64 or .sha256 not found in latest release of ${REPO}."
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

BIN_NAME="$(basename "${BIN_URL}")"
SHA_NAME="$(basename "${SHA_URL}")"

curl -fsSL "${BIN_URL}" -o "${TMP_DIR}/${BIN_NAME}" || warn_and_exit "Failed to download ${BIN_NAME}."
curl -fsSL "${SHA_URL}" -o "${TMP_DIR}/${SHA_NAME}" || warn_and_exit "Failed to download ${SHA_NAME}."

(
  cd "${TMP_DIR}"
  sha256sum -c "${SHA_NAME}"
) || warn_and_exit "SHA-256 checksum verification failed for ${BIN_NAME}."

sudo install -m 0755 "${TMP_DIR}/${BIN_NAME}" "${INSTALL_PATH}" || warn_and_exit "Failed to install ${INSTALL_PATH}."
echo "[OK] Installed ${BIN_NAME} to ${INSTALL_PATH}"
