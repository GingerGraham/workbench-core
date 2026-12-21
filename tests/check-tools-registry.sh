#!/usr/bin/env bash
# tests/check-tools-registry.sh — baseline-completion brief §Phase 3 +
# docs/decisions-log.md D43 acceptance check.
#
# Verifies discovery/grouping, that 'wb tools install <name>' always
# requires an explicit target, that 'install all' lists+confirms before
# running anything, that 'wb tools upgrade' only ever touches tools an
# installed-<name> predicate reports as installed (skipping
# not-installed silently and unresponsive with a report), the
# first-by-module-name-order-wins collision rule, and the reserved-word
# guard.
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
mkdir -p "${HOME}"

WB="${REPO_ROOT}/bin/wb"
# shellcheck source=bin/wb
source "${WB}" >/tmp/wb-tools-registry-source.log 2>&1
# modules/add.sh is lazy-loaded now (docs/decisions-log.md D65) — this
# test calls workbench_cmd_add directly, bypassing bin/wb's own dispatch
# (which requires it itself), so require it explicitly here.
_wb_require modules/add.sh

MARKER_ALPHA_TF="${WORK}/alpha-terraform-ran"
MARKER_ALPHA_WIDGET="${WORK}/alpha-widget-ran"
MARKER_ALPHA_GIZMO="${WORK}/alpha-gizmo-ran"
MARKER_ALPHA_SPROCKET="${WORK}/alpha-sprocket-ran"
MARKER_BETA_TF="${WORK}/beta-terraform-ran"

# ── "alpha-tools": install-* functions, with/without installed-* predicates. ─
# terraform/widget: no predicate at all -> always "unresponsive".
# gizmo: installed-gizmo returns 0     -> "installed".
# sprocket: installed-sprocket returns 1 -> "not-installed".
SRC_A="${WORK}/src-alpha"
BARE_A="${WORK}/alpha.git"
mkdir -p "${SRC_A}"
git init -q --bare "${BARE_A}"
git clone -q "${BARE_A}" "${SRC_A}" 2>/dev/null
(
    cd "${SRC_A}" || exit 1
    git config user.email t@t.com
    git config user.name Test
    mkdir -p shell
    cat > shell/installers.sh <<EOF
install-terraform() { echo "\${1:-}" >> "${MARKER_ALPHA_TF}"; }
install-widget()    { echo "\${1:-}" >> "${MARKER_ALPHA_WIDGET}"; }
_install-hidden()   { :; }
install-gizmo()     { echo "\${1:-}" >> "${MARKER_ALPHA_GIZMO}"; }
installed-gizmo()   { return 0; }
install-sprocket()  { echo "\${1:-}" >> "${MARKER_ALPHA_SPROCKET}"; }
installed-sprocket() { return 1; }
EOF
    cat > .dotfiles-sync.yml <<'EOF'
version: 1
branch: main
core_api: ">=1.0 <2.0"
register:
  installers:
    - src: shell/installers.sh
EOF
    git add -A && git commit -q -m v1
    git branch -M main
    git push -q origin main
    git tag v1.0.0 && git push -q origin v1.0.0
)

workbench_cmd_add alpha-tools "${BARE_A}" --private --accept-third-party >/tmp/wb-tools-registry-add-alpha.log 2>&1

# ── 1. installers.list was actually rendered for alpha-tools. ──────────────
ALPHA_INSTLIST="${XDG_DATA_HOME}/workbench/modules/alpha-tools/installers.list"
if [[ -s "${ALPHA_INSTLIST}" ]]; then
    ok "installers.list is rendered (non-empty) for a module declaring register.installers[]"
else
    fail "installers.list was not rendered for alpha-tools"
    cat /tmp/wb-tools-registry-add-alpha.log
fi

if grep -q '_install-hidden' "${ALPHA_INSTLIST}" 2>/dev/null; then
    fail "an underscore-prefixed helper function was incorrectly discovered as an installer"
else
    ok "an underscore-prefixed helper function is correctly excluded from discovery"
fi

# ── 2. wb tools list shows each discovered tool with its module. ───────────
# A table (docs/decisions-log.md D179): MODULE then TOOL, one row per tool,
# indented two spaces. Captured output is never folded into blocks.
LIST_OUT="$(_wb_cmd_tools_list 2>&1)"
if grep -qE '^  MODULE +TOOL$' <<< "${LIST_OUT}" \
    && grep -qE '^  alpha-tools +terraform$' <<< "${LIST_OUT}" \
    && grep -qE '^  alpha-tools +gizmo$' <<< "${LIST_OUT}"; then
    ok "'wb tools list' shows each discovered tool on a row with its module's name"
