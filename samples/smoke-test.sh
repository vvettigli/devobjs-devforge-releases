#!/usr/bin/env bash
set -euo pipefail

export LC_ALL="${LC_ALL:-C.UTF-8}"
export LANG="${LANG:-C.UTF-8}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

BIN_PATH=""
OFFLINE=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --bin)
      BIN_PATH="${2:-}"
      shift 2
      ;;
    --offline)
      OFFLINE=true
      shift
      ;;
    *)
      echo "Usage: $0 [--bin <path-to-native-binary>] [--offline]" >&2
      exit 2
      ;;
  esac
done

declare -a DFG_CMD
if [[ -z "${BIN_PATH}" ]]; then
  JAR_PATH="$(find devforge-dfg-cli/target -maxdepth 1 -name 'devforge-dfg-cli-*-all.jar' 2>/dev/null | head -n 1 || true)"
  if [[ -z "${JAR_PATH}" ]]; then
    echo "Uber-JAR not found in devforge-dfg-cli/target/. Run './mvnw -B package' first or pass --bin <binary>." >&2
    exit 1
  fi
  DFG_CMD=(java -jar "${JAR_PATH}")
  echo "Target: Uber-JAR (${JAR_PATH})"
else
  if [[ ! -x "${BIN_PATH}" ]]; then
    echo "Native binary not found or not executable: ${BIN_PATH}" >&2
    exit 1
  fi
  DFG_CMD=("${BIN_PATH}")
  echo "Target: Native binary (${BIN_PATH})"
fi

# 1. --version and --help
VER="$("${DFG_CMD[@]}" --version)"
[[ -n "${VER}" ]] || { echo "--version produced empty output" >&2; exit 1; }
echo "[OK] --version -> ${VER}"

HELP="$("${DFG_CMD[@]}" --help)"
grep -q "convert-to" <<<"${HELP}" && grep -q "render" <<<"${HELP}"
echo "[OK] --help"

# 2. convert-to file (YAML -> JSON with UTF-8)
CONV_YAML="$("${DFG_CMD[@]}" convert-to --to json samples/convert/sample.yaml)"
grep -q "Città è così" <<<"${CONV_YAML}"
echo "[OK] convert-to YAML -> JSON (UTF-8)"

# 3. convert-to properties with --infer-types
CONV_PROPS="$("${DFG_CMD[@]}" convert-to --to json --infer-types samples/convert/sample.properties)"
grep -q '"port" : 8080' <<<"${CONV_PROPS}"
grep -q '"enabled" : true' <<<"${CONV_PROPS}"
grep -q '"code" : "00123"' <<<"${CONV_PROPS}"
echo "[OK] convert-to properties --infer-types -> JSON"

# 4. convert-to pipe stdin (YAML -> TOML)
CONV_PIPE="$(cat samples/convert/sample.yaml | "${DFG_CMD[@]}" convert-to --from yaml --to toml -)"
grep -Eq "name = ['\"]devforge['\"]" <<<"${CONV_PIPE}"
echo "[OK] convert-to pipe stdin -> TOML"

# 5. render Pebble template with multi-data, include, --var override, and UTF-8
RENDERED="$("${DFG_CMD[@]}" render \
  --data samples/render/vars.yaml \
  --data samples/render/override.json \
  --var app.env=qa \
  samples/render/service.peb)"
grep -q "env=qa" <<<"${RENDERED}"
grep -q "owner=DevObjs" <<<"${RENDERED}"
grep -q "features=convert,render" <<<"${RENDERED}"
grep -q "Città è così" <<<"${RENDERED}"
echo "[OK] render Pebble (multi-data + include + --var + UTF-8)"

# 6. k8s generate from descriptive file + runtime --defaults override
K8S_OUT="$("${DFG_CMD[@]}" k8s generate \
  -f samples/k8s/app.yaml \
  --defaults samples/k8s/custom-defaults.yaml)"
grep -q "Deployment" <<<"${K8S_OUT}"
grep -q "platform-team" <<<"${K8S_OUT}"
grep -q "Exact" <<<"${K8S_OUT}"
echo "[OK] k8s generate (-f + --defaults)"

