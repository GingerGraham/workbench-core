#!/usr/bin/env bash
# tests/check-pick-helper.sh — docs/decisions-log.md D169 acceptance check.
#
# workbench_pick (Core API 1.17) asks the user to choose one of several
# TAB-separated rows and prints the chosen value.
#
# Every case runs in bash, and in zsh when it is installed, in a clean
# `env -i` shell. The terminal is replaced by the helper's own seams:
# _wb_pick_show (the display) writes to a file, _wb_pick_read takes its
# answers from a file, and _wb_have_tty is forced. One last case drives the
# real /dev/tty through `script`, where the host has util-linux's.
#
# SC2016: the case bodies are single-quoted on purpose; the clean shell
# expands them, not this one.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd)"
FUNCTIONS_SH="${REPO_ROOT}/lib/core/functions.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }
skip() { echo "SKIP: $*"; }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
FAKE_HOME="${WORK}/home"
HOSTBIN="${WORK}/hostbin"
mkdir -p "${FAKE_HOME}" "${HOSTBIN}"

for tool in awk stty cat grep dirname uname; do
    tool_path="$(command -v "${tool}")"
    if [[ -z "${tool_path}" ]]; then
        echo "FAIL: ${tool} is required to run this test"
        exit 1
    fi
    ln -s "${tool_path}" "${HOSTBIN}/${tool}"
done

ROWS="${WORK}/rows.tsv"
{
    printf 'NAME\tFOLDER\tUPDATED\tID\n'
    printf 'GPG Secret Key laptop\tKeys\t2026-01-02\tid-one\n'
    printf 'GPG Secret Key desktop\tKeys\t2025-03-04\tid-two\n'
    printf 'GPG Public Key laptop\t\t2026-05-06\tid-three\n'
} > "${ROWS}"

ANSWERS="${WORK}/answers"
SCREEN="${WORK}/screen"
RESULT="${WORK}/result"

# pick <bash|zsh> <answers> <options...> — runs workbench_pick with <answers>
# (one per line) as the user's typing. Sets OUT (stdout), RC, and SHOWN
# (everything that would have been on the terminal, prompts included).
pick() {
    local shell="$1" answers="$2" prelude
    shift 2
    printf '%s' "${answers}" > "${ANSWERS}"
    : > "${SCREEN}"
    prelude="${WORK}/prelude.sh"
    {
        printf 'source "%s" >/dev/null 2>&1\n' "${FUNCTIONS_SH}"
        printf 'log_error() { echo "[ERROR] $*" >&2; }\n'
        printf '_wb_have_tty() { return 0; }\n'
        printf '_wb_pick_show() { command cat >> "%s"; }\n' "${SCREEN}"
        printf '_wb_pick_read() { printf "%%s\\n" "$1" >> "%s"; IFS= read -r _wbp_answer <&3; }\n' "${SCREEN}"
        printf 'workbench_pick %s < "%s" 3< "%s"\n' "$*" "${ROWS}" "${ANSWERS}"
    } > "${prelude}"
    env -i HOME="${FAKE_HOME}" PATH="${HOSTBIN}" TERM=dumb COLUMNS=200 \
        "$(command -v "${shell}")" -f "${prelude}" > "${RESULT}" 2>>"${SCREEN}"
    RC=$?
    OUT="$(cat "${RESULT}")"
    SHOWN="$(cat "${SCREEN}")"
}

expect() {
    local label="$1" want_rc="$2" want_out="$3"
    if [[ "${RC}" == "${want_rc}" && "${OUT}" == "${want_out}" ]]; then
        ok "${label}"
    else
        fail "${label} — wanted rc ${want_rc} '${want_out}', got rc ${RC} '${OUT}'; screen:"$'\n'"${SHOWN}"
    fi
}
shown() {
    case "${SHOWN}" in
        *"$2"*) ok "$1" ;;
        *) fail "$1 — expected the screen to contain '$2', got:"$'\n'"${SHOWN}" ;;
    esac
}
not_shown() {
    case "${SHOWN}" in
        *"$2"*) fail "$1 — the screen should not contain '$2':"$'\n'"${SHOWN}" ;;
        *) ok "$1" ;;
    esac
}

SHELLS="bash"
if command -v zsh >/dev/null 2>&1; then
    SHELLS="bash zsh"
else
    skip "zsh is not installed — the zsh runs are skipped"
fi

