#!/usr/bin/env bash
set -euo pipefail

export LC_ALL="${LC_ALL:-C.UTF-8}"
export LANG="${LANG:-C.UTF-8}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

BIN_PATH=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --bin)
      BIN_PATH="${2:-}"
      shift 2
      ;;
    *)
      echo "Usage: $0 [--bin <path-to-native-binary>]" >&2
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

# 6. Negative check: unsupported engine exits non-zero
set +e
echo "hello" | "${DFG_CMD[@]}" render --engine unknown - >/dev/null 2>&1
BAD_EXIT=$?
set -e
[[ ${BAD_EXIT} -ne 0 ]] || { echo "Expected non-zero exit code for unsupported engine" >&2; exit 1; }
echo "[OK] negative check (--engine unknown -> exit ${BAD_EXIT})"

echo ""
echo "All smoke tests passed!"
