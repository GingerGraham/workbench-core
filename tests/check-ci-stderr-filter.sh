#!/usr/bin/env bash
# tests/check-ci-stderr-filter.sh — module CI's clean-shell check ignores
# bash's two job-control lines and core's own "need your decision" reminder
# (a module with preference layers leaves files waiting, D174), and nothing
# else.
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# shellcheck disable=SC2015
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=.github/scripts/module-ci/shell-checks-lib.sh
source "${REPO_ROOT}/.github/scripts/module-ci/shell-checks-lib.sh"

printf "%s\n" \
    "bash: cannot set terminal process group (1): Inappropriate ioctl for device" \
    "bash: no job control in this shell" \
    "[WARN]  workbench: 2 file(s) need your decision — run 'wb files status'" \
    "[WARN]  workbench: 1 file(s) need your decision — run 'wb files status'" > "${WORK}/noise"
[[ -z "$(_wb_ci_filtered_stderr "${WORK}/noise")" ]] \
    && ok "job-control lines and the pending-decision reminder are filtered out" \
    || fail "noise not filtered: $(_wb_ci_filtered_stderr "${WORK}/noise")"

printf "%s\n" \
    "[WARN]  workbench: 2 file(s) need your decision — run 'wb files status'" \
    "bash: pidof: command not found" > "${WORK}/real"
[[ "$(_wb_ci_filtered_stderr "${WORK}/real")" == "bash: pidof: command not found" ]] \
    && ok "anything else on stderr is still reported" \
    || fail "real error lost or noise kept: $(_wb_ci_filtered_stderr "${WORK}/real")"

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks failed."
exit 1
