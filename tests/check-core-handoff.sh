#!/usr/bin/env bash
# tests/check-core-handoff.sh — docs/decisions-log.md D85.
#
# When a sync updates core, the rest of that sync runs on the new release:
# the old process execs the new snapshot's 'wb __sync-continue' for the
# modules after core, and core's convergence pass runs the new wb as a
# child, never the old process's own functions. A new release that predates
# '__sync-continue' (a pin back) gets the old in-process behaviour. Every
# sync also restates CORE_API_VERSION (D36) before rendering anything.
#
# Core's fixture snapshot carries a stub bin/wb that records how it was
# called — the real convergence machinery is tests/check-core-auto-apply.sh's.
# Section 8 runs a real copy of bin/wb through a 'current' link, as installed
# hosts do (D135).
#
# Core goes first whatever the module order (D154): the fixture has
# 'alphaco', which sorts before 'core', as ai, awsconfd, cloud and
# containers do on a real host. '__sync-continue' also picks up modules
# still held for a newer Core API that an older release synced before core.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# shellcheck disable=SC2015
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
WB="${REPO_ROOT}/bin/wb"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
# Snapshots are read-only (D120): unseal before deleting them.
trap 'chmod -R u+w "${WORK}" 2>/dev/null; rm -rf "${WORK}"' EXIT
export HOME="${WORK}/home"
export XDG_DATA_HOME="${WORK}/data"
export XDG_CONFIG_HOME="${WORK}/config"
mkdir -p "${HOME}"
CALLS="${WORK}/stub-calls"
export CALLS

# A stub 'ps' first on PATH, so the shell that "ran" wb is known: the real
# one depends on whatever started this suite.
STUB_BIN="${WORK}/stub-bin"
mkdir -p "${STUB_BIN}"
printf '#!/bin/sh\necho zsh\n' > "${STUB_BIN}/ps"
chmod +x "${STUB_BIN}/ps"
export PATH="${STUB_BIN}:${PATH}"

set --
# shellcheck source=bin/wb
source "${WB}" >"${WORK}/source.log" 2>&1
_wb_require sync/scheduler.sh
_workbench_scheduler_conf_set SCHEDULER_ENABLED true
_workbench_scheduler_conf_set RELEASE_COOLDOWN_DAYS 0
_workbench_ensure_version_file >/dev/null 2>&1

# In-process convergence, recorded — reached only when there's no new wb
# to hand to.
declare -a APPLY_CALLS=()
_wb_cmd_apply() { APPLY_CALLS+=("$*"); return 0; }

# stub_wb <knows-sync-continue:true|false> — core's bin/wb in the fixture.
stub_wb() {
    mkdir -p bin
    if [[ "$1" == "true" ]]; then
        cat > bin/wb <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "${CALLS}"
echo "${_WB_CALLING_SHELL_RC:-unset} $*" >> "${CALLS}.env"
case "${1:-}" in
    __sync-continue) exit 0 ;;
esac
EOF
    else
        cat > bin/wb <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "${CALLS}"
EOF
    fi
    chmod +x bin/wb
}

make_repo() {
    local src="$1" bare="$2" with_wb="$3"
    git init -q --bare "${bare}"
    git clone -q "${bare}" "${src}" 2>/dev/null
    (
        cd "${src}" || exit 1
        git config user.email t@t.com
        git config user.name Test
        echo "v1" > file.sh
        [[ "${with_wb}" == "true" ]] && stub_wb true
        cat > .dotfiles-sync.yml <<EOF
version: 1
branch: main
deploy:
  - src: file.sh
    dest: ~/.local/share/wb-handoff-test/$(basename "${src}").sh
    mode: link
EOF
        git add -A && git commit -q -m v1
        git branch -M main
        git push -q origin main
        git tag v1.0.0 && git push -q origin v1.0.0
    )
}
new_tag() {
    local src="$1" tag="$2" knows="${3:-}"
    (
        cd "${src}" || exit 1
        echo "${tag}" >> file.sh
        [[ -n "${knows}" ]] && stub_wb "${knows}"
        git add -A && git commit -q -m "${tag}"
        git tag "${tag}" && git push -q origin main "${tag}"
    )
}
setup_module() {
    mkdir -p "$(workbench_module_dir "$1")"
    cat > "$(workbench_module_conf_path "$1")" <<EOF
REPO_URL=$2
PRIVATE=true
TRACK_MODE=latest
REGISTERED=true
SYNC_ENABLED=true
ALLOW_HOOKS=false
EOF
    # These local repositories aren't official; trusted ones update themselves,
    # which is the behaviour this suite is about (D182).
    [[ "$1" == "core" ]] || workbench_module_conf_set "$1" TRUSTED_REPO "$(workbench_canonical_repo "$2")"
}

