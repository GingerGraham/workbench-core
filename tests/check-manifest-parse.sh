#!/usr/bin/env bash
# tests/check-manifest-parse.sh — Phase 3 acceptance check for the hot-path
# manifest reader, lib/manifest/parse.sh. Pure bash/awk, no yq/python3 —
# this test runs unconditionally (no dependency to skip on).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=lib/manifest/parse.sh
source "${REPO_ROOT}/lib/manifest/parse.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
# Snapshots are read-only (D120): unseal before deleting them.
trap 'chmod -R u+w "${WORK}" 2>/dev/null; rm -rf "${WORK}"' EXIT

MANIFEST="${WORK}/.dotfiles-sync.yml"
cat > "${MANIFEST}" <<'EOF'
version: 1
branch: main

deploy:
  - src: shell/
    dest: ~/.local/share/workbench/modules/awsconfd/src/
    mode: copy
  - src: bin/aws-helper
    dest: ~/.local/bin/aws-helper
    dest_macos: ~/Library/aws-helper
    mode: link
    force: true
    platforms: [linux, macos]
  - src: files/vimrc
    dest: ~/.vimrc
    lifecycle: seed
    yield_to: [~/.vim/vimrc, "~/.config/vim/vimrc"]

core_api: ">=1.0 <2.0"
sync:
  enabled: false

register:
  shell:
    - src: shell/aws.sh
      tier: tools
    - src: shell/aws-lazy.sh
  installers:
    - src: shell/installers.sh
  getters:
    - name: aws
      function: get-aws-functions
      label: "AWS config helpers"

hooks:
  post_deploy:
    command: ["hooks/post-deploy.sh", "arg1"]
    run_on: changed
    timeout: 60
EOF

# shellcheck disable=SC2015
[[ "$(workbench_manifest_scalar version "${MANIFEST}")" == "1" ]] \
    && ok "version scalar extracted" || fail "version scalar extraction failed"

# shellcheck disable=SC2015
[[ "$(workbench_manifest_scalar branch "${MANIFEST}")" == "main" ]] \
    && ok "branch scalar extracted" || fail "branch scalar extraction failed"

# shellcheck disable=SC2015
[[ "$(workbench_manifest_scalar core_api "${MANIFEST}")" == ">=1.0 <2.0" ]] \
    && ok "core_api scalar extracted with embedded spaces intact" || fail "core_api scalar extraction failed"

# shellcheck disable=SC2015
[[ "$(workbench_manifest_sync_enabled "${MANIFEST}")" == "false" ]] \
    && ok "sync.enabled: false read correctly" || fail "sync.enabled extraction failed"

deploy_out="$(workbench_manifest_deploy_entries "${MANIFEST}")"
expected_deploy_0="shell/|~/.local/share/workbench/modules/awsconfd/src/||copy|false|||"
expected_deploy_1="bin/aws-helper|~/.local/bin/aws-helper|~/Library/aws-helper|link|true|linux,macos||"
if [[ "$(sed -n '1p' <<< "${deploy_out}")" == "${expected_deploy_0}" ]]; then
    ok "deploy[0] parsed correctly (mode/force defaults applied)"
else
    fail "deploy[0] mismatch: $(sed -n '1p' <<< "${deploy_out}")"
fi
if [[ "$(sed -n '2p' <<< "${deploy_out}")" == "${expected_deploy_1}" ]]; then
    ok "deploy[1] parsed correctly (dest_macos, force, platforms)"
else
    fail "deploy[1] mismatch: $(sed -n '2p' <<< "${deploy_out}")"
fi
expected_deploy_2="files/vimrc|~/.vimrc||copy|false||seed|~/.vim/vimrc,~/.config/vim/vimrc"
if [[ "$(sed -n '3p' <<< "${deploy_out}")" == "${expected_deploy_2}" ]]; then
    ok "deploy[2] parsed correctly (lifecycle, yield_to with quoted item)"
else
    fail "deploy[2] mismatch: $(sed -n '3p' <<< "${deploy_out}")"
fi

shell_out="$(workbench_manifest_register_shell_entries "${MANIFEST}")"
# shellcheck disable=SC2015
[[ "$(sed -n '1p' <<< "${shell_out}")" == "shell/aws.sh|tools" ]] \
    && ok "register.shell[0] parsed with explicit tier" || fail "register.shell[0] mismatch: $(sed -n '1p' <<< "${shell_out}")"
# shellcheck disable=SC2015
[[ "$(sed -n '2p' <<< "${shell_out}")" == "shell/aws-lazy.sh|tools" ]] \
    && ok "register.shell[1] parsed with default tier (tools)" || fail "register.shell[1] mismatch: $(sed -n '2p' <<< "${shell_out}")"

