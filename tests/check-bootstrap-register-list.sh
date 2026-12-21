#!/usr/bin/env bash
# tests/check-bootstrap-register-list.sh — baseline-completion brief §Phase 1
# acceptance check.
#
# Reproduces the confirmed regression exactly: a `bootstrap.sh`-driven
# install registers core (REGISTERED=true, SYNC_ENABLED=true, a real
# `current` snapshot) WITHOUT ever calling `workbench_render_register_list`
# — that only ever happened inside `_wb_bootstrap_core_module`'s
# non-early-return body, which a bootstrap.sh-driven install never reaches,
# because bootstrap.sh already did the registering itself. Before the fix,
# `bin/wb install` reported full success while `register.list` stayed
# entirely absent and none of core's own shell content ever reached a real
# shell, with no warning anywhere. This test builds that exact precondition
# by hand (rather than re-driving the real bootstrap.sh network path, which
# tests/check-bootstrap.sh already covers) and asserts the fix: register.list
# gets rendered unconditionally, core's functions become callable in a real
# new shell, a second no-op `wb apply` still leaves it correctly populated,
# and `wb status` loudly flags a module whose declared register content
# never made it into register.list.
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
source "${WB}" >/tmp/wb-bootstrap-reglist-source.log 2>&1

MODULE_DIR="${XDG_DATA_HOME}/workbench/modules/core"
REGLIST="${MODULE_DIR}/register.list"

# ── Build the exact bootstrap.sh-driven precondition ────────────────────────
# bootstrap.sh fetches real content into snapshots/<ref-slug>-<shortsha>/ and
# swaps `current` to point at it directly — a symlink straight at this real
# checkout reproduces that shape without a network fetch (the fetch mechanics
# themselves are tests/check-bootstrap.sh's job, not this test's).
mkdir -p "${MODULE_DIR}/snapshots"
SNAPSHOT_DIR="${MODULE_DIR}/snapshots/main-0000000"
ln -s "${REPO_ROOT}" "${SNAPSHOT_DIR}"
# distribution/snapshot.sh is lazy-loaded now (docs/decisions-log.md D65) —
# require it explicitly before calling workbench_snapshot_swap directly,
# the same way workbench_sync_module itself does.
_wb_require distribution/snapshot.sh
workbench_snapshot_swap core "${SNAPSHOT_DIR}"

workbench_module_conf_set core REPO_URL "https://github.com/GingerGraham/workbench-core.git"
workbench_module_conf_set core PRIVATE "false"
workbench_module_conf_set core TRACK_MODE "latest"
workbench_module_conf_set core REGISTERED "true"
workbench_module_conf_set core SYNC_ENABLED "true"
workbench_module_conf_set core ALLOW_HOOKS "false"
workbench_module_conf_set core RESOLVED_SHA "0000000000000000000000000000000000000000"

# ── 1. Precondition matches the real regression: register.list absent ──────
if [[ ! -f "${REGLIST}" ]]; then
    ok "precondition: register.list does not exist yet, matching the real bootstrap.sh-driven regression"
else
    fail "precondition setup is wrong: register.list already exists before 'wb install' ran"
fi

# ── 2. 'wb install' against this precondition renders register.list ────────
INSTALL_OUT="$(_wb_cmd_install 2>&1)"

if [[ -s "${REGLIST}" ]]; then
    ok "'wb install' against a bootstrap.sh-shaped precondition renders a non-empty register.list"
else
    fail "register.list is still missing/empty after 'wb install'"
    echo "${INSTALL_OUT}"
fi

if grep -q "lib/core/functions.sh|core" "${REGLIST}" 2>/dev/null && grep -q "lib/core/version.sh|core" "${REGLIST}" 2>/dev/null; then
    ok "register.list lists core's own register.shell[] entries under the correct tier"
else
    fail "register.list does not list core's declared shell entries as expected"
    cat "${REGLIST}" 2>/dev/null
fi

# Ansible is retired (docs/decisions-log.md D92): nothing in the install
# output mentions it.
if grep -qi 'ansible' <<< "${INSTALL_OUT}"; then
    fail "'wb install' printed a line mentioning Ansible:"
    printf '%s\n' "${INSTALL_OUT}" | grep -i 'ansible'
else
    ok "'wb install' output has no line mentioning Ansible"
fi

# ── 3. Core's shell content is actually callable in a brand-new shell ──────
# shellcheck disable=SC2016
FUNCS_OUT="$(env HOME="${HOME}" XDG_DATA_HOME="${XDG_DATA_HOME}" XDG_CONFIG_HOME="${XDG_CONFIG_HOME}" XDG_CACHE_HOME="${XDG_CACHE_HOME}" \
    bash -c '
        source "${XDG_DATA_HOME}/workbench/modules/core/current/lib/loader.sh"
        for f in get-functions sudo-test get-elevation-command dedupe-path; do
            if command -v "${f}" &>/dev/null; then
                echo "DEFINED:${f}"
            else
                echo "MISSING:${f}"
            fi
        done
    ' 2>&1)"