for sh in ${SHELLS}; do
    pick "${sh}" $'2\n'
    expect "${sh}: a number selects that row, and prints the first column" 0 "GPG Secret Key desktop"
    shown "${sh}: the list has a # column" "#  NAME"
    shown "${sh}: the prompt names the range" "Select (1-3, text to filter, q to quit): "

    pick "${sh}" $'3\n' --value-column 4 --hide-value --prompt "'Which note'"
    expect "${sh}: --value-column picks the printed column" 0 "id-three"
    not_shown "${sh}: --hide-value keeps it off the screen" "id-three"
    shown "${sh}: --prompt sets the question" "Which note (1-3,"

    pick "${sh}" $'\n' --default 2 --value-column 4
    expect "${sh}: Enter takes the default" 0 "id-two"
    shown "${sh}: the default is named in the prompt" "q to quit) [2]: "

    pick "${sh}" $'\n\n1\n' --value-column 4
    expect "${sh}: Enter without a default asks again" 0 "id-one"

    pick "${sh}" $'q\n'
    expect "${sh}: q returns 1 with nothing printed" 1 ""

    pick "${sh}" ""
    expect "${sh}: end of input returns 1 rather than looping" 1 ""

    pick "${sh}" $'DESKTOP\n' --value-column 4 --hide-value
    expect "${sh}: unique text selects, whatever its case" 0 "id-two"
    shown "${sh}: ... and says what it selected" "Selected: GPG Secret Key desktop  Keys  2025-03-04"

    pick "${sh}" $'id-thr\n' --value-column 4 --hide-value
    expect "${sh}: text matches the hidden value too" 0 "id-three"

    pick "${sh}" $'secret\n2\n' --value-column 4
    expect "${sh}: ambiguous text narrows, then a number selects" 0 "id-two"
    narrowed="${SHOWN#*q to quit): }"
    case "${narrowed}" in
        *"Public Key"*) fail "${sh}: the narrowed list still shows the row that didn't match"$'\n'"${SHOWN}" ;;
        *"1  GPG Secret Key laptop"*"2  GPG Secret Key desktop"*) ok "${sh}: the narrowed list keeps the original numbers" ;;
        *) fail "${sh}: narrowed list not shown"$'\n'"${SHOWN}" ;;
    esac

    pick "${sh}" $'nothing-like-it\n1\n' --value-column 4
    expect "${sh}: no match asks again" 0 "id-one"
    shown "${sh}: ... and says so" 'Nothing matches "nothing-like-it".'
    again="${SHOWN#*Nothing matches}"
    case "${again}" in
        *"Public Key"*) ok "${sh}: ... and shows the full list again" ;;
        *) fail "${sh}: full list not shown again"$'\n'"${SHOWN}" ;;
    esac

    pick "${sh}" $'7\n0\n1\n' --value-column 4
    expect "${sh}: an out-of-range number asks again" 0 "id-one"
    shown "${sh}: ... and says the range" "Enter a number from 1 to 3."

    pick "${sh}" $'2025\n' --value-column 4
    expect "${sh}: a longer number is text, so a year filters" 0 "id-two"

    pick "${sh}" $'a\\tb\n1\n' --value-column 4
    expect "${sh}: a backslash is matched as typed, not as an escape" 0 "id-one"

    pick "${sh}" $'1\n' --value-column
    expect "${sh}: an option with no value returns 2" 2 ""
    pick "${sh}" $'1\n' --default first
    expect "${sh}: a non-numeric --default returns 2" 2 ""
    pick "${sh}" $'1\n' --colour
    expect "${sh}: an unknown option returns 2" 2 ""

    # No terminal: 3, nothing printed, and nothing asked.
    printf 'source "%s" >/dev/null 2>&1\n_wb_have_tty() { return 1; }\nworkbench_pick < "%s"\n' \
        "${FUNCTIONS_SH}" "${ROWS}" > "${WORK}/notty.sh"
    OUT="$(env -i HOME="${FAKE_HOME}" PATH="${HOSTBIN}" "$(command -v "${sh}")" -f "${WORK}/notty.sh" 2>&1)"; RC=$?
    SHOWN=""
    expect "${sh}: no terminal returns 3 with nothing printed" 3 ""

    printf 'source "%s" >/dev/null 2>&1\n_wb_have_tty() { return 0; }\nprintf "NAME\\n" | workbench_pick\n' \
        "${FUNCTIONS_SH}" > "${WORK}/norows.sh"
    OUT="$(env -i HOME="${FAKE_HOME}" PATH="${HOSTBIN}" "$(command -v "${sh}")" -f "${WORK}/norows.sh" 2>&1)"; RC=$?
    expect "${sh}: a header with no rows returns 1" 1 ""
done

# The real terminal, on a host with util-linux script(1).
if command -v script >/dev/null 2>&1 && script --version 2>/dev/null | grep -q util-linux; then
    for sh in ${SHELLS}; do
        printf 'source "%s" >/dev/null 2>&1\nv="$(workbench_pick --value-column 4 --hide-value < "%s")"; echo "PICKED=$v"\n' \
            "${FUNCTIONS_SH}" "${ROWS}" > "${WORK}/tty.sh"
        transcript="$( (sleep 1; printf '2\r') | env -i HOME="${FAKE_HOME}" PATH="${HOSTBIN}" TERM=dumb \
            "$(command -v script)" -qec "$(command -v "${sh}") -f ${WORK}/tty.sh" /dev/null 2>&1 )"
        case "${transcript}" in
            *"PICKED=id-two"*) ok "${sh}: reads from and writes to the real terminal" ;;
            *) fail "${sh}: real terminal run: ${transcript}" ;;
        esac
    done
else
    skip "util-linux script is not available — the real-terminal run is skipped"
fi

echo ""
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
