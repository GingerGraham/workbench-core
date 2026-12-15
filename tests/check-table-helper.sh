#!/usr/bin/env bash
# tests/check-table-helper.sh — docs/decisions-log.md D158 acceptance check.
#
# workbench_table (Core API 1.16) lays out TAB-separated rows as a table
# sized to its content, or as one block per row when the table is wider
# than the terminal. Modules that call it (workbench-git's
# git-list-projects first) only need to test that they call it.
#
# Every case runs in bash, and in zsh when it is installed, in a clean
# `env -i` shell whose PATH holds only the host tools functions.sh and the
# helper need. The width is passed with --width, because the test's stdout
# is never a terminal; that path is checked once on its own.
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

# awk and stty for the helper; cat and grep for the cases; dirname and
# uname for functions.sh at load.
for tool in awk stty cat grep dirname uname; do
    tool_path="$(command -v "${tool}")"
    if [[ -z "${tool_path}" ]]; then
        echo "FAIL: ${tool} is required to run this test"
        exit 1
    fi
    ln -s "${tool_path}" "${HOSTBIN}/${tool}"
done

# Three rows shaped like git-list-projects': long noreply addresses, the
# reason for D158. The table is 115 columns wide.
ROWS="${WORK}/rows.tsv"
{
    printf 'CONTEXT\tPROVIDER\tEMAIL\tSIGNING KEY\tCLI\tSSH KEY\n'
    printf 'cloudscaler\tgithub\t316223625+grahamwatts-cs@users.noreply.github.com\t85C1DEDEF20E5B0C\tgh\t-\n'
    printf 'personal\tgithub\t34165628+GingerGraham@users.noreply.github.com\tCE7A42D43F5974F3\tgh\t-\n'
    printf 'ukhsa\tgithub\t369396479+grahamwatts-ukhsa@users.noreply.github.com\t569B2F01AB087DEB\tgh\t~/.ssh/id_ukhsa\n'
} > "${ROWS}"

# run_in <bash|zsh> <command...> — runs the command in a clean shell that
# has loaded core's functions.sh, with ${ROWS} on stdin. Prints stdout and
# stderr together.
run_in() {
    local shell="$1" prelude
    shift
    prelude="${WORK}/prelude-${shell}.sh"
    printf 'source "%s" >/dev/null 2>&1\n%s\n' "${FUNCTIONS_SH}" "$*" > "${prelude}"
    env -i HOME="${FAKE_HOME}" PATH="${HOSTBIN}" TERM=dumb COLUMNS=20 \
        "$(command -v "${shell}")" -f "${prelude}" 2>&1 <"${ROWS}"
}

expect_eq() {
    if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1 — expected:"$'\n'"$3"$'\n'"got:"$'\n'"$2"; fi
}
expect_has() {
    case "$2" in
        *"$3"*) ok "$1" ;;
        *) fail "$1 — expected output to contain '$3', got: $2" ;;
    esac
}

WANT_TABLE='CONTEXT      PROVIDER  EMAIL                                                 SIGNING KEY       CLI  SSH KEY
-------      --------  -----                                                 -----------       ---  -------
cloudscaler  github    316223625+grahamwatts-cs@users.noreply.github.com     85C1DEDEF20E5B0C  gh   -
personal     github    34165628+GingerGraham@users.noreply.github.com        CE7A42D43F5974F3  gh   -
ukhsa        github    369396479+grahamwatts-ukhsa@users.noreply.github.com  569B2F01AB087DEB  gh   ~/.ssh/id_ukhsa'

WANT_BLOCKS='cloudscaler/github
  email        316223625+grahamwatts-cs@users.noreply.github.com
  signing key  85C1DEDEF20E5B0C
  cli          gh
  ssh key      -

personal/github
  email        34165628+GingerGraham@users.noreply.github.com
  signing key  CE7A42D43F5974F3
  cli          gh
  ssh key      -

ukhsa/github
  email        369396479+grahamwatts-ukhsa@users.noreply.github.com
  signing key  569B2F01AB087DEB
  cli          gh
  ssh key      ~/.ssh/id_ukhsa'

