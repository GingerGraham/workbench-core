#!/usr/bin/env bash
# tests/check-module-trust.sh — D182: a module that isn't official is
# accepted once, updates only by name until trusted, and never gains a hook
# or runs a changed one without somebody saying yes.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
WB="${REPO_ROOT}/bin/wb"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'chmod -R u+w "${WORK}" 2>/dev/null; rm -rf "${WORK}"' EXIT
export XDG_DATA_HOME="${WORK}/data" XDG_CONFIG_HOME="${WORK}/config" HOME="${WORK}/home"
mkdir -p "${HOME}"
# shellcheck source=lib/sync/state.sh
source "${REPO_ROOT}/lib/sync/state.sh"

SRC="${WORK}/src"
mkdir -p "${SRC}/shell" "${SRC}/hooks"
git init -q -b main "${SRC}"
git -C "${SRC}" config user.email t@t.com
git -C "${SRC}" config user.name Test
manifest() {   # [hook]
    printf 'version: 2\ncore_api: ">=1.0 <2.0"\nregister:\n  shell:\n    - src: shell/x.sh\n'
    [[ "${1:-}" == "hook" ]] && printf 'hooks:\n  post_deploy:\n    command: ["hooks/p.sh"]\n'
    return 0
}
release() {   # <version> [hook]
    manifest "${2:-}" > "${SRC}/workbench.yml"
    echo "trust_fixture() { echo $1; }" > "${SRC}/shell/x.sh"
    printf '#!/usr/bin/env bash\necho %s >> "%s/hook-ran"\n' "$1" "${WORK}" > "${SRC}/hooks/p.sh"
    git -C "${SRC}" add -A
    git -C "${SRC}" commit -q -m "$1"
    git -C "${SRC}" tag "$1"
}
# setsid: no controlling terminal, so /dev/tty can't be opened. macOS has no
# setsid; there the suite relies on CI having no terminal.
run() {
    if command -v setsid >/dev/null 2>&1; then
        setsid -w bash "${WB}" "$@" </dev/null 2>&1
    else
        bash "${WB}" "$@" </dev/null 2>&1
    fi
}
on() { workbench_module_conf_get demo TRACK_REF ""; }

release v1.0.0
out="$(run add demo "file://${SRC}" --private)"
if [[ "${out}" == *"--accept-third-party"* && ! -d "$(workbench_module_dir demo)" ]]; then
    ok "add without a terminal or the flag: refused, nothing left behind"
else
    fail "add without the flag: ${out}"
fi

run add demo "file://${SRC}" --private --accept-third-party >/dev/null
if [[ "$(on)" == "v1.0.0" ]]; then ok "add with the flag: installed"; else fail "add with the flag: on '$(on)'"; fi

release v1.1.0
out="$(run update)"
if [[ "$(on)" == "v1.0.0" && "${out}" == *"demo v1.1.0 is available"* ]]; then
    ok "bare update: left alone, newer version named"
else
    fail "bare update: on '$(on)': ${out}"
fi
out="$(run status)"
if [[ "${out}" == *"demo v1.1.0 is available"* ]]; then ok "status shows the waiting update"; else fail "status: ${out}"; fi

run update demo >/dev/null
if [[ "$(on)" == "v1.1.0" && ! -e "$(workbench_module_dir demo)/update.available" ]]; then
    ok "named update: adopted, notice cleared"
else
    fail "named update: on '$(on)'"
fi

release v1.2.0 hook
out="$(run update demo)"
if [[ "$(on)" == "v1.1.0" && "${out}" == *"adds things the current version doesn't have"* ]]; then
    ok "an update that adds a hook waits for a terminal"
else
    fail "update adding a hook: on '$(on)': ${out}"
fi

out="$(run trust demo)"
if [[ "${out}" == *"--yes"* && -z "$(workbench_module_conf_get demo TRUSTED_REPO "")" ]]; then
    ok "trust without a terminal needs --yes"
else
    fail "trust without --yes: ${out}"
fi
run trust demo --yes >/dev/null
workbench_module_conf_set demo ALLOW_HOOKS true
run update >/dev/null
if [[ "$(on)" == "v1.2.0" ]]; then ok "trusted: a bare update adopts"; else fail "trusted: on '$(on)'"; fi
if [[ ! -e "${WORK}/hook-ran" && "$(workbench_module_conf_get demo HOOKS_PENDING "")" == "true" ]]; then
    ok "trusted, no terminal: the new hook is left pending"
else
    fail "trusted, no terminal: hook ran, or isn't pending"
fi

workbench_module_conf_set demo REPO_URL "file://${WORK}/elsewhere"
if [[ "$(run trust | awk '$1 == "demo" { print $2 }')" == "third-party" ]]; then
    ok "trust doesn't follow the module to another repository"
else
    fail "still trusted after its url changed"
