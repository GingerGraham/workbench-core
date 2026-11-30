#!/usr/bin/env bash
# tests/check-core-api-gate.sh — docs/decisions-log.md D91 acceptance check.
#
# The core_api gate runs before the snapshot swap. A module release that
# needs a newer Core API than this host's leaves the module on its current
# release — current symlink, RESOLVED_SHA and register.list untouched —
# records HELD_CORE_API, and is adopted once the host's Core API satisfies
# it. The render-time check (wb apply) refuses without truncating the
# existing list.
#
# 'wb update' and 'wb apply' restate CORE_API_VERSION from the running
# release before anything else (D36/D85), which would overwrite a faked
# value. So this suite fakes the running API in the version file and calls
# the engine directly: workbench_sync_module for a sync, and
# _wb_converge_module_registrations — the step 'wb apply' renders the lists
# with — for the apply case.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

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
export XDG_CACHE_HOME="${WORK}/cache"
mkdir -p "${HOME}"

WB="${REPO_ROOT}/bin/wb"
# shellcheck source=bin/wb
source "${WB}" >"${WORK}/source.log" 2>&1
_wb_require modules/add.sh modules/track.sh
_workbench_ensure_version_file

REAL_API="$(_workbench_core_api_version)"

# fake_api <X.Y> — set the running Core API this process reads.
fake_api() {
    _workbench_version_set_var CORE_API_VERSION "$1"
}

SRC="${WORK}/src-gate"
BARE="${WORK}/gate.git"
mkdir -p "${SRC}"
git init -q --bare "${BARE}"
git clone -q "${BARE}" "${SRC}" 2>/dev/null

# write_release <core_api> <tag> — commit a release declaring <core_api>.
write_release() {
    local core_api="$1" tag="$2"
    (
        cd "${SRC}" || exit 1
        git config user.email t@t.com
        git config user.name Test
        mkdir -p shell
        printf 'gate-fn() { echo %s; }\n' "${tag}" > shell/gate.sh
        cat > .dotfiles-sync.yml <<EOF
version: 1
branch: main
core_api: "${core_api}"
register:
  shell:
    - src: shell/gate.sh
      tier: tools
EOF
        git add -A && git commit -q -m "${tag}"
        git branch -M main
        git push -q origin main
        git tag "${tag}" && git push -q origin "${tag}"
    )
}

MOD_DIR="${XDG_DATA_HOME}/workbench/modules/gate-mod"
REGLIST="${MOD_DIR}/register.list"

# ── Release 1: supported. ───────────────────────────────────────────────────
write_release ">=1.0 <2.0" v1.0.0
workbench_cmd_add gate-mod "${BARE}" --private >"${WORK}/add.log" 2>&1
# 'wb add' stages; the next sync completes the cycle and renders the lists.
workbench_sync_module gate-mod manual >"${WORK}/sync1.log" 2>&1

if [[ -s "${REGLIST}" ]]; then
    ok "release 1 (core_api >=1.0 <2.0) is adopted and register.list is rendered"
else
    fail "release 1 was not adopted"
    cat "${WORK}/add.log" "${WORK}/sync1.log"
fi

current_before="$(readlink "${MOD_DIR}/current")"
sha_before="$(workbench_module_conf_get gate-mod RESOLVED_SHA "")"
reglist_before="$(cat "${REGLIST}")"

# ── Release 2: needs Core API 9. ────────────────────────────────────────────
write_release ">=9.0 <10.0" v2.0.0

workbench_sync_module gate-mod manual >"${WORK}/sync2.log" 2>&1
sync2_rc=$?

if [[ "${sync2_rc}" -ne 0 ]] && grep -q "needs Core API '>=9.0 <10.0', this host has ${REAL_API}" "${WORK}/sync2.log"; then
    ok "sync of release 2 returns non-zero and logs the 'needs Core API' line"
else
    fail "sync of release 2: rc=${sync2_rc}, or no 'needs Core API' line"
    cat "${WORK}/sync2.log"
fi

if [[ "$(readlink "${MOD_DIR}/current")" == "${current_before}" ]]; then
    ok "the current symlink is unchanged"
else
    fail "the current symlink moved to $(readlink "${MOD_DIR}/current")"
fi