else
    fail "'wb tools list' did not list alpha-tools' installers as expected"
    echo "${LIST_OUT}"
fi
if grep -q 'install-' <<< "${LIST_OUT}"; then
    fail "'wb tools list' still shows an install-<name> function"
    echo "${LIST_OUT}"
else
    ok "'wb tools list' shows tool names only, not their install-<name> functions"
fi

# ── 3. wb tools install with NO target is a usage error — nothing runs. ────
rm -f "${MARKER_ALPHA_TF}" "${MARKER_ALPHA_WIDGET}" "${MARKER_ALPHA_GIZMO}" "${MARKER_ALPHA_SPROCKET}"
if _wb_cmd_tools install >/tmp/wb-tools-registry-bare-install.log 2>&1; then
    fail "'wb tools install' with no target unexpectedly succeeded"
else
    ok "'wb tools install' with no target is a usage error (non-zero exit)"
fi
if [[ -f "${MARKER_ALPHA_TF}" || -f "${MARKER_ALPHA_WIDGET}" || -f "${MARKER_ALPHA_GIZMO}" || -f "${MARKER_ALPHA_SPROCKET}" ]]; then
    fail "'wb tools install' with no target ran something anyway"
else
    ok "'wb tools install' with no target ran nothing"
fi

# ── 4. wb tools install <name> sources+calls the right function exactly
#    once, without it already being loaded in the calling shell. ──────────
if command -v install-terraform &>/dev/null; then
    fail "install-terraform is unexpectedly already defined before 'wb tools install' ran"
else
    ok "install-terraform is NOT already loaded in this shell before 'wb tools install terraform' runs"
fi

rm -f "${MARKER_ALPHA_TF}"
_wb_cmd_tools install terraform >/tmp/wb-tools-registry-install1.log 2>&1
if [[ -f "${MARKER_ALPHA_TF}" ]] && [[ "$(wc -l < "${MARKER_ALPHA_TF}")" -eq 1 ]]; then
    ok "'wb tools install terraform' sourced the installer file and called install-terraform exactly once"
else
    fail "'wb tools install terraform' did not call install-terraform exactly once"
    cat /tmp/wb-tools-registry-install1.log
fi

if grep -q "wb tools install:" /tmp/wb-tools-registry-install1.log; then
    ok "'wb tools install' log lines say 'wb tools install:'"
else
    fail "'wb tools install' log lines did not echo the 'install' verb"
    cat /tmp/wb-tools-registry-install1.log
fi

# ── 5. wb tools install all: declines with 'n' runs nothing; confirms with
#    'y' runs every discovered installer. ──────────────────────────────────
rm -f "${MARKER_ALPHA_TF}" "${MARKER_ALPHA_WIDGET}" "${MARKER_ALPHA_GIZMO}" "${MARKER_ALPHA_SPROCKET}"
_wb_cmd_tools install all <<< "n" >/tmp/wb-tools-registry-install-all-no.log 2>&1
if [[ ! -f "${MARKER_ALPHA_TF}" && ! -f "${MARKER_ALPHA_WIDGET}" && ! -f "${MARKER_ALPHA_GIZMO}" && ! -f "${MARKER_ALPHA_SPROCKET}" ]]; then
    ok "'wb tools install all' answered 'n' ran nothing"
else
    fail "'wb tools install all' answered 'n' ran something anyway"
    cat /tmp/wb-tools-registry-install-all-no.log
fi

_wb_cmd_tools install all </dev/null >/tmp/wb-tools-registry-install-all-eof.log 2>&1
if [[ ! -f "${MARKER_ALPHA_TF}" && ! -f "${MARKER_ALPHA_WIDGET}" ]]; then
    ok "'wb tools install all' with no input (EOF) aborts and runs nothing"
else
    fail "'wb tools install all' with no input ran something anyway"
fi

_wb_cmd_tools install all <<< "y" >/tmp/wb-tools-registry-install-all-yes.log 2>&1
if [[ -f "${MARKER_ALPHA_TF}" && -f "${MARKER_ALPHA_WIDGET}" && -f "${MARKER_ALPHA_GIZMO}" && -f "${MARKER_ALPHA_SPROCKET}" ]]; then
    ok "'wb tools install all' answered 'y' ran every discovered installer"
else
    fail "'wb tools install all' answered 'y' did not run every discovered installer"
    cat /tmp/wb-tools-registry-install-all-yes.log
