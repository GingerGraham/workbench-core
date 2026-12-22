#!/usr/bin/env bash
# tests/check-zsh-special-locals.sh — D184 guard.
#
# In zsh, a function's local variable keeps the special meaning of a
# parameter with the same name. 'local path' is tied to PATH: assigning a
# repository path to it empties PATH for the rest of the function, so 'tr'
# and every other command after it are "not found". Bash has no such names,
# so the bug is invisible in bash and in any test that only runs bash.
# v2.45.0 shipped one in workbench_canonical_repo, which the loader calls in
# the user's own shell when a policy file exists: under zsh every module's
# repository came out empty, and an allow list refused them all.
#
# This guard fails on a local / typeset / declare in a file that is sourced
# into the user's shell and so may run under zsh, naming one of zsh's special
# parameters. To allow a line on purpose, end it with:   # wb-allow-zsh-special
#
# Bash 3.2 compatible: plain grep -E, nothing beyond that.
#
# SC2016: the probe lines contain '$1' on purpose; they are text to match, not code.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

# Special in zsh whatever modules are loaded, and easy to pick as a name.
NAMES='path|PATH|status|pipestatus|argv|fpath|cdpath|manpath|module_path|mailpath|psvar'
# A declaration naming one of them, alone or among others, with or without a value.
PATTERN="^[[:space:]]*(local|typeset|declare)([[:space:]]+-[A-Za-z]+)*([[:space:]]+[A-Za-z_][A-Za-z0-9_]*(=[^[:space:]]*)?)*[[:space:]]+(${NAMES})(=|[[:space:]]|$)"

# Files lib/loader.sh sources into the user's shell, and everything they define.
shell_files() {
    printf '%s\n' "${REPO_ROOT}/lib/loader.sh" "${REPO_ROOT}/lib/loader-select.sh" \
        "${REPO_ROOT}/lib/sync/state.sh" "${REPO_ROOT}/lib/modules/origin.sh" "${REPO_ROOT}/lib/modules/policy.sh"
    find "${REPO_ROOT}/lib/core" -name '*.sh' | sort
}

hits=""
while IFS= read -r f; do
    [[ -f "${f}" ]] || continue
    found="$(grep -nE "${PATTERN}" "${f}" | grep -v 'wb-allow-zsh-special' || true)"
    [[ -n "${found}" ]] && hits="${hits}${f#"${REPO_ROOT}"/}:${found}"$'\n'
done < <(shell_files)
if [[ -z "${hits}" ]]; then
    ok "no zsh special parameter is declared local in code the shell loads"
else
    fail "zsh special parameters declared local in code the shell loads — rename them:"
    printf '%s' "${hits}"
fi

# Self-test: the pattern catches what it should and nothing else.
probe() {   # <expected: hit|miss> <line>
    local got="miss"
    grep -qE "${PATTERN}" <<< "$2" && got="hit"
    if [[ "${got}" == "$1" ]]; then ok "self-test: ${1}: $2"; else fail "self-test: expected ${1}: $2"; fi
}
probe hit  '    local url="$1" rest authority path host'
probe hit  '    local path="$1" version="$2" entry'
probe hit  '    local -a argv more'
probe hit  '    typeset status'
probe miss '    local repo_path host'
probe miss '    local file_path="$1"'
probe miss '    local noun="aliases were" shown'
probe miss '    path="${HOME}/x"   # not a declaration'

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