CORE_SRC="${WORK}/core-src"; WIDGET_SRC="${WORK}/widget-src"; ALPHA_SRC="${WORK}/alpha-src"
make_repo "${CORE_SRC}" "${WORK}/core.git" true
make_repo "${WIDGET_SRC}" "${WORK}/widget.git" false
make_repo "${ALPHA_SRC}" "${WORK}/alpha.git" false
setup_module core "${WORK}/core.git"
setup_module widgetco "${WORK}/widget.git"
setup_module alphaco "${WORK}/alpha.git"
workbench_sync_module core setup >"${WORK}/setup.log" 2>&1
workbench_sync_module widgetco setup >>"${WORK}/setup.log" 2>&1
workbench_sync_module alphaco setup >>"${WORK}/setup.log" 2>&1
sha() { workbench_module_conf_get "$1" RESOLVED_SHA ""; }

# ── 1. Nothing changed in core: no handoff, widgetco synced here. ──────────
: > "${CALLS}"
new_tag "${WIDGET_SRC}" v1.1.0
before_w="$(sha widgetco)"
( _wb_cmd_update "" ) >"${WORK}/1.log" 2>&1
[[ ! -s "${CALLS}" && "$(sha widgetco)" != "${before_w}" ]] \
    && ok "core unchanged: no handoff, the other modules sync in this process" \
    || { fail "core unchanged: calls '$(cat "${CALLS}")'"; cat "${WORK}/1.log"; }
core_line="$(grep -n 'core:' "${WORK}/1.log" | head -n 1 | cut -d: -f1)"
alpha_line="$(grep -n 'alphaco:' "${WORK}/1.log" | head -n 1 | cut -d: -f1)"
[[ -n "${core_line}" && -n "${alpha_line}" && "${core_line}" -lt "${alpha_line}" ]] \
    && ok "core syncs before a module whose name sorts ahead of it" \
    || { fail "sync order: core at line '${core_line}', alphaco at '${alpha_line}'"; cat "${WORK}/1.log"; }

# ── 2. Core changed on 'wb update': the rest goes to the new wb. ───────────
: > "${CALLS}"
before_c="$(sha core)"
before_w="$(sha widgetco)"
before_a="$(sha alphaco)"
new_tag "${CORE_SRC}" v1.1.0
new_tag "${WIDGET_SRC}" v1.2.0
new_tag "${ALPHA_SRC}" v1.1.0
( _wb_cmd_update "" ) >"${WORK}/2.log" 2>&1
[[ "$(cat "${CALLS}")" == "__sync-continue manual ${before_c} alphaco widgetco" ]] \
    && ok "core changed: 'wb update' hands every other module to the new release's wb, including one that sorts before core" \
    || { fail "handoff call: '$(cat "${CALLS}")'"; cat "${WORK}/2.log"; }
[[ "$(sha widgetco)" == "${before_w}" && "$(sha alphaco)" == "${before_a}" ]] \
    && ok "the old process doesn't sync the modules it handed off" \
    || fail "the old process synced widgetco or alphaco"
grep -q "continuing with its new release" "${WORK}/2.log" \
    && ok "the handoff is logged" || fail "no handoff log line"

# ── 3. Same from the timer, with reason scheduled. ─────────────────────────
: > "${CALLS}"
before_c="$(sha core)"
new_tag "${CORE_SRC}" v1.2.0
rm -f "$(_wb_cadence_state_file)"
( _wb_cmd_sync run-if-due ) >"${WORK}/3.log" 2>&1
[[ "$(cat "${CALLS}")" == "__sync-continue scheduled ${before_c} alphaco widgetco" ]] \
    && ok "'wb sync run-if-due' hands off with reason scheduled" \
    || { fail "scheduled handoff: '$(cat "${CALLS}")'"; cat "${WORK}/3.log"; }

# ── 4. 'wb update core': convergence runs the new wb, not this process. ───
: > "${CALLS}"; APPLY_CALLS=()
new_tag "${CORE_SRC}" v1.3.0
_wb_cmd_update core >"${WORK}/4.log" 2>&1
[[ "$(cat "${CALLS}")" == "apply" ]] \
    && ok "core's convergence pass runs the new release's 'wb apply'" \
    || { fail "convergence call: '$(cat "${CALLS}")'"; cat "${WORK}/4.log"; }
[[ "${#APPLY_CALLS[@]}" -eq 0 ]] \
    && ok "...and not this process's own apply" || fail "in-process apply ran: ${APPLY_CALLS[*]}"

