#!/usr/bin/env bash
# tests/check-no-local-in-loop.sh — docs/decisions-log.md D157 guard.
#
# zsh's `local` (an alias for `typeset`) PRINTS "name=value" to stdout when
# it is given a name that is already local in the current function and no
# value to assign. Inside a loop body that is every iteration after the
# first. Bash prints nothing, so the bug is invisible in bash and in any
# test that only runs bash.
#
# When the function's stdout is captured (a "$(...)" or a `while read`
# over its output), the printed lines become data: gpg-push-github offered
# 13 "keys" for 4 real ones, the extra 9 being `exp_formatted=...`,
# `first_uid='...'` and `label='...'` from the previous iteration.
#
# Rule: in a function, declare loop-body variables ONCE, before the loop,
# and only assign inside it. `local x="..."` with a value is silent in zsh
# and is allowed anywhere; a bare `local x` inside a loop is not.
# Re-declaring does not reset the value in either shell, so moving the
# declaration above the loop never changes behaviour.
#
# This guard fails on a `local` / `typeset` / `declare` statement inside a
# `for` / `while` / `until` body that names a variable without a value.
# `declare -f` / `-F` / `-p` (lookups, not declarations) are ignored. To
# allow a line on purpose, end it with:   # wb-allow-local
#
# Heuristic, not a parser: it tracks loop depth by `do` / `done` and splits
# statements on `;`. It does not look inside heredoc bodies specially, and
# in `local a b=1 c` it stops at the first assignment (c is not checked).
#
# Bash 3.2 compatible: plain grep -E and POSIX awk, nothing beyond that.
set -uo pipefail

SCRIPT_DIR="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$(builtin cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

# Directories and files to scan. Override with CHECK_NO_LOCAL_PATHS (space
# separated, relative to the repo root). Same set as check-no-bare-cd.sh.
SCAN_PATHS="${CHECK_NO_LOCAL_PATHS:-bin lib bootstrap.sh shell hooks}"

# The scanner. Prints "file:line: name name ..." for each offending
# statement. Kept in a variable so the self-test below runs the same code.
# shellcheck disable=SC2016  # awk program: the single quotes are deliberate
SCANNER_AWK='
function fn_start(l) {
    return l ~ /^[[:space:]]*(function[[:space:]]+)?[A-Za-z0-9_:.-]+[[:space:]]*\(\)[[:space:]]*\{?[[:space:]]*$/
}
FNR == 1 { depth = 0; pending = 0 }
{
    raw = $0
    if (raw ~ /# wb-allow-local/) allowed = 1; else allowed = 0
    line = raw
    sub(/^[[:space:]]*#.*/, "", line)
    sub(/[[:space:]]#.*/, "", line)
    if (fn_start(line)) { depth = 0; pending = 0 }

    opener = (line ~ /(^|[;[:space:]|&])(for|while|until)[[:space:]]/)
    has_do = (line ~ /(^|;|[[:space:]])do([[:space:]]|$)/)
    if (opener && has_do) depth++
    else if (opener) pending = 1
    else if (pending && has_do) { depth++; pending = 0 }

    if (depth > 0 && !allowed) {
        n = split(line, stmts, /;/)
        for (s = 1; s <= n; s++) {
            st = stmts[s]
            sub(/^[[:space:]]*(do|then|else|\{)[[:space:]]+/, "", st)
            if (st !~ /^[[:space:]]*(local|typeset|declare)([[:space:]]|$)/) continue
            if (st ~ /^[[:space:]]*(declare|typeset)[[:space:]]+-[A-Za-z]*[fFp]/) continue
            m = split(st, w, /[[:space:]]+/)
            bad = ""
            for (i = 1; i <= m; i++) {
                if (w[i] == "" || w[i] ~ /^(local|typeset|declare)$/ || w[i] ~ /^-/) continue
                if (w[i] ~ /=/) break
                if (w[i] ~ /^[A-Za-z_][A-Za-z0-9_]*$/) bad = bad " " w[i]
            }
            if (bad != "") printf "%s:%d:%s\n", FILENAME, FNR, bad
        }
    }

    if (depth > 0 && line ~ /(^|[;[:space:]])done([[:space:];<|>)&]|$)/) depth--
}
'

# local_hits — scan SCAN_PATHS under REPO_ROOT.
local_hits() {
    local path file
    for path in ${SCAN_PATHS}; do
        [[ -e "${REPO_ROOT}/${path}" ]] || continue
        ( builtin cd -- "${REPO_ROOT}" && \
            grep -rlE '(^|[;[:space:]])(local|typeset|declare)([[:space:]]|$)' "${path}" 2>/dev/null ) \
        | while IFS= read -r file; do
            ( builtin cd -- "${REPO_ROOT}" && awk "${SCANNER_AWK}" "${file}" )
        done
    done
}

hits="$(local_hits)"
if [[ -z "${hits}" ]]; then
    ok "no bare local/typeset/declare inside a loop body"
else
    fail "bare declaration inside a loop; declare it once before the loop (or end the line with '# wb-allow-local'):"
    printf '%s\n' "${hits}"
fi

# ── The guard has to see what it claims to see. ─────────────────────────────
SELF_DIR="$(mktemp -d "${TMPDIR:-/tmp}/wb-no-local-in-loop.XXXXXX")"
trap 'rm -rf "${SELF_DIR}"' EXIT
mkdir -p "${SELF_DIR}/lib"
cat > "${SELF_DIR}/lib/sample.sh" <<'SAMPLE_EOF'
flagged() {
    local i
    for i in 1 2; do
        local a                       # flagged: a
        local b c                     # flagged: b c (one hit)
        local d="set"                 # fine: has a value
    done
    while read -r line
    do
        local e; e="x"                # flagged: e
        declare -f flagged >/dev/null # fine: lookup
    done < /dev/null
    for i in 1; do local f; done      # flagged: f
    case "${1:-}" in x) local g ;; esac   # fine: not in a loop
}
allowed() {
    while :; do
        local h  # wb-allow-local
        break
    done
}
outside() {
    local j
    # while this comment mentions a loop, do nothing
    local k
}
SAMPLE_EOF
REPO_ROOT="${SELF_DIR}" SCAN_PATHS="lib"
self_hits="$(local_hits | wc -l | tr -d ' ')"
if [[ "${self_hits}" -eq 4 ]]; then
    ok "self-test: the scanner flags bare declarations in loops, and accepts values, lookups, comments, non-loop code and the escape hatch"
else
    fail "self-test: expected 4 hits in the sample, got ${self_hits}:"
    local_hits
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