if grep -q "MISSING:" <<< "${FUNCS_OUT}"; then
    fail "one or more of core's registered functions are not callable in a fresh shell after 'wb install'"
    echo "${FUNCS_OUT}"
else
    ok "get-functions, sudo-test, get-elevation-command, and dedupe-path are all callable in a brand-new shell"
fi

# ── 4. A second, no-op 'wb apply' still leaves register.list correctly
#    populated — proving this is no longer tied to "a fetch happened".
#    Deleting register.list by hand between runs (with RESOLVED_SHA
#    unchanged, so the sync engine's own fetch-triggered render path is
#    never reached) isolates the unconditional install/apply convergence
#    step as the only thing that could have regenerated it. ────────────────
rm -f "${REGLIST}"
SHA_BEFORE="$(workbench_module_conf_get core RESOLVED_SHA "")"
_wb_cmd_apply >/tmp/wb-bootstrap-reglist-apply2.log 2>&1
SHA_AFTER="$(workbench_module_conf_get core RESOLVED_SHA "")"

if [[ "${SHA_BEFORE}" == "${SHA_AFTER}" ]]; then
    ok "second 'wb apply' run: no upstream change occurred (RESOLVED_SHA unchanged) — isolates the install/apply convergence path"
else
    fail "test setup issue: RESOLVED_SHA changed on the second apply run unexpectedly"
fi

if [[ -s "${REGLIST}" ]]; then
    ok "register.list is regenerated by a second 'wb apply' even with no upstream change — no longer tied to 'a fetch happened'"
else
    fail "register.list was not regenerated by a no-op 'wb apply'"
    cat /tmp/wb-bootstrap-reglist-apply2.log
fi

# ── 5. 'wb status' loudly flags a module whose declared register content
#    never made it into register.list. ─────────────────────────────────────
SRC="${WORK}/src"
BARE="${WORK}/bare.git"
mkdir -p "${SRC}"
git init -q --bare "${BARE}"
git clone -q "${BARE}" "${SRC}" 2>/dev/null
(
    cd "${SRC}" || exit 1
    git config user.email t@t.com
    git config user.name Test
    mkdir -p shell
    echo 'widget-fn() { :; }' > shell/widget.sh
    cat > .dotfiles-sync.yml <<'EOF'
version: 1
branch: main
core_api: ">=1.0 <2.0"
register:
  shell:
    - src: shell/widget.sh
      tier: tools
EOF
    git add -A && git commit -q -m v1
    git branch -M main
    git push -q origin main
    git tag v1.0.0 && git push -q origin v1.0.0
)

# modules/add.sh is lazy-loaded now (docs/decisions-log.md D65) — require
# it explicitly before calling workbench_cmd_add directly.
_wb_require modules/add.sh
workbench_cmd_add widget "${BARE}" --private --accept-third-party >/tmp/wb-bootstrap-reglist-add.log 2>&1
WIDGET_REGLIST="${XDG_DATA_HOME}/workbench/modules/widget/register.list"

# Simulate the same class of gap for a synthetic module: content is
# registered and synced, but register.list has since gone missing/empty
# through some other path than the ones covered above.
: > "${WIDGET_REGLIST}"

STATUS_OUT="$(_wb_cmd_status 2>&1)"
if grep -q "'widget' declares register.shell\[\] entries but register.list is missing or empty" <<< "${STATUS_OUT}"; then
    ok "'wb status' loudly warns about a registered module whose register.list is missing/empty despite declared register content"
else
    fail "'wb status' did not warn about widget's missing register.list"
    echo "${STATUS_OUT}"
fi

# Re-converging clears the warning.
_wb_cmd_apply >/tmp/wb-bootstrap-reglist-apply3.log 2>&1
STATUS_OUT2="$(_wb_cmd_status 2>&1)"
if grep -q "'widget' declares register.shell" <<< "${STATUS_OUT2}"; then
    fail "'wb status' still warns about widget after 'wb apply' re-converged register.list"
else
    ok "'wb apply' re-converging register.list clears 'wb status'' warning"
fi

# ── 6. An installers-only module (register.installers[] only, no
#    register.shell[]) correctly has an empty register.list — installers
#    render to installers.list instead — and must NOT trigger the
#    register.list warning (docs/decisions-log.md D71: this was a permanent
#    false positive 'wb apply' could never clear, first seen: workbench-ai).
GADGET_SRC="${WORK}/gadget-src"
GADGET_BARE="${WORK}/gadget-bare.git"
mkdir -p "${GADGET_SRC}"
git init -q --bare "${GADGET_BARE}"
git clone -q "${GADGET_BARE}" "${GADGET_SRC}" 2>/dev/null
(
    cd "${GADGET_SRC}" || exit 1
    git config user.email t@t.com
    git config user.name Test
    mkdir -p install
    echo 'install-gadget() { :; }' > install/gadget.sh
    cat > .dotfiles-sync.yml <<'EOF'
version: 1
branch: main
core_api: ">=1.0 <2.0"
register:
  installers:
    - src: install/gadget.sh
EOF
    git add -A && git commit -q -m v1
    git branch -M main
    git push -q origin main
    git tag v1.0.0 && git push -q origin v1.0.0
)