# ── 4b. The child's $PPID is this process, so the shell is named here (D114).
# shellcheck disable=SC2088  # a literal '~': the rc name is display text
[[ "$(tail -n 1 "${CALLS}.env")" == "~/.zshrc apply" ]] \
    && ok "the child 'wb apply' is told which shell ran the command, as a prefix assignment" \
    || fail "child environment: '$(tail -n 1 "${CALLS}.env")'"
[[ -z "${_WB_CALLING_SHELL_RC+x}" ]] \
    && ok "...and the variable doesn't leak into this shell" \
    || fail "_WB_CALLING_SHELL_RC leaked: '${_WB_CALLING_SHELL_RC}'"

# ── 5. A new release without '__sync-continue': old behaviour. ─────────────
: > "${CALLS}"; APPLY_CALLS=()
before_w="$(sha widgetco)"
new_tag "${CORE_SRC}" v1.4.0 false
new_tag "${WIDGET_SRC}" v1.3.0
_wb_cmd_update "" >"${WORK}/5.log" 2>&1
[[ ! -s "${CALLS}" && "$(sha widgetco)" != "${before_w}" && "${#APPLY_CALLS[@]}" -eq 1 ]] \
    && ok "a release without '__sync-continue': no handoff, everything synced and converged here" \
    || { fail "pin-back: calls '$(cat "${CALLS}")', apply ${#APPLY_CALLS[@]}"; cat "${WORK}/5.log"; }

# ── 6. __sync-continue itself: syncs what it's given, then converges. ──────
APPLY_CALLS=()
before_w="$(sha widgetco)"
new_tag "${WIDGET_SRC}" v1.4.0
_wb_cmd_sync_continue manual "0000000" widgetco >"${WORK}/6.log" 2>&1
[[ "$(sha widgetco)" != "${before_w}" && "${#APPLY_CALLS[@]}" -eq 1 && "${APPLY_CALLS[0]}" != *"--skip-ansible"* ]] \
    && ok "'wb __sync-continue manual': syncs the given modules, then runs core's convergence" \
    || { fail "__sync-continue: apply ${#APPLY_CALLS[@]} '${APPLY_CALLS[*]-}'"; cat "${WORK}/6.log"; }
APPLY_CALLS=()
_wb_cmd_sync_continue scheduled "0000000" widgetco >"${WORK}/6b.log" 2>&1
[[ "${#APPLY_CALLS[@]}" -eq 1 && "${APPLY_CALLS[0]}" == *"--skip-ansible"* ]] \
    && ok "'wb __sync-continue scheduled' converges unattended (--skip-ansible)" \
    || fail "__sync-continue scheduled: '${APPLY_CALLS[*]-}'"

# ── 7. A sync restates CORE_API_VERSION before rendering anything. ────────
_workbench_version_set_var CORE_API_VERSION 1.0
_wb_cmd_update "" >"${WORK}/7.log" 2>&1
[[ "$(_workbench_core_api_version)" == "${_WB_CORE_API_VERSION_CURRENT}" ]] \
    && ok "'wb update' sets CORE_API_VERSION to what the running code provides" \
    || fail "CORE_API_VERSION is $(_workbench_core_api_version)"

# ── 7b. __sync-continue picks up a held module it wasn't given (D154). ────
# An older release synced alphaco before core and the gate held it; that
# release passes only the modules after core.
before_a="$(sha alphaco)"
new_tag "${ALPHA_SRC}" v1.2.0
workbench_module_conf_set alphaco HELD_CORE_API ">=99.0"
_wb_cmd_sync_continue manual "0000000" widgetco >"${WORK}/7b.log" 2>&1
[[ "$(sha alphaco)" != "${before_a}" && -z "$(workbench_module_conf_get alphaco HELD_CORE_API "")" ]] \
    && ok "'wb __sync-continue' also syncs a held module it wasn't given, and clears the hold" \
    || { fail "held alphaco: sha $(sha alphaco), HELD_CORE_API '$(workbench_module_conf_get alphaco HELD_CORE_API "")'"; cat "${WORK}/7b.log"; }

# ── 7c. ...but not one whose sync is off. ─────────────────────────────────
before_a="$(sha alphaco)"
new_tag "${ALPHA_SRC}" v1.3.0
workbench_module_conf_set alphaco HELD_CORE_API ">=99.0"
workbench_module_conf_set alphaco SYNC_ENABLED false
_wb_cmd_sync_continue manual "0000000" widgetco >"${WORK}/7c.log" 2>&1
[[ "$(sha alphaco)" == "${before_a}" ]] \
    && ok "'wb __sync-continue' leaves a held module alone when its sync is off" \
    || fail "alphaco synced with its sync off"
workbench_module_conf_set alphaco SYNC_ENABLED true
workbench_module_conf_set alphaco HELD_CORE_API ""