SHELLS="bash"
if command -v zsh >/dev/null 2>&1; then
    SHELLS="bash zsh"
else
    skip "zsh is not installed — the zsh runs are skipped"
fi

for sh in ${SHELLS}; do
    # 1. Columns are as wide as their longest cell, two spaces apart.
    expect_eq "${sh}: a table that fits is laid out to its content" \
        "$(run_in "${sh}" 'workbench_table --width 200')" "${WANT_TABLE}"

    # 2. Exactly as wide as the limit still fits.
    expect_eq "${sh}: a table exactly as wide as --width is still a table" \
        "$(run_in "${sh}" 'workbench_table --width 115')" "${WANT_TABLE}"

    # 3. One column narrower: blocks, titled by the first two cells.
    expect_eq "${sh}: one column too wide turns each row into a block" \
        "$(run_in "${sh}" 'workbench_table --width 114 --title-columns 2')" "${WANT_BLOCKS}"

    # 4. Default title is the first cell alone; provider becomes a line.
    out="$(run_in "${sh}" 'workbench_table --width 60')"
    expect_has "${sh}: the default block title is the first cell" "${out}" $'\npersonal\n  provider     github\n'

    # 5. --width 0 never limits.
    expect_eq "${sh}: --width 0 means no limit" \
        "$(run_in "${sh}" 'workbench_table --width 0')" "${WANT_TABLE}"

    # 6. stdout a pipe: no limit, whatever COLUMNS says (run_in sets 20).
    expect_eq "${sh}: with stdout not a terminal the table is never folded" \
        "$(run_in "${sh}" 'workbench_table | cat')" "${WANT_TABLE}"

    # 7. No line ends in a space, in either layout.
    out="$(run_in "${sh}" 'workbench_table --width 200; workbench_table --width 60 --indent 4')"
    if printf '%s\n' "${out}" | grep -q ' $'; then
        fail "${sh}: a line ends in a space"
    else
        ok "${sh}: no line ends in a space"
    fi

    # 8. --indent prefixes every line and counts toward the width.
    out="$(run_in "${sh}" 'workbench_table --width 119 --indent 4')"
    expect_has "${sh}: --indent prefixes the header" "${out}" "    CONTEXT      PROVIDER"
    expect_has "${sh}: --indent prefixes the rule" "${out}" "    -------      --------"
    out="$(run_in "${sh}" 'workbench_table --width 118 --indent 4 --title-columns 2')"
    expect_has "${sh}: --indent counts toward the width (118 with indent 4 folds)" "${out}" $'    personal/github\n      email'

    # 9. Empty cells keep their column.
    out="$(run_in "${sh}" 'printf "A\tB\tC\nx\t\tz\n" | workbench_table --width 0')"
    expect_eq "${sh}: an empty cell keeps the columns after it aligned" "${out}" 'A  B  C
-  -  -
x     z'

    # 10. Header only: printed with its rule.
    expect_eq "${sh}: a header with no rows prints the header and rule" \
        "$(run_in "${sh}" 'printf "NAME\tSTATE\n" | workbench_table --width 5')" 'NAME  STATE
----  -----'

    # 11. No input: nothing, status 0.
    expect_eq "${sh}: no input prints nothing and returns 0" \
        "$(run_in "${sh}" ': | workbench_table; echo "rc=$?"')" "rc=0"

    # 12. Bad options: status 2, an error, nothing read.
    out="$(run_in "${sh}" 'workbench_table --width wide; echo "rc=$?"')"
    expect_has "${sh}: a non-numeric --width returns 2" "${out}" "rc=2"
    expect_has "${sh}: ... and says why" "${out}" "--width needs a number"
    out="$(run_in "${sh}" 'workbench_table --colour; echo "rc=$?"')"
    expect_has "${sh}: an unknown option returns 2" "${out}" "rc=2"
    out="$(run_in "${sh}" 'workbench_table --indent; echo "rc=$?"')"
    expect_has "${sh}: an option with no value returns 2" "${out}" "rc=2"
done

echo ""
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
