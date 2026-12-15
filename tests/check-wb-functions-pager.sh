#!/usr/bin/env bash
# tests/check-wb-functions-pager.sh — docs/decisions-log.md D72, D111.
#
# _wb_resolve_pager's decision logic is tested directly, without a real
# terminal (it never touches one). _wb_maybe_page's own tty gate is tested
# through the one thing that's actually observable without a pty: any
# command substitution $(...) is never a tty, so every call below
# exercises the exact "stdout isn't a terminal" passthrough path every
# real caller (wb functions | grep, wb functions > file.txt, an existing
# test capturing `wb functions` output) already relies on.
# shellcheck disable=SC2034  # PAGER / WORKBENCH_PAGER are read by
# _wb_resolve_pager, which shellcheck can't see from here.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

# shellcheck source=lib/core/log.sh
source "${REPO_ROOT}/lib/core/log.sh"
# shellcheck source=lib/core/version.sh
source "${REPO_ROOT}/lib/core/version.sh"
# shellcheck source=lib/core/pager.sh
source "${REPO_ROOT}/lib/core/pager.sh"

# ── _wb_resolve_pager (D111) ────────────────────────────────────────────────
unset WORKBENCH_PAGER PAGER 2>/dev/null || true

out="$(_wb_resolve_pager)"
# shellcheck disable=SC2015
[[ "${out}" == "builtin" ]] \
    && ok "builtin pager is the default when WORKBENCH_PAGER is unset" \
    || fail "expected default 'builtin', got '${out}'"

PAGER="less"
out="$(_wb_resolve_pager)"
# shellcheck disable=SC2015
[[ "${out}" == "builtin" ]] \
    && ok "PAGER is ignored (workbench-shell exports PAGER=less)" \
    || fail "PAGER should be ignored, got '${out}'"
unset PAGER

WORKBENCH_PAGER="builtin"
out="$(_wb_resolve_pager)"
# shellcheck disable=SC2015
[[ "${out}" == "builtin" ]] \
    && ok "WORKBENCH_PAGER=builtin selects the builtin pager" \
    || fail "WORKBENCH_PAGER=builtin, got '${out}'"

WORKBENCH_PAGER="less -FRX"
out="$(_wb_resolve_pager)"
# shellcheck disable=SC2015
[[ "${out}" == "less -FRX" ]] \
    && ok "WORKBENCH_PAGER (multi-word) used verbatim" \
    || fail "WORKBENCH_PAGER not honoured verbatim, got '${out}'"

for disable_val in "" "cat" "none"; do
    WORKBENCH_PAGER="${disable_val}"
    out="$(_wb_resolve_pager)"
    # shellcheck disable=SC2015
    [[ -z "${out}" ]] \
        && ok "WORKBENCH_PAGER='${disable_val}' disables paging" \
        || fail "WORKBENCH_PAGER='${disable_val}' should disable paging, got '${out}'"
done
unset WORKBENCH_PAGER

# ── _wb_builtin_pager, driven without a terminal ────────────────────────────
# _WB_PAGER_SIZE fixes the terminal size; _WB_PAGER_INPUT is a file of
# key presses read in order.
_gen_lines() {
    local _i=1
    while [[ "${_i}" -le "$1" ]]; do
        printf '\033[1mline\033[0m %d\n' "${_i}"
        _i=$((_i + 1))
    done
}
# The pager erases its prompt with \r ESC[K, so the next line lands on
# the prompt's row. Turn \r into a newline so each prompt and each
# output line can be counted on its own.
# ESC is passed in with $'...' because BSD/macOS sed has no \x1b escape.
_strip() { tr '\r' '\n' | sed $'s/\033\\[[0-9;]*[mK]//g'; }
_KEYS="$(mktemp)"
_PROMPT='-- [0-9]*% --'

: > "${_KEYS}"
out="$(_gen_lines 5 | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c -e "${_PROMPT}")" -eq 0 ]] && [[ "$(printf '%s\n' "${out}" | grep -c '^line ')" -eq 5 ]] \
    && ok "output that fits on one screen prints with no prompt" \
    || fail "short output: expected 5 lines and no prompt, got: ${out}"

printf 'q' > "${_KEYS}"
out="$(_gen_lines 25 | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c '^line ')" -eq 9 ]] \
    && ok "first page is rows-1 lines; q stops there" \
    || fail "expected 9 lines before q, got: ${out}"