# ── 8. Through a 'current' link, the way an installed host runs (D135). ────
# ~/.local/bin/wb points at <core>/current/bin/wb, so a running wb's WB_ROOT is
# the logical <core>/current. Core's sync swaps that link to the new snapshot,
# and a comparison against WB_ROOT afterwards saw the new snapshot on both
# sides: the handoff never fired and the old release synced everything else.
# Sections 1-7 run bin/wb from the repo, which has no such link, so they never
# saw it. Here a real copy of this checkout is the running release, started
# through the link, in a host of its own.
LINKED="${WORK}/linked"
mkdir -p "${LINKED}/home/.local/bin"
# install_real_release — the running release: a real copy of this checkout in
# place of whatever snapshot core's 'current' points at, the way bootstrap
# leaves it. Uses the caller's XDG_DATA_HOME.
install_real_release() {
    local snap
    snap="$(builtin cd -P -- "$(workbench_module_current_dir core)" && pwd -P)"
    chmod -R u+w "${snap}"
    find "${snap}" -mindepth 1 -delete
    (cd "${REPO_ROOT}" && tar --exclude=.git -cf - .) | (cd "${snap}" && tar -xf -)
}
LINK_ENV=(HOME="${LINKED}/home" XDG_DATA_HOME="${LINKED}/data" XDG_CONFIG_HOME="${LINKED}/config" CALLS="${LINKED}/calls")
(
    export HOME="${LINKED}/home" XDG_DATA_HOME="${LINKED}/data" XDG_CONFIG_HOME="${LINKED}/config"
    make_repo "${LINKED}/core-src" "${LINKED}/core.git" true
    make_repo "${LINKED}/widget-src" "${LINKED}/widget.git" false
    make_repo "${LINKED}/alpha-src" "${LINKED}/alpha.git" false
    setup_module core "${LINKED}/core.git"
    setup_module widgetco "${LINKED}/widget.git"
    setup_module alphaco "${LINKED}/alpha.git"
    _workbench_ensure_version_file
    _workbench_scheduler_conf_set SCHEDULER_ENABLED true
    _workbench_scheduler_conf_set RELEASE_COOLDOWN_DAYS 0
    workbench_sync_module core setup
    workbench_sync_module widgetco setup
    workbench_sync_module alphaco setup
    install_real_release
    ln -s "$(workbench_module_current_dir core)/bin/wb" "${HOME}/.local/bin/wb"
) >"${LINKED}/setup.log" 2>&1
sha_in_linked() { XDG_DATA_HOME="${LINKED}/data" workbench_module_conf_get "$1" RESOLVED_SHA ""; }

new_tag "${LINKED}/core-src" v1.1.0
new_tag "${LINKED}/widget-src" v1.1.0
before_c="$(sha_in_linked core)"
before_w="$(sha_in_linked widgetco)"
: > "${LINKED}/calls"
env "${LINK_ENV[@]}" PATH="${PATH}" "${LINKED}/home/.local/bin/wb" update >"${LINKED}/8.log" 2>&1
rc=$?
[[ "$(sha_in_linked core)" != "${before_c}" ]] \
    && ok "through the link: core was updated to the new release" \
    || { fail "through the link: core didn't update"; cat "${LINKED}/8.log" "${LINKED}/setup.log"; }
[[ "$(cat "${LINKED}/calls")" == "__sync-continue manual ${before_c} alphaco widgetco" ]] \
    && ok "through the link: 'wb update' hands the remaining modules to the new release's wb" \
    || { fail "through the link: handoff call '$(cat "${LINKED}/calls")' (rc ${rc})"; cat "${LINKED}/8.log"; }
[[ "$(sha_in_linked widgetco)" == "${before_w}" ]] \
    && ok "through the link: the old process left the handed-off modules alone" \
    || fail "through the link: the old process synced widgetco itself"
grep -q "continuing with its new release" "${LINKED}/8.log" \
    && ok "through the link: the handoff is logged" || fail "through the link: no handoff log line"

# 'wb update core' ends with core's convergence pass, which runs the new wb the
# same way, off the same comparison. The release that is running is the real
# one again, since the update above left the stub in 'current'.
XDG_DATA_HOME="${LINKED}/data" install_real_release
: > "${LINKED}/calls"
new_tag "${LINKED}/core-src" v1.2.0
env "${LINK_ENV[@]}" PATH="${PATH}" "${LINKED}/home/.local/bin/wb" update core >"${LINKED}/8b.log" 2>&1
[[ "$(cat "${LINKED}/calls")" == "apply" ]] \
    && ok "through the link: core's convergence pass runs the new release's 'wb apply'" \
    || { fail "through the link: convergence call '$(cat "${LINKED}/calls")'"; cat "${LINKED}/8b.log"; }

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