fi

# ── 6. wb tools upgrade: only touches tools an installed-<name> predicate
#    reports as installed. not-installed is silent; unresponsive is
#    reported and never run. ────────────────────────────────────────────
rm -f "${MARKER_ALPHA_TF}" "${MARKER_ALPHA_WIDGET}" "${MARKER_ALPHA_GIZMO}" "${MARKER_ALPHA_SPROCKET}"
UPGRADE_OUT="$(_wb_cmd_tools upgrade 2>&1)"

if [[ -f "${MARKER_ALPHA_GIZMO}" ]]; then
    ok "'wb tools upgrade' (bare) ran install-gizmo (installed-gizmo reports installed)"
else
    fail "'wb tools upgrade' (bare) did not run install-gizmo"
    echo "${UPGRADE_OUT}"
fi

if [[ -f "${MARKER_ALPHA_SPROCKET}" ]]; then
    fail "'wb tools upgrade' (bare) ran install-sprocket even though installed-sprocket reports not-installed"
else
    ok "'wb tools upgrade' (bare) skipped sprocket (reported not-installed)"
fi

if [[ -f "${MARKER_ALPHA_TF}" || -f "${MARKER_ALPHA_WIDGET}" ]]; then
    fail "'wb tools upgrade' (bare) ran a tool with no installed-<name> predicate at all"
else
    ok "'wb tools upgrade' (bare) skipped tools with no installed-<name> predicate (unresponsive)"
fi

if grep -qi "unresponsive" <<< "${UPGRADE_OUT}"; then
    ok "'wb tools upgrade' (bare) reports unresponsive tools in its summary"
else
    fail "'wb tools upgrade' (bare) did not report any unresponsive tools"
    echo "${UPGRADE_OUT}"
fi

# ── 7. wb tools upgrade <name>: targeted, same three-way check, always a
#    no-op (not an error) for not-installed/unresponsive. ─────────────────
rm -f "${MARKER_ALPHA_GIZMO}"
if _wb_cmd_tools upgrade gizmo >/tmp/wb-tools-registry-upgrade-gizmo.log 2>&1 && [[ -f "${MARKER_ALPHA_GIZMO}" ]]; then
    ok "'wb tools upgrade gizmo' (targeted, installed) ran install-gizmo"
else
    fail "'wb tools upgrade gizmo' did not run install-gizmo"
    cat /tmp/wb-tools-registry-upgrade-gizmo.log
fi

# ── 7b. wb tools upgrade install-gizmo: the install-<name> fallback
#     spelling must resolve to the SAME installed-gizmo predicate as the
#     friendly name above, not a nonexistent installed-install-gizmo. ─────
rm -f "${MARKER_ALPHA_GIZMO}"
if _wb_cmd_tools upgrade install-gizmo >/tmp/wb-tools-registry-upgrade-install-gizmo.log 2>&1 && [[ -f "${MARKER_ALPHA_GIZMO}" ]]; then
    ok "'wb tools upgrade install-gizmo' (fallback spelling) still resolves installed-gizmo and runs install-gizmo"
else
    fail "'wb tools upgrade install-gizmo' (fallback spelling) did not run install-gizmo — predicate name was likely derived from the raw target instead of the resolved function"
    cat /tmp/wb-tools-registry-upgrade-install-gizmo.log
fi

rm -f "${MARKER_ALPHA_SPROCKET}"
if _wb_cmd_tools upgrade sprocket >/tmp/wb-tools-registry-upgrade-sprocket.log 2>&1; then
    if [[ ! -f "${MARKER_ALPHA_SPROCKET}" ]]; then
        ok "'wb tools upgrade sprocket' (targeted, not-installed) is a no-op, not an error"
    else
        fail "'wb tools upgrade sprocket' ran install-sprocket despite not-installed status"
    fi
else
    fail "'wb tools upgrade sprocket' (targeted, not-installed) returned non-zero — should be a clean no-op"
fi

if _wb_cmd_tools upgrade terraform >/tmp/wb-tools-registry-upgrade-terraform.log 2>&1; then
    if [[ ! -f "${MARKER_ALPHA_TF}" ]] || [[ "$(wc -l < "${MARKER_ALPHA_TF}" 2>/dev/null || echo 0)" -eq 0 ]]; then
        ok "'wb tools upgrade terraform' (targeted, unresponsive — no predicate) is a no-op, not an error"
    else
        fail "'wb tools upgrade terraform' ran install-terraform despite having no installed-<name> predicate"
    fi
