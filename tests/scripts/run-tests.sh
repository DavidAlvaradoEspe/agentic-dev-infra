#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

printf 'Checking Bash syntax across all scripts...\n'
while IFS= read -r script; do
  bash -n "$script"
done < <(find "${REPO_ROOT}/modules" "${REPO_ROOT}/scripts" "${REPO_ROOT}/tests/scripts" -type f \( -name '*.sh' -o -name 'agentic-ctl' -o -name 'agentic-home' \) | sort)
printf 'Syntax checks passed.\n\n'

rc=0
for suite in "${SCRIPT_DIR}"/test_*.sh; do
  [[ "$(basename "$suite")" == "test_helpers.sh" ]] && continue
  if ! bash "$suite"; then
    rc=1
  fi
  printf '\n'
done

exit "$rc"
