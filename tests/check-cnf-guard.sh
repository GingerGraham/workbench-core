#!/usr/bin/env bash
# tests/check-cnf-guard.sh — docs/decisions-log.md D151 acceptance check.
#
# Module code that runs a tool which is not installed, while the shell is
# starting, would hand control to the distro's command-not-found handler.
# Fedora's (PackageKit) asks on the terminal whether to install the tool.
# lib/loader.sh swaps in a quiet handler while module code is sourced and
# puts back exactly what was there before — including nothing.
#
# A fake module runs a tool that does not exist. The host's rc file defines
# its own handler (standing in for /etc/profile.d/PackageKit.sh) that writes
# a marker file, then sources the loader. Checked in bash and, when zsh is
# installed, in zsh:
#   - the host's handler is not called while the shell starts
#   - WORKBENCH_CNF_LOG records the missing tool's name
#   - afterwards the host's handler is exactly what the host defined, and
#     still fires for a typo at the prompt
#   - a host with no handler still has none afterwards
#   - a reload (re-sourcing the loader) keeps the host's handler
#   - with WORKBENCH_SHOW_FUNCTIONS=true, an availability predicate that
#     runs the missing tool does not reach the host's handler either
#
# The host handler is defined in the rc file here; on a real host it comes
# from /etc/profile.d/PackageKit.sh. The log file (not stderr) is what proves
# a call happened: the missing tool's own 2>/dev/null would hide stderr.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }
skip() { echo "SKIP: $*"; }

WORK="$(mktemp -d)"
trap 'chmod -R u+rwX "${WORK}" 2>/dev/null; rm -rf "${WORK}"' EXIT

HOST_HOME="${WORK}/home"
HOST_DATA="${WORK}/data"
HOST_CONFIG="${WORK}/config"
HOST_CACHE="${WORK}/cache"
MODS="${HOST_DATA}/workbench/modules"
MARKER="${WORK}/host-handler-was-called"
CNF_LOG="${WORK}/cnf.log"
MISSING_TOOL="wb-cnf-test-missing-tool"
mkdir -p "${HOST_HOME}" "${HOST_CONFIG}" "${HOST_CACHE}" "${MODS}/core" "${MODS}/cnftest"

for m in core cnftest; do
    printf 'TRACK_MODE=latest\nTRACK_REF=v1.0.0\nREGISTERED=true\nSYNC_ENABLED=true\n' > "${MODS}/${m}/sync.conf"
done
# core registers functions.sh so get-functions exists, and get-functions
# finds bin/wb through modules/core/current .
printf '%s|core\n' "${REPO_ROOT}/lib/core/functions.sh" > "${MODS}/core/register.list"
ln -s "${REPO_ROOT}" "${MODS}/core/current"
printf '%s|tools\n' "${WORK}/cnftest.sh" > "${MODS}/cnftest/register.list"

# Variant A: runs the missing tool at the top level, the way the four
# completion wrappers did .
cat > "${WORK}/module-toplevel.sh" <<EOF
${MISSING_TOOL} --version 2>/dev/null
EOF
# Variant B: only an availability predicate runs it . The predicate
# is called by get-functions, not while the module file is sourced.
cat > "${WORK}/module-predicate.sh" <<EOF
cnf-gated-function() { :; }
_cnf-gated-function-available() { ${MISSING_TOOL} --version >/dev/null 2>&1; }
EOF

# The host's own handler. Written to the marker file so a call is visible
# even though the missing tool's stderr is discarded (2>/dev/null does not
# hide a file write, which is why the CI check logs to a file as well).
# The $1 is meant to be expanded by the handler when it runs, not here.
# shellcheck disable=SC2016
HOST_HANDLER_BASH='command_not_found_handle() { echo "host-handler:$1" >> "'"${MARKER}"'"; return 127; }'
# shellcheck disable=SC2016
HOST_HANDLER_ZSH='command_not_found_handler() { echo "host-handler:$1" >> "'"${MARKER}"'"; return 127; }'

# write_rc <file> <handler-definition-or-empty> — the host's profile, then
# the loader, as the rc stub does. An empty definition means the host has no
# handler, so any the machine itself defined is removed first.
write_rc() {
    {
        if [[ -n "$2" ]]; then
            printf '%s\n' "$2"
        else
            # "No host handler" has to hold whatever the machine running the
            # test has installed: Ubuntu's command-not-found package defines
            # one in /etc/bash.bashrc, which bash reads before --rcfile.
            printf 'unset -f command_not_found_handle command_not_found_handler\n'
        fi
        printf 'source "%s/lib/loader.sh"\n' "${REPO_ROOT}"
    } > "$1"
}