printf ' \nq' > "${_KEYS}"
out="$(_gen_lines 25 | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c '^line ')" -eq 19 ]] \
    && ok "space = one more page, enter = one more line" \
    || fail "expected 9 + 9 + 1 = 19 lines, got: ${out}"

printf 'a' > "${_KEYS}"
out="$(_gen_lines 25 | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c '^line ')" -eq 25 ]] && [[ "$(printf '%s\n' "${out}" | grep -c -e "${_PROMPT}")" -eq 1 ]] \
    && ok "a prints the rest with no further prompts" \
    || fail "expected all 25 lines and one prompt, got: ${out}"

printf '\033[Bq' > "${_KEYS}"
out="$(_gen_lines 25 | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c '^line ')" -eq 10 ]] \
    && ok "down-arrow escape sequence = one line, leftover bytes not read as keys" \
    || fail "expected 10 lines after down-arrow, got: ${out}"

printf '\033[6~q' > "${_KEYS}"
out="$(_gen_lines 25 | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c '^line ')" -eq 18 ]] \
    && ok "PgDn escape sequence = one page" \
    || fail "expected 18 lines after PgDn, got: ${out}"

: > "${_KEYS}"
out="$(_gen_lines 25 | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c '^line ')" -eq 9 ]] \
    && ok "end of key input stops paging (treated as q)" \
    || fail "expected 9 lines when keys run out, got: ${out}"

out="$(_gen_lines 25 | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="/nonexistent/tty" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c '^line ')" -eq 25 ]] && [[ "$(printf '%s\n' "${out}" | grep -c -e "${_PROMPT}")" -eq 0 ]] \
    && ok "unreadable key source prints everything, no prompt, nothing lost" \
    || fail "expected all 25 lines with no prompt, got: ${out}"

_long="$(printf 'x%.0s' $(seq 200))"
: > "${_KEYS}"
out="$(printf '%s\n%s\n%s\n' "${_long}" "${_long}" "${_long}" | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c -e "${_PROMPT}")" -eq 0 ]] \
    && ok "wrapped lines counted as screen rows: 3 x 200 chars on 80 cols = 9 rows, fits" \
    || fail "3 wrapped lines should fit a 10-row screen"

out="$(printf '%s\n%s\n%s\n%s\n' "${_long}" "${_long}" "${_long}" "${_long}" | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c -e "${_PROMPT}")" -eq 1 ]] \
    && ok "4 wrapped lines (12 rows) exceed a 10-row screen and prompt" \
    || fail "4 wrapped lines should trigger a prompt"

# Tab-indented lines (gitconfig in the install diff view): 2 tabs + 70
# chars displays wider than 80 columns, so each line takes 2 rows and
# 9 of them cannot fit a 10-row screen. Counting a tab as 1 character
# would print all 9 with no prompt and scroll the top ones off.
_tabbed="$(printf '\t\t%070d' 0)"
out="$(for _i in 1 2 3 4 5 6 7 8 9; do printf '%s\n' "${_tabbed}"; done | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c -e "${_PROMPT}")" -eq 1 ]] \
    && ok "leading tabs expand to 8 columns each: wide tab-indented lines trigger a prompt" \
    || fail "tab-indented lines wider than the screen should trigger a prompt"

out="$(printf '' | _WB_PAGER_SIZE="10 80" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager)"
# shellcheck disable=SC2015
[[ -z "${out}" ]] \
    && ok "empty input prints nothing (no unbound-array error under set -u)" \
    || fail "empty input should print nothing, got '${out}'"

# ── Tab stops (D155) ─────────────────────────────────────────────────────────
# column pads with tabs. A tab moves to the next multiple of 8, so a flat
# 8 per tab overcounts and a wide multi-column line is paged as 2 rows.
_wb_strip_sgr $'abc\tdef'
# shellcheck disable=SC2015
[[ "${#_WB_STRIPPED}" -eq 11 ]] \
    && ok "a tab after 3 characters moves to column 8 (width 11, not 14)" \
    || fail "expected width 11 for 'abc<TAB>def', got ${#_WB_STRIPPED}"

_wb_strip_sgr $'abcdefgh\tx'
# shellcheck disable=SC2015
[[ "${#_WB_STRIPPED}" -eq 17 ]] \
    && ok "a tab exactly on a tab stop moves a full 8 columns" \
    || fail "expected width 17 for 'abcdefgh<TAB>x', got ${#_WB_STRIPPED}"