if [[ "$(workbench_module_conf_get gate-mod RESOLVED_SHA "")" == "${sha_before}" ]]; then
    ok "RESOLVED_SHA is unchanged"
else
    fail "RESOLVED_SHA advanced past the refused release"
fi

if [[ -s "${REGLIST}" && "$(cat "${REGLIST}")" == "${reglist_before}" ]]; then
    ok "register.list is unchanged and non-empty"
else
    fail "register.list changed or was emptied"
    cat "${REGLIST}"
fi

if [[ "$(workbench_module_conf_get gate-mod HELD_CORE_API "")" == ">=9.0 <10.0" ]]; then
    ok "HELD_CORE_API records '>=9.0 <10.0'"
else
    fail "HELD_CORE_API is '$(workbench_module_conf_get gate-mod HELD_CORE_API "")'"
fi

STATUS_OUT="$(_wb_cmd_status 2>&1)"
if printf '%s\n' "${STATUS_OUT}" | grep -q "gate-mod held: needs Core API >=9.0 <10.0 — run 'wb update core'"; then
    ok "'wb status' shows the held line"
else
    fail "'wb status' does not show the held line"
    printf '%s\n' "${STATUS_OUT}"
fi

# ── D138: 'wb status' starts with the Core API level, and judges modules
#    against the running value, not the version file. ───────────────────────
RUNNING_API="${_WB_CORE_API_VERSION_CURRENT}"
RELEASE_NOW="$(_workbench_release_version)"

if [[ "$(printf '%s\n' "${STATUS_OUT}" | head -n1)" == "workbench-core ${RELEASE_NOW}, Core API ${RUNNING_API}" ]]; then
    ok "'wb status' starts with 'workbench-core ${RELEASE_NOW}, Core API ${RUNNING_API}'"
else
    fail "'wb status' first line is '$(printf '%s\n' "${STATUS_OUT}" | head -n1)'"
fi
if printf '%s\n' "${STATUS_OUT}" | grep -q 'still records'; then
    fail "'wb status' printed a drift line while the version file is current"
else
    ok "'wb status' prints no drift line when the version file matches the running level"
fi

# The version file lags the running code (what D135 fixed on the sync side).
# gate-mod's current release declares ">=1.0 <2.0": the running level meets
# it, the faked file value does not.
fake_api 0.5
STATUS_STALE="$(_wb_cmd_status 2>&1)"
if printf '%s\n' "${STATUS_STALE}" | grep -qF "  the version file still records Core API 0.5; the next 'wb update' or 'wb apply' rewrites it"; then
    ok "'wb status' reports a version file that lags the running level"
else
    fail "'wb status' did not report the lagging version file"
    printf '%s\n' "${STATUS_STALE}"
fi
if [[ "$(printf '%s\n' "${STATUS_STALE}" | head -n1)" == "workbench-core ${RELEASE_NOW}, Core API ${RUNNING_API}" ]]; then
    ok "'wb status' still shows the running level, not the file's, when they differ"
else
    fail "'wb status' header followed the version file: '$(printf '%s\n' "${STATUS_STALE}" | head -n1)'"
fi
if printf '%s\n' "${STATUS_STALE}" | grep -q 'gate-mod: this version needs Core API'; then
    fail "'wb status' judged gate-mod against the stale file value (D108 must use the running level)"
    printf '%s\n' "${STATUS_STALE}"
else
    ok "'wb status' D108 check uses the running level: no 'may not work' line for gate-mod"
fi
if [[ "$(_workbench_core_api_version)" == "0.5" ]]; then
    ok "'wb status' left the version file as it was (read-only)"
else
    fail "'wb status' rewrote the version file to $(_workbench_core_api_version)"
fi
fake_api "${REAL_API}"

# ── Host core now supports it: the next sync adopts and clears the hold. ────
fake_api 9.0
workbench_sync_module gate-mod manual >"${WORK}/sync3.log" 2>&1
sync3_rc=$?

if [[ "${sync3_rc}" -eq 0 && "$(workbench_module_conf_get gate-mod RESOLVED_SHA "")" != "${sha_before}" ]] \
    && grep -q 'v2.0.0' "${MOD_DIR}/current/shell/gate.sh"; then
    ok "with Core API 9.0 the next sync adopts release 2"