# start_shell <bash|zsh> <rc-file> <command> — a new interactive shell
# through the loader, with the given command run once it is up.
start_shell() {
    local shell_name="$1" rc="$2" cmd="$3"
    if [[ "${shell_name}" == "zsh" ]]; then
        mkdir -p "${WORK}/zdot"
        cp "${rc}" "${WORK}/zdot/.zshrc"
        env -i HOME="${HOST_HOME}" ZDOTDIR="${WORK}/zdot" XDG_DATA_HOME="${HOST_DATA}" XDG_CONFIG_HOME="${HOST_CONFIG}" \
            XDG_CACHE_HOME="${HOST_CACHE}" PATH="/usr/local/bin:/usr/bin:/bin" TERM=dumb skip_global_compinit=1 \
            WORKBENCH_USER_EXT_ENABLED=false WORKBENCH_CNF_LOG="${CNF_LOG}" \
            WORKBENCH_SHOW_FUNCTIONS="${SHOW_FUNCTIONS:-false}" \
            zsh -i -c "${cmd}" 2>&1 </dev/null
    else
        env -i HOME="${HOST_HOME}" XDG_DATA_HOME="${HOST_DATA}" XDG_CONFIG_HOME="${HOST_CONFIG}" \
            XDG_CACHE_HOME="${HOST_CACHE}" PATH="/usr/local/bin:/usr/bin:/bin" TERM=dumb \
            WORKBENCH_USER_EXT_ENABLED=false WORKBENCH_CNF_LOG="${CNF_LOG}" \
            WORKBENCH_SHOW_FUNCTIONS="${SHOW_FUNCTIONS:-false}" \
            bash --noprofile --rcfile "${rc}" -i -c "${cmd}" 2>&1 </dev/null
    fi
}

reset_run_state() {
    : > "${CNF_LOG}"
    rm -f "${MARKER}"
}

# shell_calls_handler <bash|zsh> — 0 when that shell runs the handler for a
# missing command. bash only does so from 4.0 (macOS's /bin/bash is 3.2, which
# prints "command not found" and calls nothing), so on 3.2 there is no
# handler to keep module code away from, and nothing for the loader to log.
# A real call is the probe, not a version number.
shell_calls_handler() {
    local sh="$1" probe_out
    if [[ "${sh}" == "zsh" ]]; then
        probe_out="$(env -i PATH="/usr/local/bin:/usr/bin:/bin" zsh -f -c 'command_not_found_handler() { echo CALLED; return 127; }; wb-cnf-probe-missing-command' 2>/dev/null)"
    else
        probe_out="$(env -i PATH="/usr/local/bin:/usr/bin:/bin" bash --norc -c 'command_not_found_handle() { echo CALLED; return 127; }; wb-cnf-probe-missing-command' 2>/dev/null)"
    fi
    [[ "${probe_out}" == *CALLED* ]]
}