_wb_strip_sgr $'\033[1mab\033[0m\tc\t\td'
# shellcheck disable=SC2015
[[ "${#_WB_STRIPPED}" -eq 25 ]] \
    && ok "colour sequences are removed before tab stops are worked out" \
    || fail "expected width 25 for coloured 'ab<TAB>c<TAB><TAB>d', got ${#_WB_STRIPPED}"

# 9 lines of 'abcdefg<TAB>x' display 9 columns wide, so all 9 fit a
# 10-row, 10-column screen. A flat 8 per tab measured 16 and paged them.
out="$(for _i in 1 2 3 4 5 6 7 8 9; do printf 'abcdefg\tx\n'; done | _WB_PAGER_SIZE="10 10" _WB_PAGER_INPUT="${_KEYS}" _wb_builtin_pager | _strip)"
# shellcheck disable=SC2015
[[ "$(printf '%s\n' "${out}" | grep -c -e "${_PROMPT}")" -eq 0 ]] \
    && ok "tab-padded lines that fit the width are not counted as wrapped" \
    || fail "9 lines 9 columns wide should fit a 10x10 screen with no prompt"

# ── _wb_export_columns (D155) ───────────────────────────────────────────────
# Bash 5 sets COLUMNS after an external command without exporting it, so
# `column` (a child process) never saw it. Each case runs in a subshell
# and checks what a child process sees.
out="$(unset COLUMNS; _WB_PAGER_SIZE="40 200" _wb_export_columns ""; bash -c 'printf "%s" "${COLUMNS:-unset}"')"
# shellcheck disable=SC2015
[[ "${out}" == "200" ]] \
    && ok "terminal width is exported to child processes" \
    || fail "expected exported COLUMNS=200, got '${out}'"

# shellcheck disable=SC2030,SC2031  # subshell-local on purpose
out="$(export -n COLUMNS 2>/dev/null; COLUMNS=80; _WB_PAGER_SIZE="40 200" _wb_export_columns ""; bash -c 'printf "%s" "${COLUMNS:-unset}"')"
# shellcheck disable=SC2015
[[ "${out}" == "200" ]] \
    && ok "an unexported COLUMNS set by bash is replaced and exported" \
    || fail "expected exported COLUMNS=200 over unexported 80, got '${out}'"

out="$(unset COLUMNS; _WB_PAGER_SIZE="40 200" _wb_export_columns "120"; bash -c 'printf "%s" "${COLUMNS:-unset}"')"
# shellcheck disable=SC2015
[[ "${out}" == "120" ]] \
    && ok "a COLUMNS passed in by the caller wins" \
    || fail "expected caller's COLUMNS=120, got '${out}'"

out="$(unset COLUMNS; _WB_PAGER_SIZE="40 200" _wb_export_columns "wide"; bash -c 'printf "%s" "${COLUMNS:-unset}"')"
# shellcheck disable=SC2015
[[ "${out}" == "200" ]] \
    && ok "a non-numeric caller COLUMNS is ignored" \
    || fail "expected COLUMNS=200 for non-numeric caller value, got '${out}'"

rm -f "${_KEYS}"

# ── _wb_maybe_page: never pages when stdout isn't a terminal ────────────────
# WORKBENCH_PAGER is set to a command that would fail/hang/produce
# nothing if it were actually invoked — proving the tty check
# short-circuits before the resolved pager value is ever used, not just
# that _wb_resolve_pager itself behaves correctly in isolation.
WORKBENCH_PAGER="false"
out="$(printf 'line one\nline two\n' | _wb_maybe_page)"
# shellcheck disable=SC2015
[[ "${out}" == "$(printf 'line one\nline two')" ]] \
    && ok "_wb_maybe_page passes input through unchanged when stdout is not a terminal" \
    || fail "_wb_maybe_page altered or lost output under a non-tty stdout"
unset WORKBENCH_PAGER

# Default (WORKBENCH_PAGER unset) resolves to the built-in pager, which
# would read /dev/tty if reached. Same non-tty gate must short-circuit it.
out="$(printf 'line one\nline two\n' | _wb_maybe_page)"
# shellcheck disable=SC2015
[[ "${out}" == "$(printf 'line one\nline two')" ]] \
    && ok "_wb_maybe_page passes input through unchanged with WORKBENCH_PAGER unset (builtin never reached)" \
    || fail "_wb_maybe_page altered output under a non-tty stdout with the default pager"

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