workbench_cmd_add gadget "${GADGET_BARE}" --private --accept-third-party >/tmp/wb-bootstrap-reglist-add-gadget.log 2>&1
GADGET_INSTLIST="${XDG_DATA_HOME}/workbench/modules/gadget/installers.list"

_wb_cmd_apply >/tmp/wb-bootstrap-reglist-apply-gadget.log 2>&1
STATUS_OUT_GADGET="$(_wb_cmd_status 2>&1)"
if grep -q "'gadget'" <<< "${STATUS_OUT_GADGET}"; then
    fail "'wb status' warned about installers-only module 'gadget' after 'wb apply' rendered its installers.list"
    echo "${STATUS_OUT_GADGET}"
else
    ok "'wb status' emits no warning for an installers-only module whose installers.list is correctly populated"
fi

# ── 7. Same module with installers.list truncated: 'wb status' emits the
#    installers.list warning, not the register.list one. ───────────────────
: > "${GADGET_INSTLIST}"
STATUS_OUT_GADGET2="$(_wb_cmd_status 2>&1)"
if grep -q "'gadget' declares register.installers\[\] entries but installers.list is missing or empty" <<< "${STATUS_OUT_GADGET2}"; then
    ok "'wb status' warns about installers.list specifically when a declared-installers module's installers.list is empty"
else
    fail "'wb status' did not warn about gadget's missing installers.list"
    echo "${STATUS_OUT_GADGET2}"
fi
if grep -q "'gadget' declares register.shell" <<< "${STATUS_OUT_GADGET2}"; then
    fail "'wb status' incorrectly emitted the register.list warning for installers-only module 'gadget'"
else
    ok "'wb status' does not emit the register.list warning for installers-only module 'gadget'"
fi

# Re-converging clears it.
_wb_cmd_apply >/tmp/wb-bootstrap-reglist-apply-gadget2.log 2>&1
STATUS_OUT_GADGET3="$(_wb_cmd_status 2>&1)"
if grep -q "'gadget'" <<< "${STATUS_OUT_GADGET3}"; then
    fail "'wb status' still warns about gadget after 'wb apply' re-converged installers.list"
else
    ok "'wb apply' re-converging installers.list clears 'wb status'' warning for gadget"
fi

# ── 8. A module with both register.shell[] and register.installers[]
#    blocks, register.list truncated: only the register.list warning fires
#    — installers.list stays populated and untouched, proving the two
#    checks are independent per-list, not still summed. ────────────────────
HYBRID_SRC="${WORK}/hybrid-src"
HYBRID_BARE="${WORK}/hybrid-bare.git"
mkdir -p "${HYBRID_SRC}"
git init -q --bare "${HYBRID_BARE}"
git clone -q "${HYBRID_BARE}" "${HYBRID_SRC}" 2>/dev/null
(
    cd "${HYBRID_SRC}" || exit 1
    git config user.email t@t.com
    git config user.name Test
    mkdir -p shell install
    echo 'hybrid-fn() { :; }' > shell/hybrid.sh
    echo 'install-hybrid() { :; }' > install/hybrid.sh
    cat > .dotfiles-sync.yml <<'EOF'
version: 1
branch: main
core_api: ">=1.0 <2.0"
register:
  shell:
    - src: shell/hybrid.sh
      tier: tools
  installers:
    - src: install/hybrid.sh
EOF
    git add -A && git commit -q -m v1
    git branch -M main
    git push -q origin main
    git tag v1.0.0 && git push -q origin v1.0.0
)

workbench_cmd_add hybrid "${HYBRID_BARE}" --private --accept-third-party >/tmp/wb-bootstrap-reglist-add-hybrid.log 2>&1
HYBRID_REGLIST="${XDG_DATA_HOME}/workbench/modules/hybrid/register.list"
HYBRID_INSTLIST="${XDG_DATA_HOME}/workbench/modules/hybrid/installers.list"

_wb_cmd_apply >/tmp/wb-bootstrap-reglist-apply-hybrid.log 2>&1
: > "${HYBRID_REGLIST}"

STATUS_OUT_HYBRID="$(_wb_cmd_status 2>&1)"
if grep -q "'hybrid' declares register.shell\[\] entries but register.list is missing or empty" <<< "${STATUS_OUT_HYBRID}"; then
    ok "'wb status' warns about register.list specifically for a hybrid module with a truncated register.list"
else
    fail "'wb status' did not warn about hybrid's missing register.list"
    echo "${STATUS_OUT_HYBRID}"
fi
if grep -q "'hybrid' declares register.installers" <<< "${STATUS_OUT_HYBRID}"; then
    fail "'wb status' incorrectly warned about hybrid's installers.list, which was never touched"
else
    ok "'wb status' does not warn about installers.list for hybrid, whose installers.list stayed populated"
fi
if [[ -s "${HYBRID_INSTLIST}" ]]; then
    ok "hybrid's installers.list remains populated, untouched by truncating register.list"
else
    fail "hybrid's installers.list was unexpectedly empty"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