# 7. k8s validate (pipe generated multi-document YAML with --strict --offline)
K8S_VAL="$(printf '%s' "${K8S_OUT}" | "${DFG_CMD[@]}" k8s validate --strict --offline -)"
grep -q "4 total, 4 valid, 0 invalid, 0 skipped" <<<"${K8S_VAL}"
echo "[OK] k8s validate (--strict --offline -)"

K8S_VAL_JSON="$(printf '%s' "${K8S_OUT}" | "${DFG_CMD[@]}" k8s validate --strict --offline --output json -)"
grep -Eq '"valid"\s*:\s*4' <<<"${K8S_VAL_JSON}"
grep -Eq '"invalid"\s*:\s*0' <<<"${K8S_VAL_JSON}"
echo "[OK] k8s validate (--output json)"

# 7b. k8s stack (-f stack.yaml -> stdout + --output-dir)
STACK_OUT="$("${DFG_CMD[@]}" k8s stack -f samples/k8s/stack.yaml)"
grep -Eq "kind:\s*\"?Secret\"?" <<<"${STACK_OUT}"
grep -q "APP_MODE" <<<"${STACK_OUT}"
STACK_DIR="$(mktemp -d)"
"${DFG_CMD[@]}" k8s stack -f samples/k8s/stack.yaml --output-dir "${STACK_DIR}"
for sf in 01-configmap-web-config.yaml 02-secret-web-secret.yaml 03-deployment-web-app.yaml 04-service-web-svc.yaml 05-ingress-web-ingress.yaml; do
  [[ -f "${STACK_DIR}/${sf}" ]] || { echo "Expected stack output file missing: ${sf}" >&2; rm -rf "${STACK_DIR}"; exit 1; }
done
rm -rf "${STACK_DIR}"
echo "[OK] k8s stack (-f + --output-dir)"

# 8. Online schema download + local cache check (disabled with --offline)
if [[ "${OFFLINE}" == "true" ]]; then
  echo "[SKIP] k8s validate online schema download (--offline)"
else
  TEMP_CACHE="$(mktemp -d)"
  trap 'rm -rf "${TEMP_CACHE}"' EXIT
  K8S_ONLINE="$(printf 'apiVersion: v1\nkind: Namespace\nmetadata:\n  name: smoke-ns\n' | "${DFG_CMD[@]}" k8s validate --strict --cache-dir "${TEMP_CACHE}" -)"
  grep -q "1 total, 1 valid, 0 invalid, 0 skipped" <<<"${K8S_ONLINE}"
  CACHED_SCHEMA="${TEMP_CACHE}/v1.31.0-standalone-strict/namespace-v1.json"
  [[ -f "${CACHED_SCHEMA}" ]] || { echo "Expected downloaded schema to be cached at: ${CACHED_SCHEMA}" >&2; exit 1; }
  echo "[OK] k8s validate online schema download + cache (namespace-v1.json)"
fi

# 9. secret, encode/decode, and cert create (X.509 PEM + PKCS#12)
SEC_OUT="$("${DFG_CMD[@]}" secret --type hex --length 16 --output json)"
grep -Eq '"type"\s*:\s*"hex"' <<<"${SEC_OUT}"
grep -Eq '"value"\s*:\s*"[0-9a-f]{32}"' <<<"${SEC_OUT}"
echo "[OK] secret (--type hex --length 16 --output json)"

ENC_OUT="$(printf 'Città è così' | "${DFG_CMD[@]}" encode --codec base64url --no-padding -)"
DEC_OUT="$(printf '%s' "${ENC_OUT}" | "${DFG_CMD[@]}" decode --codec base64url -)"
[[ "${DEC_OUT}" == "Città è così" ]] || { echo "Unexpected encode/decode round-trip: ${DEC_OUT}" >&2; exit 1; }
echo "[OK] encode/decode (--codec base64url UTF-8 round-trip)"

TEMP_CERT_DIR="$(mktemp -d)"
"${DFG_CMD[@]}" cert create \
  --cn localhost \
  --san DNS:localhost \
  --san IP:127.0.0.1 \
  --pkcs12 \
  --p12-password changeit \
  --out-dir "${TEMP_CERT_DIR}" >/dev/null