else
    fail "'wb tools upgrade terraform' (targeted, unresponsive) returned non-zero — should be a clean no-op"
fi

# ── 8. wb tools list --status shows the three-way status per tool. ─────────
# Anchored on end-of-line with a required leading space, not a bare
# substring match — "not-installed" (a real status value) contains
# "installed" as a substring, so a plain `grep "installed"` would
# false-positive on every row regardless of actual status.
STATUS_OUT="$(_wb_cmd_tools_list --status 2>&1)"
gizmo_row="$(grep "gizmo" <<< "${STATUS_OUT}" || true)"
if grep -qE '[[:space:]]installed$' <<< "${gizmo_row}"; then
    ok "'wb tools list --status' shows gizmo as installed"
else
    fail "'wb tools list --status' did not show gizmo as installed"
    echo "${STATUS_OUT}"
fi
sprocket_row="$(grep "sprocket" <<< "${STATUS_OUT}" || true)"
if grep -qE 'not-installed$' <<< "${sprocket_row}"; then
    ok "'wb tools list --status' shows sprocket as not-installed"
else
    fail "'wb tools list --status' did not show sprocket as not-installed"
    echo "${STATUS_OUT}"
fi
terraform_row="$(grep "terraform" <<< "${STATUS_OUT}" || true)"
if grep -qE 'unresponsive$' <<< "${terraform_row}"; then
    ok "'wb tools list --status' shows terraform (no predicate) as unresponsive"
else
    fail "'wb tools list --status' did not show terraform as unresponsive"
    echo "${STATUS_OUT}"
fi
# The checks run before the table is drawn (docs/decisions-log.md D179), so
# --status says up front that it can take a moment. Without --status there
# is nothing slow to wait for, so no note. LIST_OUT is case 2's output.
if grep -q 'This can take a few seconds' <<< "${STATUS_OUT}"; then
    ok "'wb tools list --status' says the checks can take a few seconds"
else
    fail "'wb tools list --status' did not warn that the checks can take a few seconds"
    echo "${STATUS_OUT}"
fi
if grep -q 'few seconds' <<< "${LIST_OUT}"; then
    fail "'wb tools list' (no --status) shows the slow-checks note"
    echo "${LIST_OUT}"
else
    ok "'wb tools list' without --status shows no slow-checks note"
fi

# ── 9. Collision: a second module also declaring install-terraform. ────────
SRC_B="${WORK}/src-beta"
BARE_B="${WORK}/beta.git"
mkdir -p "${SRC_B}"
git init -q --bare "${BARE_B}"
git clone -q "${BARE_B}" "${SRC_B}" 2>/dev/null
(
    cd "${SRC_B}" || exit 1
    git config user.email t@t.com
    git config user.name Test
    mkdir -p shell
    cat > shell/installers.sh <<EOF
install-terraform() { echo "\${1:-}" >> "${MARKER_BETA_TF}"; }
EOF
    cat > .dotfiles-sync.yml <<'EOF'
version: 1
branch: main
core_api: ">=1.0 <2.0"
register:
  installers:
    - src: shell/installers.sh
EOF
    git add -A && git commit -q -m v1
    git branch -M main
    git push -q origin main
    git tag v1.0.0 && git push -q origin v1.0.0
)

# "beta-tools" sorts after "alpha-tools" alphabetically — alpha-tools must
# win the collision (first-by-module-name-order).
workbench_cmd_add beta-tools "${BARE_B}" --private --accept-third-party >/tmp/wb-tools-registry-add-beta.log 2>&1

COLLECT_ERR="$(workbench_tools_collect 2>&1 >/dev/null)"
if grep -qi "declared by both.*alpha-tools.*beta-tools" <<< "${COLLECT_ERR}"; then
    ok "a friendly-name collision between two modules is warned about, naming both modules"
else
    fail "no collision warning was produced for the duplicate 'terraform' friendly name"
    echo "${COLLECT_ERR}"
fi

WINNER="$(workbench_tools_lookup terraform)"
if [[ "${WINNER}" == alpha-tools\|* ]]; then
    ok "the collision resolves deterministically to alpha-tools (first by module-name order)"
else
    fail "the collision did not resolve to the expected winner: ${WINNER}"
fi

rm -f "${MARKER_ALPHA_TF}" "${MARKER_BETA_TF}"
_wb_cmd_tools install terraform >/tmp/wb-tools-registry-install-collision.log 2>&1
if [[ -f "${MARKER_ALPHA_TF}" && ! -f "${MARKER_BETA_TF}" ]]; then
    ok "'wb tools install terraform' invokes the winning (alpha-tools) function, not the losing one"