# shellcheck disable=SC2015
[[ "$(workbench_manifest_register_installer_entries "${MANIFEST}")" == "shell/installers.sh" ]] \
    && ok "register.installers[0] parsed" || fail "register.installers[0] mismatch"

getters_out="$(workbench_manifest_register_getter_entries "${MANIFEST}")"
# shellcheck disable=SC2015
[[ "${getters_out}" == "aws|get-aws-functions|AWS config helpers" ]] \
    && ok "register.getters[0] parsed (name|function|label)" || fail "register.getters[0] mismatch: ${getters_out}"

hook_out="$(workbench_manifest_hook_post_deploy "${MANIFEST}")"
# shellcheck disable=SC2015
[[ "${hook_out}" == "changed|60|hooks/post-deploy.sh|arg1" ]] \
    && ok "hooks.post_deploy parsed (run_on|timeout|argv...)" || fail "hooks.post_deploy mismatch: ${hook_out}"

# ── Legacy manifest (no register:/core_api/hooks) degrades gracefully ──────
LEGACY="${WORK}/legacy.yml"
cat > "${LEGACY}" <<'EOF'
version: 1
branch: main
deploy:
  - src: shell/
    dest: ~/.config/shell/
EOF

# shellcheck disable=SC2015
[[ -z "$(workbench_manifest_scalar core_api "${LEGACY}")" ]] \
    && ok "legacy manifest: core_api empty, not an error" || fail "legacy manifest: core_api should be empty"
# shellcheck disable=SC2015
[[ "$(workbench_manifest_sync_enabled "${LEGACY}")" == "true" ]] \
    && ok "legacy manifest: sync.enabled defaults to true" || fail "legacy manifest: sync.enabled default wrong"
# shellcheck disable=SC2015
[[ -z "$(workbench_manifest_register_shell_entries "${LEGACY}")" ]] \
    && ok "legacy manifest: no register.shell entries, not an error" || fail "legacy manifest: unexpected register.shell entries"
# shellcheck disable=SC2015
[[ -z "$(workbench_manifest_hook_post_deploy "${LEGACY}")" ]] \
    && ok "legacy manifest: no hook, not an error" || fail "legacy manifest: unexpected hook output"

# ── Manifest filename resolution & version pairing (docs/decisions-log.md D46) ─

# shellcheck disable=SC2015
[[ "$(workbench_manifest_expected_version .dotfiles-sync.yml)" == "1" ]] \
    && ok "expected version for .dotfiles-sync.yml is 1" || fail "expected version for .dotfiles-sync.yml wrong"
# shellcheck disable=SC2015
[[ "$(workbench_manifest_expected_version workbench.yml)" == "2" ]] \
    && ok "expected version for workbench.yml is 2" || fail "expected version for workbench.yml wrong"
# shellcheck disable=SC2015
[[ "$(workbench_manifest_expected_version wb.yaml)" == "2" ]] \
    && ok "expected version for wb.yaml is 2" || fail "expected version for wb.yaml wrong"

RESOLVEDIR="${WORK}/resolve"
mkdir -p "${RESOLVEDIR}"

# No manifest at all — resolves to nothing.
if workbench_resolve_manifest_path "${RESOLVEDIR}" >/tmp/wb-parse-resolve-none.log 2>&1; then
    fail "workbench_resolve_manifest_path resolved something in an empty directory"
else
    ok "workbench_resolve_manifest_path finds nothing in a manifest-less directory"
fi

# Only .dotfiles-sync.yml present — resolves to it.
echo "version: 1" > "${RESOLVEDIR}/.dotfiles-sync.yml"
# shellcheck disable=SC2015
[[ "$(workbench_resolve_manifest_path "${RESOLVEDIR}")" == "${RESOLVEDIR}/.dotfiles-sync.yml" ]] \
    && ok "resolves .dotfiles-sync.yml when it's the only candidate present" || fail "did not resolve .dotfiles-sync.yml"

# workbench.yml with a version: key takes precedence over .dotfiles-sync.yml.
echo "version: 2" > "${RESOLVEDIR}/workbench.yml"
# shellcheck disable=SC2015
[[ "$(workbench_resolve_manifest_path "${RESOLVEDIR}")" == "${RESOLVEDIR}/workbench.yml" ]] \
    && ok "workbench.yml takes precedence over .dotfiles-sync.yml when both are present" || fail "precedence order wrong"
rm -f "${RESOLVEDIR}/workbench.yml"