for f in tls.key tls.pub tls.crt tls.p12; do
  [[ -f "${TEMP_CERT_DIR}/${f}" ]] || { echo "Expected generated cert file missing: ${f}" >&2; rm -rf "${TEMP_CERT_DIR}"; exit 1; }
done
rm -rf "${TEMP_CERT_DIR}"
echo "[OK] cert create (PEM + PKCS#12)"

# 9b. Unified --options-file and @<path> argument file
TEMP_OPTS_DIR="$(mktemp -d)"
TEMP_OPTS_FILE="${TEMP_OPTS_DIR}/options.yaml"
TEMP_ARGS_FILE="$(mktemp)"
printf 'type: hex\nlength: 8\noutput: json\n' > "${TEMP_OPTS_FILE}"
SEC_OPTS="$("${DFG_CMD[@]}" secret --options-file "${TEMP_OPTS_FILE}")"
grep -Eq '"value"\s*:\s*"[0-9a-f]{16}"' <<<"${SEC_OPTS}"
echo "[OK] secret (--options-file)"

printf -- '--type\nhex\n--length\n8\n--output\njson\n' > "${TEMP_ARGS_FILE}"
SEC_AT="$("${DFG_CMD[@]}" secret "@${TEMP_ARGS_FILE}")"
grep -Eq '"value"\s*:\s*"[0-9a-f]{16}"' <<<"${SEC_AT}"
rm -rf "${TEMP_OPTS_DIR}" "${TEMP_ARGS_FILE}"
echo "[OK] secret (@args file)"

# 9c. semantic diff (equivalent -> exit 0, diff -> JSON)
DIFF_EQ="$("${DFG_CMD[@]}" diff samples/convert/sample.yaml samples/convert/sample.yaml)"
[[ -z "${DIFF_EQ}" ]] || { echo "Expected empty diff for identical files" >&2; exit 1; }
DIFF_TMP_DIR="$(mktemp -d)"
printf '{"name":"devforge-changed","port":"8080"}\n' > "${DIFF_TMP_DIR}/changed.json"
DIFF_JSON="$("${DFG_CMD[@]}" diff --output json --no-fail-on-diff samples/convert/sample.yaml "${DIFF_TMP_DIR}/changed.json")"
grep -Eq '"hasChanges"\s*:\s*true' <<<"${DIFF_JSON}"
rm -rf "${DIFF_TMP_DIR}"
echo "[OK] diff (semantic + --output json)"

# 10. Negative checks: unsupported engine (exit != 0), invalid k8s manifest (exit 1), malformed decode (exit 1)
set +e
echo "hello" | "${DFG_CMD[@]}" render --engine unknown - >/dev/null 2>&1
BAD_EXIT=$?
printf 'apiVersion: apps/v1\nkind: Deployment\nmetadata:\n  name: bad\nspec:\n  replicas: "two"\n' | "${DFG_CMD[@]}" k8s validate --strict --offline - >/dev/null 2>&1
BAD_K8S_EXIT=$?
"${DFG_CMD[@]}" decode --codec hex not-hex >/dev/null 2>&1
BAD_DEC_EXIT=$?
set -e
[[ ${BAD_EXIT} -ne 0 ]] || { echo "Expected non-zero exit code for unsupported engine" >&2; exit 1; }
echo "[OK] negative check (--engine unknown -> exit ${BAD_EXIT})"
[[ ${BAD_K8S_EXIT} -eq 1 ]] || { echo "Expected exit code 1 for invalid k8s manifest, got ${BAD_K8S_EXIT}" >&2; exit 1; }
echo "[OK] negative check (k8s validate invalid -> exit ${BAD_K8S_EXIT})"
[[ ${BAD_DEC_EXIT} -eq 1 ]] || { echo "Expected exit code 1 for malformed decode, got ${BAD_DEC_EXIT}" >&2; exit 1; }
echo "[OK] negative check (decode malformed hex -> exit ${BAD_DEC_EXIT})"

echo ""
echo "All smoke tests passed!"