else
    fail "'wb tools install terraform' invoked the wrong function after a collision"
fi

# ── 10. Reserved words: a module declaring install-all is warned about and
#     excluded from discovery entirely. ────────────────────────────────────
SRC_G="${WORK}/src-gamma"
BARE_G="${WORK}/gamma.git"
mkdir -p "${SRC_G}"
git init -q --bare "${BARE_G}"
git clone -q "${BARE_G}" "${SRC_G}" 2>/dev/null
(
    cd "${SRC_G}" || exit 1
    git config user.email t@t.com
    git config user.name Test
    mkdir -p shell
    cat > shell/installers.sh <<'EOF'
install-all() { :; }
EOF
    cat > .dotfiles-sync.yml <<'EOF'
version: 1
branch: main
core_api: ">=1.0 <2.0"
register:
  installers:
    - src: shell/installers.sh
EOF
    git add -A && git commit -q -m v1
    git branch -M main
    git push -q origin main
    git tag v1.0.0 && git push -q origin v1.0.0
)
workbench_cmd_add gamma-tools "${BARE_G}" --private --accept-third-party >/tmp/wb-tools-registry-add-gamma.log 2>&1

RESERVED_ERR="$(workbench_tools_collect 2>&1 >/dev/null)"
if grep -qi "reserved wb tools word" <<< "${RESERVED_ERR}"; then
    ok "'install-all' is warned about as a reserved word"
else
    fail "no reserved-word warning was produced for 'install-all'"
    echo "${RESERVED_ERR}"
fi

if workbench_tools_collect 2>/dev/null | grep -q '^gamma-tools|.*|install-all|all$'; then
    fail "'install-all' was discoverable despite being a reserved word"
else
    ok "'install-all' is excluded from the discovered registry"
fi

# ── 11. wb tools install gives installers the Core API helpers, in a fresh
#     process (the in-process path can't catch this). ──────────────────────
# Every check above runs _wb_cmd_tools in THIS process, and the
# workbench_cmd_add calls at the top already ran a sync here, which loads
# lib/core/installers-common.sh via _wb_engine_require_files. The helpers
# are therefore defined before any install runs, so an in-process test
# passes even when 'wb tools install' loads nothing itself. Only a fresh
# 'wb' subprocess reproduces what a user's shell does (docs/decisions-log.md
# D87).
SRC_D="${WORK}/src-delta"
BARE_D="${WORK}/delta.git"
mkdir -p "${SRC_D}"
git init -q --bare "${BARE_D}"
git clone -q "${BARE_D}" "${SRC_D}" 2>/dev/null
(
    cd "${SRC_D}" || exit 1
    git config user.email t@t.com
    git config user.name Test
    mkdir -p install
    # Quoted heredoc: the installer calls a real Core API helper. The marker
    # path comes from the environment because this runs in a separate process.
    cat > install/helpers.sh <<'EOF'
install-helpers() {
    local json='{"assets":[{"name":"t","digest":"sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","browser_download_url":"https://example.invalid/t"}]}'
    _wb_gh_asset_digest "${json}" "https://example.invalid/t" > "${WB_TEST_HELPERS_MARKER}"
}
EOF
    cat > .dotfiles-sync.yml <<'EOF'
version: 1
branch: main
core_api: ">=1.0 <2.0"
register:
  installers:
    - src: install/helpers.sh
EOF
    git add -A && git commit -q -m v1
    git branch -M main
    git push -q origin main
    git tag v1.0.0 && git push -q origin v1.0.0
)
workbench_cmd_add delta-tools "${BARE_D}" --private --accept-third-party >/tmp/wb-tools-registry-add-delta.log 2>&1

export WB_TEST_HELPERS_MARKER="${WORK}/helpers-marker"
rm -f "${WB_TEST_HELPERS_MARKER}"
expected_digest="$(printf '%064d' 0 | tr '0' 'a')"

bash "${WB}" tools install helpers >/tmp/wb-tools-registry-helpers.log 2>&1
got_digest="$(cat "${WB_TEST_HELPERS_MARKER}" 2>/dev/null)"

if [[ "${got_digest}" == "${expected_digest}" ]]; then
    ok "'wb tools install' (fresh process) gives install-* functions the Core API installer helpers"
else
    fail "'wb tools install' did not give install-helpers a working _wb_gh_asset_digest (got '${got_digest}')"
    cat /tmp/wb-tools-registry-helpers.log
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