# A wb.yml with no version: key is skipped (not ours) — falls through to
# .dotfiles-sync.yml, never erroring on the stranger's file.
cat > "${RESOLVEDIR}/wb.yml" <<'EOF'
some_other_tools_config: true
EOF
# shellcheck disable=SC2015
[[ "$(workbench_resolve_manifest_path "${RESOLVEDIR}")" == "${RESOLVEDIR}/.dotfiles-sync.yml" ]] \
    && ok "a wb.yml with no version: key is skipped as not-ours, falls through to .dotfiles-sync.yml" || fail "unrelated wb.yml was not skipped"
rm -f "${RESOLVEDIR}/wb.yml" "${RESOLVEDIR}/.dotfiles-sync.yml"

# ── layers[] (docs/decisions-log.md D82) ─────────────────────────────────────
LAYERDIR="$(mktemp -d)"
mkdir -p "${LAYERDIR}/files/legacy"
touch "${LAYERDIR}/files/gitconfig" "${LAYERDIR}/files/ctx" "${LAYERDIR}/files/legacy/a" "${LAYERDIR}/files/legacy/b"
cat > "${LAYERDIR}/workbench.yml" <<'EOF'
version: 2
layers:
  # a comment
  - tool: gitconfig
    src: files/gitconfig   # trailing comment
    adopt: [files/legacy/a, "files/legacy/b"]
  - tool: "gitconfig"
    src: files/ctx
    position: over
register:
  shell: []
EOF
layer_out="$(workbench_manifest_layer_entries "${LAYERDIR}/workbench.yml")"
expected_layers="gitconfig|files/gitconfig||files/legacy/a,files/legacy/b
gitconfig|files/ctx|over|"
# shellcheck disable=SC2015
[[ "${layer_out}" == "${expected_layers}" ]] \
    && ok "workbench_manifest_layer_entries emits tool|src|position|adopt per entry" \
    || fail "workbench_manifest_layer_entries: got '${layer_out}'"
# shellcheck disable=SC2015
workbench_manifest_paths_safe "${LAYERDIR}/workbench.yml" demo >/dev/null 2>&1 \
    && ok "paths_safe accepts layers whose src and adopt files exist" || fail "paths_safe rejected a valid layers block"
sed 's#files/legacy/b#../escape#' "${LAYERDIR}/workbench.yml" > "${LAYERDIR}/wb.yml"
# shellcheck disable=SC2015
workbench_manifest_paths_safe "${LAYERDIR}/wb.yml" demo >/dev/null 2>&1 \
    && fail "paths_safe accepted an adopt path with '..'" || ok "paths_safe refuses an adopt path with '..'"
ln -s gitconfig "${LAYERDIR}/files/link"
sed 's#src: files/ctx#src: files/link#' "${LAYERDIR}/workbench.yml" > "${LAYERDIR}/wb.yml"
# shellcheck disable=SC2015
workbench_manifest_paths_safe "${LAYERDIR}/wb.yml" demo >/dev/null 2>&1 \
    && fail "paths_safe accepted a symlinked layer src" || ok "paths_safe refuses a symlinked layer src (D75)"
sed 's#src: files/ctx#src: files/nope#' "${LAYERDIR}/workbench.yml" > "${LAYERDIR}/wb.yml"
# shellcheck disable=SC2015
workbench_manifest_paths_safe "${LAYERDIR}/wb.yml" demo >/dev/null 2>&1 \
    && fail "paths_safe accepted a missing layer src" || ok "paths_safe refuses a layer src missing from the snapshot"
rm -rf "${LAYERDIR}"

# ── Trailing comments on top-level scalars (D135) ────────────────────────────
# 'core_api: "..."  # why' used to come back whole, quotes and comment included,
# so the Core API check never matched. A comment ends an unquoted value at the
# first ' #' and follows a quoted one; '#' inside quotes, or glued to a word
# (url#frag), is part of the value. The same expressions run under BSD sed in
# the macOS job, hence the separate -e arguments in parse.sh.
CMT="${WORK}/comment.yml"
# scalar_case <manifest line> <expected value>
scalar_case() {
    printf '%s\n' "$1" > "${CMT}"
    local got
    got="$(workbench_manifest_scalar k "${CMT}")"
    if [[ "${got}" == "$2" ]]; then
        ok "scalar: [$1] reads [$2]"
    else
        fail "scalar: [$1] read [${got}], expected [$2]"
    fi
}
scalar_case 'k: ">=1.14 <2.0"  # c (D134); x' '>=1.14 <2.0'
scalar_case 'k: ">=1.10 <2.0"' '>=1.10 <2.0'
scalar_case "k: '>=1.0 <2.0' # c" '>=1.0 <2.0'
scalar_case 'k: >=1.0 <2.0   # c' '>=1.0 <2.0'
scalar_case 'k: 1' '1'
scalar_case 'k: 2  # c' '2'
scalar_case 'k: "a #b"' 'a #b'
scalar_case 'k: "a #b" # real comment' 'a #b'
scalar_case 'k: url#frag' 'url#frag'
scalar_case 'k: main   ' 'main'
scalar_case 'k: # only a comment' ''
scalar_case "k: 'it''s'" "it''s"
scalar_case 'k: "say \"hi\""  # c' 'say \"hi\"'

