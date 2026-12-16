#!/usr/bin/env bash
# tests/check-no-echo-pipe-grep-q.sh — docs/decisions-log.md D159 guard.
#
# `grep -q` exits at the first match. In `echo "${OUT}" | grep -q pattern`
# the producer can still be writing when that happens, and its write then
# fails with EPIPE ("echo: write error: Broken pipe"). Under `set -o pipefail`
# the pipeline's status is the producer's, so a pattern that WAS found is
# reported as not found. It depends on timing, so it passes on most runs and
# fails on a slow or busy runner: macOS CI failed `wb version` check [2]
# ("missing entries for: lib/core/prereqs.sh") that way while the line was
# present.
#
# Rule: do not feed `grep -q` from `echo` or `printf` through a pipe. Give it
# the text directly:
#     grep -q -- "pattern" <<< "${OUT}"
# (here-strings are Bash 3.2 safe), or test it with `case`, or capture the
# middle stage of a longer pipeline in a variable first. The same applies
# to the other early-exit readers; this guard covers `grep -q`, `-Eq`, `-qi`,
# `--quiet` and `--silent`, with `egrep` and `fgrep`.
#
# This guard fails on a pipeline in which an `echo` or `printf` stage feeds
# (directly or through more stages) a `grep` carrying `-q`. To allow a line
# on purpose, end it with:   # wb-allow-echo-grep
#
# Heuristic, not a parser: it works line by line, blanks out quoted strings
# so a `|` or `;` inside one is not read as shell syntax, and treats `||`
# and `&&` as statement breaks. A pipeline spread over several lines, or
# nested inside a double-quoted "$( ... )", is not seen. Heredoc bodies are
# scanned like any other line.
#
# Bash 3.2 compatible: plain grep -E and POSIX awk, nothing beyond that.
set -uo pipefail

SCRIPT_DIR="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$(builtin cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd)"
SELF_NAME="$(basename -- "${BASH_SOURCE[0]}")"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

# Directories and files to scan. Override with CHECK_NO_ECHO_GREP_PATHS
# (space separated, relative to the repo root). This guard's own sample
# text (below) would match, so the scan skips this file by name.
# `.github/scripts` is here because module CI runs those scripts under
# pipefail in every module repo. `bin`, `lib` and `bootstrap.sh` are here
# because bin/wb runs under pipefail and sources lib/ (D163, D164). `shell`
# and `hooks` are a module repo's own code (D165). This file is carried
# unchanged by every module repo, so the list covers all of them; a path
# a repo does not have is skipped.
SCAN_PATHS="${CHECK_NO_ECHO_GREP_PATHS:-tests .github/scripts bin lib bootstrap.sh shell hooks}"

# The scanner. Prints "file:line: <text>" for each offending line. Kept in a
# variable so the self-test below runs the same code.
# shellcheck disable=SC2016  # awk program: the single quotes are deliberate
SCANNER_AWK='
{
    raw = $0
    if (raw ~ /# wb-allow-echo-grep/) next
    line = raw
    if (line ~ /^[[:space:]]*#/) next
    gsub(/\\"/, "", line)
    gsub(/'"'"'[^'"'"']*'"'"'/, "\047\047", line)
    gsub(/"[^"]*"/, "\"\"", line)
    sub(/[[:space:]]#.*/, "", line)
    gsub(/\|\|/, ";", line)
    gsub(/&&/, ";", line)
    if (line ~ /(^|[[:space:]({!;])(echo|printf)[[:space:]][^|;]*\|([^|;]*\|)*[[:space:]]*(grep|egrep|fgrep)[[:space:]]+(-[A-Za-z]*q[A-Za-z]*|--quiet|--silent)([[:space:]]|$)/) {
        text = raw
        sub(/^[[:space:]]+/, "", text)
        printf "%s:%d: %s\n", FILENAME, FNR, text
    }
}
'

# pipe_hits — scan SCAN_PATHS under REPO_ROOT.
pipe_hits() {
    local path file
    for path in ${SCAN_PATHS}; do
        [[ -e "${REPO_ROOT}/${path}" ]] || continue
        ( builtin cd -- "${REPO_ROOT}" && \
            grep -rlE '(echo|printf)[[:space:]]' "${path}" 2>/dev/null ) \
        | while IFS= read -r file; do
            [[ "$(basename -- "${file}")" == "${SELF_NAME}" ]] && continue
            ( builtin cd -- "${REPO_ROOT}" && awk "${SCANNER_AWK}" "${file}" )
        done
    done
}

hits="$(pipe_hits)"
if [[ -z "${hits}" ]]; then
    ok "no 'echo' or 'printf' piped into 'grep -q'"
else
    fail "'echo'/'printf' piped into 'grep -q' can fail under pipefail (EPIPE); use 'grep -q ... <<< \"\${VAR}\"' (or end the line with '# wb-allow-echo-grep'):"
    printf '%s\n' "${hits}"
fi

# ── The guard has to see what it claims to see. ─────────────────────────────
SELF_DIR="$(mktemp -d "${TMPDIR:-/tmp}/wb-no-echo-pipe-grep-q.XXXXXX")"
trap 'rm -rf "${SELF_DIR}"' EXIT
mkdir -p "${SELF_DIR}/tests"
cat > "${SELF_DIR}/tests/sample.sh" <<'SAMPLE_EOF'
echo "${A}" | grep -q one                          # flagged: 1
if printf '%s\n' "${A}" | grep -qi two; then :; fi # flagged: 2
if ! echo "${A}" | grep -Eq 'three|four'; then :; fi   # flagged: 3
echo "${A}" | grep five | grep -q six             # flagged: 4: through a middle stage
x=1 && echo "${A}" | grep --quiet seven            # flagged: 5: after &&

grep -q eight <<< "${A}"                           # fine: here-string
echo "${A}" | grep nine                            # fine: no -q, reads all input
echo "${A}" | grep -c ten                          # fine: counts, reads all input
echo "${A}" || grep -q eleven file                 # fine: || is not a pipe
echo "twelve | grep -q thirteen"                   # fine: inside quotes
echo 'fourteen | grep -q fifteen'                  # fine: inside quotes
# echo "${A}" | grep -q sixteen                    # fine: a comment
echo "${A}" | grep -q seventeen                    # wb-allow-echo-grep
grep -q eighteen file | cat                        # fine: no echo or printf stage
echo "a; b" | grep -q nineteen                     # flagged: 6: ; inside quotes
SAMPLE_EOF
REPO_ROOT="${SELF_DIR}" SCAN_PATHS="tests"
self_hits="$(pipe_hits | wc -l | tr -d ' ')"
if [[ "${self_hits}" -eq 6 ]]; then
    ok "self-test: the scanner flags echo/printf piped into grep -q (including through a middle stage and after &&), and accepts here-strings, non-quiet greps, ||, quoted text, comments and the escape hatch"
else
    fail "self-test: expected 6 hits in the sample, got ${self_hits}:"
    pipe_hits
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