else
    fail "release 2 was not adopted with Core API 9.0 (rc=${sync3_rc})"
    cat "${WORK}/sync3.log"
fi

if [[ -z "$(workbench_module_conf_get gate-mod HELD_CORE_API "")" ]]; then
    ok "adoption clears HELD_CORE_API"
else
    fail "HELD_CORE_API was not cleared on adoption"
fi

# ── wb apply's render with the API back below the floor: no truncation. ─────
reglist_adopted="$(cat "${REGLIST}")"
fake_api "${REAL_API}"
_wb_converge_module_registrations >"${WORK}/apply.log" 2>&1

if [[ -s "${REGLIST}" && "$(cat "${REGLIST}")" == "${reglist_adopted}" ]] \
    && grep -q 'refusing to register its shell content' "${WORK}/apply.log"; then
    ok "the render-time check refuses and leaves register.list as it was (no truncation)"
else
    fail "the render-time refusal emptied or changed register.list"
    cat "${WORK}/apply.log"
    cat "${REGLIST}"
fi

# ── 'wb add' and 'wb track' restate the Core API before they gate (D135). ──
# 'wb update' and 'wb apply' always did (D36). 'wb add' and 'wb track' went
# straight to the engine, so they checked the gate against whatever an earlier
# release had left in the version file: a host that reached a new core through
# a sync run by older code still said 1.13 and was refused a module that needs
# what the running release provides. Unlike the cases above, these call the
# command functions themselves, with the version file left stale.
CURRENT_API="${_WB_CORE_API_VERSION_CURRENT}"
NEEDS_CURRENT=">=${CURRENT_API} <2.0"
SAVED_SRC="${SRC}"; SAVED_BARE="${BARE}"
SRC="${WORK}/src-restate"
BARE="${WORK}/restate.git"
mkdir -p "${SRC}"
git init -q --bare "${BARE}"
git clone -q "${BARE}" "${SRC}" 2>/dev/null
RESTATE_DIR="${XDG_DATA_HOME}/workbench/modules/restate-mod"

write_release "${NEEDS_CURRENT}" v1.0.0
fake_api 1.0
workbench_cmd_add restate-mod "${BARE}" --private >"${WORK}/restate-add.log" 2>&1
workbench_sync_module restate-mod manual >"${WORK}/restate-sync.log" 2>&1

if [[ "$(_workbench_core_api_version)" == "${CURRENT_API}" ]]; then
    ok "'wb add' restates a stale version file (1.0 -> ${CURRENT_API}) before syncing"
else
    fail "'wb add' left CORE_API_VERSION at $(_workbench_core_api_version)"
fi
if [[ -z "$(workbench_module_conf_get restate-mod HELD_CORE_API "")" && -s "${RESTATE_DIR}/register.list" ]]; then
    ok "'wb add' adopts a module that needs ${NEEDS_CURRENT}, not held on the stale value"
else
    fail "'wb add' held restate-mod: HELD_CORE_API='$(workbench_module_conf_get restate-mod HELD_CORE_API "")'"
    cat "${WORK}/restate-add.log"
fi

write_release "${NEEDS_CURRENT}" v2.0.0
restate_sha_before="$(workbench_module_conf_get restate-mod RESOLVED_SHA "")"
fake_api 1.0
workbench_cmd_track restate-mod --tag v2.0.0 >"${WORK}/restate-track.log" 2>&1
if [[ "$(_workbench_core_api_version)" == "${CURRENT_API}" ]]; then
    ok "'wb track' restates a stale version file before syncing"
else
    fail "'wb track' left CORE_API_VERSION at $(_workbench_core_api_version)"
fi
if [[ -z "$(workbench_module_conf_get restate-mod HELD_CORE_API "")" \
    && "$(workbench_module_conf_get restate-mod RESOLVED_SHA "")" != "${restate_sha_before}" ]] \
    && grep -q 'v2.0.0' "${RESTATE_DIR}/current/shell/gate.sh"; then
    ok "'wb track' moves the module to a release that needs ${NEEDS_CURRENT}"
else
    fail "'wb track' didn't adopt v2.0.0"
    cat "${WORK}/restate-track.log"
fi
SRC="${SAVED_SRC}"; BARE="${SAVED_BARE}"

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