# sync_enabled_case <enabled value as written> <expected>
sync_enabled_case() {
    printf 'sync:\n  enabled: %s\n' "$1" > "${CMT}"
    local got
    got="$(workbench_manifest_sync_enabled "${CMT}")"
    if [[ "${got}" == "$2" ]]; then
        ok "sync.enabled: [$1] reads [$2]"
    else
        fail "sync.enabled: [$1] read [${got}], expected [$2]"
    fi
}
sync_enabled_case 'false  # c' false
sync_enabled_case '"false" # c' false
sync_enabled_case 'true  # c' true
sync_enabled_case "'true'" true

# The line that held distro: the range has to reach the version check clean.
printf 'core_api: ">=1.14 <2.0"  # 1.14 puts Homebrew on PATH (D134); 1.11 added WORKBENCH_DISTRO_ID (D126)\n' > "${CMT}"
range="$(workbench_manifest_scalar core_api "${CMT}")"
# shellcheck source=lib/core/semver.sh
source "${REPO_ROOT}/lib/core/semver.sh"
if _wb_version_satisfies "1.14" "${range}" 2>/dev/null; then
    ok "a commented core_api range is satisfied by 1.14 (the case that held distro)"
else
    fail "a commented core_api range was not satisfied by 1.14: [${range}]"
fi

# ── preference: / summary: on layers[] (docs/decisions-log.md D174) ─────────
PREFDIR="$(mktemp -d)"
cat > "${PREFDIR}/workbench.yml" <<'EOF'
version: 2
layers:
  - tool: gitconfig
    src: files/gitconfig
  - tool: tmux.conf
    src: files/tmux.conf
    preference: true
    summary:
      - mouse on   # not part of the line
      - "10000 lines of scrollback"
    position: under
  - tool: vimrc
    preference: true
    summary:
      - line numbers, absolute and relative
      - 'lines wrap at 100 characters: as you type'
    src: files/vimrc
  - tool: ssh_config
    src: files/ssh
    preference: false
register:
  shell: []
EOF
pref_out="$(workbench_manifest_layer_preferences "${PREFDIR}/workbench.yml")"
# shellcheck disable=SC2015
[[ "${pref_out}" == "tmux.conf|under
vimrc|" ]] \
    && ok "workbench_manifest_layer_preferences lists only the preference: true layers, as tool|position" \
    || fail "workbench_manifest_layer_preferences: got '${pref_out}'"
sum_tmux="$(workbench_manifest_layer_summary "${PREFDIR}/workbench.yml" tmux.conf under)"
# shellcheck disable=SC2015
[[ "${sum_tmux}" == 'mouse on
10000 lines of scrollback' ]] \
    && ok "workbench_manifest_layer_summary: lines in order, comments and quotes stripped, and 'position:' after the list still read" \
    || fail "workbench_manifest_layer_summary tmux.conf: got '${sum_tmux}'"
sum_vim="$(workbench_manifest_layer_summary "${PREFDIR}/workbench.yml" vimrc)"
# shellcheck disable=SC2015
[[ "${sum_vim}" == "line numbers, absolute and relative
lines wrap at 100 characters: as you type" ]] \
    && ok "workbench_manifest_layer_summary: position defaults to under; a summary followed by src: ends there" \
    || fail "workbench_manifest_layer_summary vimrc: got '${sum_vim}'"
# shellcheck disable=SC2015
[[ -z "$(workbench_manifest_layer_summary "${PREFDIR}/workbench.yml" gitconfig)" && -z "$(workbench_manifest_layer_summary "${PREFDIR}/workbench.yml" vimrc over)" ]] \
    && ok "workbench_manifest_layer_summary: nothing for a layer with no summary, or at another position" \
    || fail "workbench_manifest_layer_summary returned lines for an unmarked layer"
layer_out="$(workbench_manifest_layer_entries "${PREFDIR}/workbench.yml")"
# shellcheck disable=SC2015
[[ "${layer_out}" == "gitconfig|files/gitconfig||
tmux.conf|files/tmux.conf|under|
vimrc|files/vimrc||
ssh_config|files/ssh||" ]] \
    && ok "workbench_manifest_layer_entries is unchanged by preference: and summary:" \
    || fail "workbench_manifest_layer_entries changed: got '${layer_out}'"
rm -rf "${PREFDIR}"

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