# run_checks <bash|zsh> <handler-function-name> <handler-definition>
run_checks() {
    local sh="$1" handler_name="$2" handler_def="$3" rc out
    local calls_handler="true"
    shell_calls_handler "${sh}" || calls_handler="false"
    if [[ "${calls_handler}" == "false" ]]; then
        skip "${sh}: this shell never calls a command-not-found handler, so the checks that need a call are skipped"
    fi

    # ── Fixture: host handler present, module runs the missing tool. ──────
    cp "${WORK}/module-toplevel.sh" "${WORK}/cnftest.sh"
    rc="${WORK}/rc-with-handler-${sh}"
    write_rc "${rc}" "${handler_def}"
    reset_run_state
    # BEFORE is the handler's text as the host defined it, captured by a
    # throwaway shell that only defines it (no loader).
    local before after
    if [[ "${sh}" == "zsh" ]]; then
        before="$(zsh -f -c "${handler_def}; declare -f ${handler_name}")"
    else
        before="$(bash --norc -c "${handler_def}; declare -f ${handler_name}")"
    fi

    out="$(start_shell "${sh}" "${rc}" "declare -f ${handler_name}; ${MISSING_TOOL}-typo")"
    # The typo above is run at the prompt, after the loader finished.

    # The host's handler was not called while the shell started. The only
    #    marker line allowed is the typo, which is run after start-up.
    if ! grep -q "host-handler:${MISSING_TOOL}$" "${MARKER}" 2>/dev/null; then
        ok "${sh}: the host's handler is not called when module code runs a missing tool at start-up"
    else
        fail "${sh}: the host's handler was called for ${MISSING_TOOL} during start-up"
        cat "${MARKER}"
    fi

    # The guard recorded the name.
    if [[ "${calls_handler}" == "false" ]]; then
        :   # nothing calls the handler, so there is nothing to record
    elif grep -qx "${MISSING_TOOL}" "${CNF_LOG}"; then
        ok "${sh}: WORKBENCH_CNF_LOG records the missing tool's name"
    else
        fail "${sh}: WORKBENCH_CNF_LOG does not contain ${MISSING_TOOL}"
        cat "${CNF_LOG}"
    fi

    # The host's handler is exactly what it was, and works at the prompt.
    after="$(awk '/^(command_not_found_handl[a-z]*) \(\)/ { on = 1 } on { print } /^}/ { if (on) exit }' <<<"${out}")"
    if [[ -n "${after}" && "${after}" == "${before}" ]]; then
        ok "${sh}: after start-up the host's handler is exactly what it defined"
    else
        fail "${sh}: the host's handler changed during start-up"
        printf 'before:\n%s\nafter:\n%s\n' "${before}" "${after}"
    fi
    if [[ "${calls_handler}" == "false" ]]; then
        :   # the host's handler is never called by this shell
    elif grep -q "host-handler:${MISSING_TOOL}-typo" "${MARKER}" 2>/dev/null; then
        ok "${sh}: a missing command typed at the prompt still reaches the host's handler"
    else
        fail "${sh}: a typo at the prompt did not reach the host's handler"
        echo "${out}"
    fi

    # No host handler before means none after.
    rc="${WORK}/rc-no-handler-${sh}"
    write_rc "${rc}" ""
    reset_run_state
    out="$(start_shell "${sh}" "${rc}" "[[ -z \"\$(declare -f command_not_found_handle 2>/dev/null)\" && -z \"\$(declare -f command_not_found_handler 2>/dev/null)\" ]] && echo NO-HANDLER-AFTER || echo HANDLER-LEFT-BEHIND")"
    if grep -q 'NO-HANDLER-AFTER' <<<"${out}" \
        && { [[ "${calls_handler}" == "false" ]] || grep -qx "${MISSING_TOOL}" "${CNF_LOG}"; }; then
        ok "${sh}: with no host handler, none is left behind (and the guard still ran)"
    else
        fail "${sh}: a handler was left behind, or the guard did not run"
        echo "${out}"
    fi

    # A reload in the same shell keeps the host's handler.
    rc="${WORK}/rc-with-handler-${sh}"
    reset_run_state
    out="$(start_shell "${sh}" "${rc}" "source '${REPO_ROOT}/lib/loader.sh'; declare -f ${handler_name}; ${MISSING_TOOL}-typo")"
    after="$(awk '/^(command_not_found_handl[a-z]*) \(\)/ { on = 1 } on { print } /^}/ { if (on) exit }' <<<"${out}")"
    if [[ "${after}" == "${before}" ]] \
        && ! grep -q "host-handler:${MISSING_TOOL}$" "${MARKER}" 2>/dev/null \
        && { [[ "${calls_handler}" == "false" ]] || grep -q "host-handler:${MISSING_TOOL}-typo" "${MARKER}" 2>/dev/null; }; then
        ok "${sh}: after a reload the host's handler is unchanged and quiet during the reload"
    else
        fail "${sh}: reload changed the host's handler or called it during the reload"
        printf 'before:\n%s\nafter:\n%s\nmarker:\n' "${before}" "${after}"
        cat "${MARKER}" 2>/dev/null
    fi

    # An availability predicate that runs the missing tool, called by the
    # start-up summary. get-functions runs bin/wb as a child process, where
    # the host's handler does not exist (functions are not exported and the
    # child is not interactive), so the loader's guard around the call is a
    # second line of defence and the name is not expected in the log here.
    # What this pins is the visible outcome: the summary runs the predicate
    # and the host's handler stays silent.
    cp "${WORK}/module-predicate.sh" "${WORK}/cnftest.sh"
    rc="${WORK}/rc-with-handler-${sh}"
    reset_run_state
    out="$(SHOW_FUNCTIONS=true start_shell "${sh}" "${rc}" "echo STARTED")"
    if grep -q 'STARTED' <<<"${out}" \
        && grep -q "need tooling you don't have" <<<"${out}" \
        && ! grep -q "host-handler:${MISSING_TOOL}" "${MARKER}" 2>/dev/null; then
        ok "${sh}: the start-up summary runs a predicate that uses a missing tool without reaching the host's handler"
    else
        fail "${sh}: the summary did not run the predicate, or it reached the host's handler"
        echo "${out}"
        cat "${MARKER}" 2>/dev/null
    fi
}

run_checks bash command_not_found_handle "${HOST_HANDLER_BASH}"

if command -v zsh >/dev/null 2>&1; then
    run_checks zsh command_not_found_handler "${HOST_HANDLER_ZSH}"
else
    skip "zsh is not installed: the zsh half of the guard is not exercised here"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