fi
workbench_module_conf_set demo REPO_URL "file://${SRC}"
run trust --revoke demo >/dev/null
release v1.3.0 hook
run update >/dev/null
if [[ "$(on)" == "v1.2.0" ]]; then ok "revoked: a bare update leaves it alone again"; else fail "revoked: on '$(on)'"; fi

# ── From a terminal: the add question, and the update question ──────────────
# Needs a pty; SKIP where script(1) isn't installed.
if command -v script >/dev/null 2>&1; then
    SRC2="${WORK}/src2"
    mkdir -p "${SRC2}/shell" "${SRC2}/hooks"
    git init -q -b main "${SRC2}"
    git -C "${SRC2}" config user.email t@t.com
    git -C "${SRC2}" config user.name Test
    release2() {   # <version> [hook]
        manifest "${2:-}" > "${SRC2}/workbench.yml"
        echo "ask_fixture() { echo $1; }" > "${SRC2}/shell/x.sh"
        printf '#!/usr/bin/env bash\necho %s >> "%s/hook-ran"\n' "$1" "${WORK}" > "${SRC2}/hooks/p.sh"
        git -C "${SRC2}" add -A
        git -C "${SRC2}" commit -q -m "$1"
        git -C "${SRC2}" tag "$1"
    }
    # <answers> <wb args...> — the answers are typed at a pseudo-terminal.
    run_tty() {
        local answers="$1" cmd done_flag="${WORK}/pty.done" n=0
        shift
        rm -f "${done_flag}"
        cmd="echo | $(printf '%q ' bash "${WB}" "$@"); rc=\$?; touch $(printf '%q' "${done_flag}"); exit \${rc}"
        {
            printf '%b' "${answers}"
            while [[ ! -e "${done_flag}" && "${n}" -lt 600 ]]; do sleep 0.1; n=$((n + 1)); done
        } | if script --version 2>/dev/null | grep -q util-linux; then
            script -qec "${cmd}" /dev/null
        else
            script -q /dev/null bash -c "${cmd}"
        fi 2>&1
    }
    on2() { workbench_module_conf_get asked TRACK_REF ""; }

    release2 v1.0.0
    out="$(run_tty 'n\n' add asked "file://${SRC2}" --private)"
    if [[ "${out}" == *"is not a workbench module"* && "${out}" == *"was not added"* && ! -d "$(workbench_module_dir asked)" ]]; then
        ok "add from a terminal, answer n: nothing registered, nothing left behind"
    else
        fail "add, answer n: ${out}"
    fi

    out="$(run_tty 'y\n' add asked "file://${SRC2}" --private)"
    if [[ "$(on2)" == "v1.0.0" ]]; then ok "add from a terminal, answer y: installed"; else fail "add, answer y: on '$(on2)': ${out}"; fi

    release2 v1.1.0 hook
    out="$(run_tty 'n\n' update asked)"
    if [[ "$(on2)" == "v1.0.0" && "${out}" == *"adds"* ]]; then
        ok "update that adds a hook, answer n: stays on the old version"
    else
        fail "update, answer n: on '$(on2)': ${out}"
    fi

    out="$(run_tty 'y\n' update asked)"
    if [[ "$(on2)" == "v1.1.0" ]]; then ok "update that adds a hook, answer y: adopted"; else fail "update, answer y: on '$(on2)': ${out}"; fi

    # An add that never got its answer, because the fetch failed. The question
    # is still open, whichever command comes next.
    mv "${SRC2}" "${SRC2}.away"
    run_tty 'n\n' add late "file://${SRC2}" --private >/dev/null
    mv "${SRC2}.away" "${SRC2}"
    late() { workbench_module_conf_get late RESOLVED_SHA ""; }
    out="$(run update late)"
    if [[ -z "$(late)" && "${out}" == *"nobody has said yes"* ]]; then
        ok "add whose fetch failed, then update without a terminal: not installed"
    else
        fail "unanswered add, update without a terminal: on '$(late)': ${out}"
    fi
    out="$(run_tty 'n\n' update late)"
    if [[ -z "$(late)" && "${out}" == *"is not a workbench module"* ]]; then
        ok "the same from a terminal, answer n: asked, not installed"
    else
        fail "unanswered add, answer n: on '$(late)': ${out}"
    fi
    run_tty 'y\n' update late >/dev/null
    if [[ -n "$(late)" ]]; then ok "answer y: installed"; else fail "unanswered add, answer y: not installed"; fi
    release2 v1.2.0 hook
    out="$(run update late)"
    if [[ "$(workbench_module_conf_get late TRACK_REF "")" == "v1.2.0" ]]; then
        ok "once answered, the next update doesn't ask again"
    else
        fail "asked again after a yes: ${out}"
    fi
else
    echo "SKIP: script(1) not installed — can't attach a pty for the terminal checks."
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
