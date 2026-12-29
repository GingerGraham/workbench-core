#!/usr/bin/env bash
# tests/check-git-config-locations.sh — git's two per-user config files, and
# yield_to for git's own ignore and attributes files (docs/decisions-log.md
# D195).
#
# git reads ~/.config/git/config before ~/.gitconfig, so a module's defaults
# must sit ahead of the user's settings in whichever file holds them. Drives
# the deploy loop against a fake module and a scratch HOME, with real git.
#
# Each case starts from an empty HOME: the last one is renamed aside, inside
# this run's temporary directory, so nothing is deleted.
#
# SC2088: '~/...' is quoted on purpose — ledger keys are the literal ~/-form.
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# shellcheck disable=SC2088,SC2015
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${WB_TEST_REPO_ROOT:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

if ! command -v git &>/dev/null; then
    echo "SKIP: git not installed"
    exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/wb-gitloc.XXXXXX")" || exit 1
WORK="$(cd "${WORK}" && pwd -P)" || exit 1

export HOME="${WORK}/home"
export XDG_DATA_HOME="${WORK}/data"
export XDG_CONFIG_HOME="${WORK}/home/.config"
export GIT_CONFIG_NOSYSTEM=1
mkdir -p "${HOME}"

# shellcheck source=bin/wb
source "${REPO_ROOT}/bin/wb" >/dev/null 2>&1
_wb_require core/installers-common.sh files/lifecycle.sh files/layers.sh distribution/snapshot.sh

M=demo
MDIR="$(workbench_module_dir "${M}")"
STAGE="${WORK}/stage"
LOG="${WORK}/run.log"
CASEN=0
SNAPN=0
G="${HOME}/.gitconfig"
X="${HOME}/.config/git/config"
# Where the module's own files land, and git's default ignore file.
MODFILES="${HOME}/.local/share/workbench/modules/demo/files"
OWN_IGNORE="${HOME}/.config/git/ignore"

reset_case() {
    local dir
    CASEN=$((CASEN + 1))
    mkdir -p "${WORK}/done/${CASEN}"
    for dir in "${HOME}" "${STAGE}" "${XDG_DATA_HOME}"; do
        [[ -d "${dir}" ]] && mv "${dir}" "${WORK}/done/${CASEN}/"
    done
    mkdir -p "${HOME}" "${STAGE}/files"
    export XDG_CONFIG_HOME="${HOME}/.config"
    : > "${LOG}"
    printf '[pull]\n\trebase = false\n[color]\n\tui = true\n[include]\n\tpath = ~/.local/share/workbench/modules/demo/files/gitconfig-ignore\n' > "${STAGE}/files/gitconfig"
    printf '[include]\n\tpath = ~/.config/git/project-includes\n' > "${STAGE}/files/contexts"
    printf '*.module-ignored\n' > "${STAGE}/files/ignore"
    printf '[core]\n\texcludesfile = ~/.local/share/workbench/modules/demo/files/ignore\n' > "${STAGE}/files/gitconfig-ignore"
    cat > "${STAGE}/workbench.yml" <<'YAML'
version: 2
core_api: ">=1.6 <2.0"
layers:
  - tool: gitconfig
    src: files/gitconfig
  - tool: gitconfig
    src: files/contexts
    position: over
deploy:
  - src: files/ignore
    dest: ~/.local/share/workbench/modules/demo/files/ignore
    mode: copy
    force: true
  - src: files/gitconfig-ignore
    dest: ~/.local/share/workbench/modules/demo/files/gitconfig-ignore
    mode: link
    yield_to: [~/.config/git/ignore]
YAML
}

deploy_snap() {
    SNAPN=$((SNAPN + 1))
    mkdir -p "${MDIR}/snapshots"
    cp -R "${STAGE}" "${MDIR}/snapshots/s${SNAPN}"
    workbench_snapshot_swap "${M}" "${MDIR}/snapshots/s${SNAPN}" >>"${LOG}" 2>&1
    workbench_deploy_module "${M}" >>"${LOG}" 2>&1
}
redeploy() { workbench_deploy_module "${M}" >>"${LOG}" 2>&1; }

xdg_settings() { mkdir -p "${HOME}/.config/git"; printf '[pull]\n\trebase = true\n' > "${X}"; }
# What git itself resolves for this HOME.
get()    { git -C "${WORK}" config --get "$1" 2>/dev/null; }
all()    { git -C "${WORK}" config --get-all "$1" 2>/dev/null | tr '\n' ' '; }
blocks() { [[ -f "$1" ]] || { echo 0; return 0; }; grep -c ">>> workbench demo/gitconfig $2 >>>" "$1" 2>/dev/null; }
state_of() { workbench_files_ledger_field "${M}" "$1" 3; }
ledger() { cat "$(workbench_files_ledger_path "${M}")" 2>/dev/null; }
show() { echo "--- ~/.gitconfig"; cat "${G}" 2>/dev/null; echo "--- ~/.config/git/config"; cat "${X}" 2>/dev/null; echo "--- ledger"; ledger; echo "--- log"; cat "${LOG}"; }

# The state an install made before this fix leaves: the block in ~/.gitconfig
# and, afterwards, settings of the user's in ~/.config/git/config.
upgrade_start() { reset_case; deploy_snap; xdg_settings; cp "${X}" "${WORK}/x-orig"; : > "${LOG}"; }

# ── 1. settings in ~/.config/git/config only, new install ───────────────────
reset_case; xdg_settings; cp "${X}" "${WORK}/x-orig"; deploy_snap
[[ "$(get pull.rebase)" == "true" ]] && ok "1: your pull.rebase wins" || { fail "1: pull.rebase=$(get pull.rebase)"; show; }
[[ "$(get color.ui)" == "true" ]] && ok "1: a default you don't set still applies" || fail "1: color.ui=$(get color.ui)"
[[ "$(blocks "${X}" under)" == 1 && "$(blocks "${G}" under)" == 0 && "$(blocks "${G}" over)" == 1 ]] \
    && ok "1: under block in ~/.config/git/config, over block in ~/.gitconfig" || { fail "1: blocks in the wrong files"; show; }

# ── 2. deploy again ─────────────────────────────────────────────────────────
cp "${X}" "${WORK}/x1"; cp "${G}" "${WORK}/g1"; ledger > "${WORK}/l1"
redeploy
cmp -s "${X}" "${WORK}/x1" && cmp -s "${G}" "${WORK}/g1" && [[ "$(ledger)" == "$(cat "${WORK}/l1")" ]] \
    && ok "2: a second deploy changes nothing" || { fail "2: something changed"; show; }

# ── 3. a different XDG_CONFIG_HOME (the sync timer) ─────────────────────────
XDG_CONFIG_HOME="${HOME}/elsewhere" workbench_deploy_module "${M}" >>"${LOG}" 2>&1
cmp -s "${X}" "${WORK}/x1" && cmp -s "${G}" "${WORK}/g1" && [[ ! -e "${HOME}/elsewhere/git/config" ]] \
    && ok "3: no second block without your XDG_CONFIG_HOME" || { fail "3: something changed"; show; }

reset_case
OUTSIDE="${WORK}/outside-${CASEN}"
mkdir -p "${OUTSIDE}/git"; printf '[pull]\n\trebase = true\n' > "${OUTSIDE}/git/config"
export XDG_CONFIG_HOME="${OUTSIDE}"; rc=0; deploy_snap || rc=$?
[[ "${rc}" -eq 0 && "$(blocks "${G}" under)" == 1 && "$(blocks "${OUTSIDE}/git/config" under)" == 0 ]] \
    && ok "3: an XDG_CONFIG_HOME outside your home: the block stays in ~/.gitconfig" || { fail "3: rc=${rc}"; show; }

# ── 4. upgrade: under already in ~/.gitconfig ───────────────────────────────
upgrade_start
redeploy
[[ "$(blocks "${X}" under)" == 1 && "$(blocks "${G}" under)" == 0 ]] && ok "4: the block moves" || { fail "4: not moved"; show; }
[[ "$(state_of '~/.config/git/config#under')" == "active" && -z "$(state_of '~/.gitconfig#under')" ]] \
    && ok "4: so does the ledger row" || { fail "4: ledger"; show; }
[[ "$(get pull.rebase)" == "true" && "$(get color.ui)" == "true" ]] && ok "4: yours win" || fail "4: pull.rebase=$(get pull.rebase)"

# ── 5. then restore both layers ─────────────────────────────────────────────
workbench_files_restore "${M}" '~/.config/git/config#under' >>"${LOG}" 2>&1
workbench_files_restore "${M}" '~/.gitconfig#over' >>"${LOG}" 2>&1
cmp -s "${X}" "${WORK}/x-orig" && ok "5: ~/.config/git/config is byte-identical to the start" || { fail "5: xdg differs"; show; }
[[ ! -e "${G}" ]] && ok "5: the ~/.gitconfig core created is removed" || { fail "5: ~/.gitconfig left behind"; show; }

# ── 6. upgrade with the layer skipped, or its block changed ─────────────────
upgrade_start
workbench_files_policy_set "${M}" gitconfig skip
redeploy; redeploy
[[ "$(blocks "${X}" under)" == 0 && "$(blocks "${G}" under)" == 0 ]] && cmp -s "${X}" "${WORK}/x-orig" \
    && ok "6: skipped: no block in either file" || { fail "6: skip"; show; }

upgrade_start
awk '/>>> workbench demo\/gitconfig under >>>/{i=1} !i{print} /<<< workbench demo\/gitconfig under <<</{i=0}' "${G}" > "${WORK}/t"
cat "${WORK}/t" > "${G}"
redeploy; redeploy
[[ "$(blocks "${X}" under)" == 0 && "$(blocks "${G}" under)" == 0 && "$(state_of '~/.gitconfig#under')" == "removed" ]] \
    && ok "6: markers deleted since the last deploy: no block in either file" || { fail "6: removed"; show; }

# Lines inside the block that the ledger doesn't know about yet survive the
# move; an edit to one of core's lines keeps the block where it is.
upgrade_start
awk '{ print } /^\tpath = .*files\/gitconfig"$/ { print "\tpath = ~/mine.inc" }' "${G}" > "${WORK}/t"
cat "${WORK}/t" > "${G}"
redeploy
[[ "$(blocks "${X}" under)" == 1 ]] && git config --file "${G}" --get-all include.path | grep -qx '.*mine.inc' \
    && ok "6: a line added inside the block stays in ~/.gitconfig as the block moves" || { fail "6: added line lost"; show; }

upgrade_start
grep -v 'files/gitconfig"$' "${G}" > "${WORK}/t"; cat "${WORK}/t" > "${G}"; cp "${G}" "${WORK}/g-edited"
redeploy; redeploy
[[ "$(blocks "${X}" under)" == 0 && "$(state_of '~/.gitconfig#under')" == "user" ]] && cmp -s "${G}" "${WORK}/g-edited" \
    && ok "6: a block you edited since the last deploy stays as you left it" || { fail "6: edited"; show; }

# ── 7. nothing of the user's in ~/.config/git/config ────────────────────────
for kind in absent empty comments; do
    reset_case
    mkdir -p "${HOME}/.config/git"
    [[ "${kind}" == "empty" ]] && : > "${X}"
    [[ "${kind}" == "comments" ]] && printf '# nothing set\n\n; here either\n' > "${X}"
    [[ -f "${X}" ]] && cp "${X}" "${WORK}/x-orig"
    deploy_snap
    good=true
    [[ "$(blocks "${G}" under)" == 1 ]] || good=false
    if [[ "${kind}" == "absent" ]]; then
        [[ -e "${X}" ]] && good=false
    else
        cmp -s "${X}" "${WORK}/x-orig" || good=false
    fi
    [[ "${good}" == "true" ]] && ok "7: ${kind}: the block goes in ~/.gitconfig, the other file untouched" || { fail "7: ${kind}"; show; }
done

# ── 8. ~/.config/git/config is a symlink ────────────────────────────────────
linked_xdg() {
    mkdir -p "${HOME}/.config/git" "${HOME}/dotfiles"
    printf '[pull]\n\trebase = true\n' > "${HOME}/dotfiles/gitconfig"
    cp "${HOME}/dotfiles/gitconfig" "${WORK}/x-orig"
    ln -s "${HOME}/dotfiles/gitconfig" "${X}"
}
reset_case; linked_xdg; deploy_snap
cmp -s "${HOME}/dotfiles/gitconfig" "${WORK}/x-orig" && ok "8: the link's target isn't written" || { fail "8: written"; show; }
[[ "$(get pull.rebase)" == "true" ]] && ok "8: yours win" || fail "8: pull.rebase=$(get pull.rebase)"
grep -q 'config/git/config#under|linked' "$(workbench_files_pending_path "${M}")" 2>/dev/null \
    && ok "8: listed as needing a choice" || { fail "8: not pending"; show; }

reset_case; deploy_snap; linked_xdg; redeploy
[[ "$(blocks "${G}" under)" == 0 && "$(get pull.rebase)" == "true" ]] && cmp -s "${HOME}/dotfiles/gitconfig" "${WORK}/x-orig" \
    && ok "8: upgrade: the block leaves ~/.gitconfig and waits for your choice" || { fail "8: upgrade"; show; }

# ── 9. settings in both files ───────────────────────────────────────────────
reset_case; xdg_settings
printf '[pull]\n\trebase = merges\n' > "${G}"
deploy_snap
[[ "$(all pull.rebase)" == "false true merges " ]] \
    && ok "9: order is defaults, ~/.config/git/config, ~/.gitconfig" || { fail "9: $(all pull.rebase)"; show; }

# ── 10. ~/.gitconfig renamed to ~/.config/git/config after installing ───────
reset_case; printf '[pull]\n\trebase = true\n' > "${G}"; deploy_snap
mkdir -p "${HOME}/.config/git"; mv "${G}" "${X}"
get color.ui >/dev/null && ok "10: git still works after the rename" || { fail "10: git fails"; show; }
redeploy
[[ "$(get pull.rebase)" == "true" && "$(blocks "${X}" under)" == 1 ]] \
    && ok "10: and after the next deploy, with one under block" || { fail "10: after deploy"; show; }

# ── 11. your own ~/.config/git/ignore ───────────────────────────────────────
reset_case; mkdir -p "${HOME}/.config/git"; printf '*.mine\n' > "${OWN_IGNORE}"; deploy_snap
git init -q "${WORK}/repo11"; touch "${WORK}/repo11/a.mine" "${WORK}/repo11/b.module-ignored"
out="$(git -C "${WORK}/repo11" status --porcelain)"
[[ "${out}" != *a.mine* && "${out}" == *b.module-ignored* && ! -e "${MODFILES}/gitconfig-ignore" ]] \
    && ok "11: yours is used, the module's isn't" || { fail "11: ${out}"; show; }
grep -q '\.config/git/ignore' "${LOG}" && ok "11: the log says so" || { fail "11: log"; show; }

# ── 12. then 'wb files use', then restore ───────────────────────────────────
line="$(workbench_files_targets "${M}" | grep 'files/gitconfig-ignore')"
workbench_files_use "${M}" "${line}" >>"${LOG}" 2>&1
[[ ! -e "${OWN_IGNORE}" && -e "${MODFILES}/gitconfig-ignore" && "$(get core.excludesfile)" == *modules/demo/files/ignore ]] \
    && ok "12: use: yours is moved aside and the module's applies" || { fail "12: use"; show; }
workbench_files_restore "${M}" "~/.local/share/workbench/modules/demo/files/gitconfig-ignore" >>"${LOG}" 2>&1
[[ "$(cat "${OWN_IGNORE}" 2>/dev/null)" == "*.mine" && ! -e "${MODFILES}/gitconfig-ignore" ]] \
    && ok "12: restore puts yours back" || { fail "12: restore"; show; }

# ── 13 and 14. only those two paths, and only in yield_to ───────────────────
manifest_with() { # <file> <dest> [<yield_to list>]
    printf 'version: 2\ncore_api: ">=1.6 <2.0"\ndeploy:\n  - src: f\n    dest: %s\n' "$2" > "$1"
    if [[ -n "${3:-}" ]]; then printf '    yield_to: [%s]\n' "$3" >> "$1"; fi
}
refused() { # <label> <dest> [<yield_to>]
    manifest_with "${WORK}/bad.yml" "$2" "${3:-}"
    if workbench_manifest_paths_safe "${WORK}/bad.yml" "${M}" >/dev/null 2>&1; then
        fail "$1: accepted by the engine"
    else
        ok "$1: refused by the engine"
    fi
    if bash "${REPO_ROOT}/lib/manifest/validate.sh" "${WORK}/bad.yml" >/dev/null 2>&1; then
        fail "$1: accepted by validate.sh"
    else
        ok "$1: refused by validate.sh"
    fi
}
reset_case
printf 'x\n' > "${WORK}/f"
for p in '~/.config/git/config' '~/.config/git/hooks/x' '~/.gitconfig' '~/.ssh/config'; do
    refused "13: yield_to ${p}" '~/.local/share/demo/f' "${p}"
done
refused "14: dest ~/.config/git/ignore" '~/.config/git/ignore'
manifest_with "${WORK}/good.yml" '~/.local/share/demo/f' '~/.config/git/ignore, ~/.config/git/attributes'
workbench_manifest_paths_safe "${WORK}/good.yml" "${M}" >"${LOG}" 2>&1 \
    && bash "${REPO_ROOT}/lib/manifest/validate.sh" "${WORK}/good.yml" >>"${LOG}" 2>&1 \
    && ok "13: ignore and attributes are accepted in yield_to" || { fail "13: good manifest refused"; cat "${LOG}"; }

# ── 15–21. settings added since the last deploy: every command acts on the
# block where it is, or moves it first ───────────────────────────────────────
files() { ( _wb_cmd_files "$@" ) </dev/null >"${WORK}/out" 2>&1; }
window() { upgrade_start; workbench_module_conf_set "${M}" REGISTERED true; }

window; files status "${M}"
grep -qE 'gitconfig +~/\.gitconfig +under +[^ ]+ +active' "${WORK}/out" \
    && ok "15: status names the file the block is in" || { fail "15: status"; cat "${WORK}/out"; }

window; files policy "${M}" gitconfig skip
[[ "$(get pull.rebase)" == "true" && "$(blocks "${G}" under)" == 0 && "$(blocks "${X}" under)" == 0 ]] \
    && ok "16: skip removes the block from ~/.gitconfig" || { fail "16: skip"; show; }
deploy_snap; deploy_snap
[[ "$(blocks "${G}" under)" == 0 && "$(blocks "${X}" under)" == 0 ]] \
    && ok "16: and it stays out" || { fail "16: the block came back"; show; }

window; files restore "${M}" gitconfig --yes; deploy_snap
[[ "$(get pull.rebase)" == "true" && "$(blocks "${G}" under)" == 0 && "$(blocks "${X}" under)" == 0 ]] \
    && ok "17: restore removes the block from ~/.gitconfig" || { fail "17: restore"; show; }

window; files use "${M}" gitconfig --yes
grep -qF '~/.config/git/config: ' "${WORK}/out" && ! grep -qE '^  ~/\.gitconfig: ' "${WORK}/out" \
    && ok "18: the use preview names the file it replaces" || { fail "18: preview"; cat "${WORK}/out"; }
[[ "$(blocks "${G}" under)" == 0 && "$(blocks "${X}" under)" == 1 && "$(blocks "${G}" over)" == 1 ]] \
    && ok "18: one block afterwards, the over block still in ~/.gitconfig" || { fail "18: blocks"; show; }
files restore "${M}" gitconfig --yes
cmp -s "${X}" "${WORK}/x-orig" && ok "18: restore gives your file back unchanged" || { fail "18: restore after use"; show; }

window; files settle "${M}"
[[ "$(get pull.rebase)" == "true" && "$(blocks "${G}" under)" == 0 && "$(blocks "${X}" under)" == 1 ]] \
    && ok "19: settle moves the block" || { fail "19: settle"; show; }
cp "${X}" "${WORK}/x1"; cp "${G}" "${WORK}/g1"; files settle "${M}"
cmp -s "${X}" "${WORK}/x1" && cmp -s "${G}" "${WORK}/g1" && ok "19: a second settle changes nothing" || { fail "19: second settle"; show; }

# What core 2.49.0 left behind: skipped, the block still in ~/.gitconfig.
window
workbench_files_policy_set "${M}" gitconfig skip
workbench_files_ledger_set "${M}" '~/.config/git/config#under' layer user - -
deploy_snap
[[ "$(get pull.rebase)" == "true" && "$(blocks "${G}" under)" == 0 && "$(blocks "${G}" over)" == 1 ]] \
    && ok "20: a block 2.49.0 left after skip is removed" || { fail "20: stray block"; show; }

window; mkdir -p "${HOME}/dot"; mv "${X}" "${HOME}/dot/config"; ln -s "${HOME}/dot/config" "${X}"
files settle "${M}"; files status "${M}"
cmp -s "${HOME}/dot/config" "${WORK}/x-orig" && [[ "$(get pull.rebase)" == "true" && "$(blocks "${G}" under)" == 0 ]] \
    && grep -q "wb files resolve ${M} gitconfig" "${WORK}/out" \
    && ok "21: a symlinked ~/.config/git/config isn't written, and is listed as waiting" || { fail "21: symlink"; cat "${WORK}/out"; show; }

# ── 22–30. 'use' replaces only the settings the module sets ─────────────────
mine() {
    printf '[user]\n\temail = x@example.invalid\n\tsigningkey = ssh-ed25519 AAAA\n[gpg]\n\tformat = ssh\n[commit]\n\tgpgsign = true\n'
    printf '# my pull settings\n[pull]\n\trebase = merges\n\tff = only\n[alias]\n\tco = checkout\n'
    printf '[credential "https://git.example"]\n\thelper = !my-helper\n[filter "lfs"]\n\trequired = true\n'
}
use_start() { mine > "${G}"; cp "${G}" "${WORK}/g-orig"; deploy_snap; workbench_module_conf_set "${M}" REGISTERED true; }
kept() {
    [[ "$(get alias.co)" == "checkout" && "$(get pull.ff)" == "only" && "$(get gpg.format)" == "ssh" \
        && "$(get commit.gpgsign)" == "true" && "$(get filter.lfs.required)" == "true" \
        && "$(get credential.https://git.example.helper)" == '!my-helper' ]]
}

reset_case; use_start; files use "${M}" gitconfig --yes
[[ "$(get pull.rebase)" == "false" ]] && ok "22: use: the module's pull.rebase applies" || { fail "22: pull.rebase=$(get pull.rebase)"; show; }
kept && grep -q '^# my pull settings' "${G}" && ok "22: everything else of yours stays" || { fail "22: lost settings"; show; }
grep -qF "replace pull.rebase (yours: merges, workbench's: false)" "${WORK}/out" \
    && ok "22: the preview says what it replaces" || { fail "22: preview"; cat "${WORK}/out"; }
files restore "${M}" all --yes
cmp -s "${G}" "${WORK}/g-orig" && ok "22: restore all gives your file back unchanged, with no block left in it" || { fail "22: restore all"; show; }

reset_case; xdg_settings; cp "${X}" "${WORK}/x-orig"; use_start; files use "${M}" gitconfig --yes
[[ "$(get pull.rebase)" == "false" ]] && kept && [[ "$(blocks "${G}" over)" == 1 ]] \
    && ok "23: settings in both files: the module's applies, the rest stays" || { fail "23: use, both files"; show; }
grep -q '^  ~/\.gitconfig: ' "${WORK}/out" && ok "23: the preview names both files" || { fail "23: preview"; cat "${WORK}/out"; }
files use "${M}" gitconfig --yes; files restore "${M}" all --yes
cmp -s "${G}" "${WORK}/g-orig" && cmp -s "${X}" "${WORK}/x-orig" \
    && ok "24: use twice, then restore all: both files back unchanged" || { fail "24: restore both"; show; }

reset_case; xdg_settings; use_start; files use "${M}" gitconfig --yes
git config --file "${G}" alias.added log; files restore "${M}" gitconfig --yes
[[ "$(get alias.added)" == "log" ]] && grep -q "added since" "${WORK}/out" \
    && ok "25: restore keeps a setting you added after use, and says where the backup is" || { fail "25: added since"; cat "${WORK}/out"; show; }

reset_case; printf '[alias]\n\tco = checkout\n' > "${G}"; deploy_snap; workbench_module_conf_set "${M}" REGISTERED true
files use "${M}" gitconfig --yes
grep -q "none of them clash" "${WORK}/out" && [[ "$(get alias.co)" == "checkout" ]] \
    && ok "26: nothing clashes: nothing is removed" || { fail "26: no clash"; cat "${WORK}/out"; }

reset_case; printf '[pull]\n\trebase = true\n' > "${HOME}/extra"; use_start
printf '[include]\n\tpath = ~/extra\n' >> "${G}"; files use "${M}" gitconfig --yes
grep -q "pull.rebase is still 'true'.*extra" "${WORK}/out" \
    && ok "27: a file you include that still wins is named" || { fail "27: still set"; cat "${WORK}/out"; }

reset_case; xdg_settings; use_start; mkdir -p "${HOME}/dot"; mv "${G}" "${HOME}/dot/gitconfig"; ln -s "${HOME}/dot/gitconfig" "${G}"
files use "${M}" gitconfig --yes
[[ -L "${G}" && "$(get pull.rebase)" == "false" ]] && kept && grep -q 'write through the link' "${WORK}/out" \
    && ok "28: a symlinked ~/.gitconfig stays a link" || { fail "28: symlink"; cat "${WORK}/out"; show; }

reset_case; use_start; printf '[core]\n\texcludesfile = ~/mine\n' >> "${G}"; files use "${M}" gitconfig --yes
[[ "$(git config --file "${G}" core.excludesfile)" == "~/mine" ]] \
    && ok "29: your own ignore file setting stays" || { fail "29: core.excludesfile"; show; }

reset_case; use_start
# shellcheck disable=SC2317,SC2329  # command() is called by the code under test
( command() { [[ "$1" == "-v" && "$2" == "git" ]] && return 1; builtin command "$@"; }; files use "${M}" gitconfig --yes )
grep -q "git isn't installed" "${WORK}/out" && kept && [[ "$(get pull.rebase)" == "merges" ]] \
    && ok "30: without git nothing of yours is removed" || { fail "30: no git"; cat "${WORK}/out"; show; }

# A file with no final newline must not run into the block that follows it.
reset_case; xdg_settings; printf '[alias]\n\tco = checkout\n[pull]\n\trebase = merges' > "${G}"; cp "${G}" "${WORK}/g-orig"
deploy_snap; workbench_module_conf_set "${M}" REGISTERED true
files use "${M}" gitconfig --yes; files restore "${M}" gitconfig --yes
[[ "$(get pull.rebase)" == "merges" && "$(blocks "${G}" over)" == 1 ]] && git config --file "${G}" --list >/dev/null \
    && ok "31: restore with no final newline: the over block stays on its own lines" || { fail "31: block after unterminated line"; show; }

# ── 32–38. 'use', then the block goes, then 'restore' ───────────────────────
reset_case; use_start; files use "${M}" gitconfig --yes; files policy "${M}" gitconfig skip
grep -q "wb files restore ${M} gitconfig" "${WORK}/out" \
    && ok "32: skip after use says how to get your settings back" || { fail "32: hint"; cat "${WORK}/out"; }
files restore "${M}" gitconfig --yes
[[ "$(get pull.rebase)" == "merges" ]] && kept && ! grep -q "remove workbench's" "${WORK}/out" \
    && ok "32: restore after skip puts them back" || { fail "32: use, skip, restore"; cat "${WORK}/out"; show; }
files restore "${M}" gitconfig --yes
grep -q "nothing of workbench's to restore" "${WORK}/out" && ! grep -q "about to put back" "${WORK}/out" \
    && ok "33: a second restore says there's nothing, with no preview" || { fail "33: second restore"; cat "${WORK}/out"; }
deploy_snap
[[ "$(blocks "${G}" under)" == 0 && "$(get pull.rebase)" == "merges" ]] \
    && ok "33: and the block stays out" || { fail "33: block came back"; show; }

reset_case; xdg_settings; cp "${X}" "${WORK}/x-orig"; use_start
files use "${M}" gitconfig --yes; files policy "${M}" gitconfig skip; files restore "${M}" all --yes
cmp -s "${G}" "${WORK}/g-orig" && cmp -s "${X}" "${WORK}/x-orig" \
    && ok "34: both files, use, skip, restore all: both back unchanged" || { fail "34: both files"; cat "${WORK}/out"; show; }

reset_case; use_start; files use "${M}" gitconfig --yes; files policy "${M}" gitconfig skip
git config --file "${G}" alias.added log; files restore "${M}" gitconfig --yes
[[ "$(get alias.added)" == "log" ]] && grep -q "added since" "${WORK}/out" \
    && ok "35: a setting added after skip is kept, and the backup is named" || { fail "35: added after skip"; cat "${WORK}/out"; show; }

reset_case; use_start; files policy "${M}" gitconfig skip
grep -q "wb files restore" "${WORK}/out" && fail "36: hint without a backup" || ok "36: skip without use: no hint"
files restore "${M}" gitconfig --yes
grep -q "nothing of workbench's to restore" "${WORK}/out" \
    && ok "36: and nothing to restore" || { fail "36: restore"; cat "${WORK}/out"; }

# You edited the block after 'use': it's yours, and restore leaves it.
reset_case; use_start; files use "${M}" gitconfig --yes
awk '/>>> workbench .*under/ { inb = 1 } inb && /path =/ { inb = 0; next } { print }' "${G}" > "${WORK}/t"; cat "${WORK}/t" > "${G}"
deploy_snap; cp "${G}" "${WORK}/edited"; files restore "${M}" gitconfig --yes
cmp -s "${G}" "${WORK}/edited" && ok "37: a block you edited is left alone" || { fail "37: edited block"; cat "${WORK}/out"; show; }

# You deleted the block after 'use': the backup can still be put back.
reset_case; use_start; files use "${M}" gitconfig --yes
awk '/>>> workbench .*under/ { inb = 1 } !inb { print } /<<< workbench .*under/ { inb = 0 }' "${G}" > "${WORK}/t"; cat "${WORK}/t" > "${G}"
deploy_snap; files restore "${M}" gitconfig --yes
[[ "$(get pull.rebase)" == "merges" && "$(blocks "${G}" under)" == 0 ]] && kept \
    && ok "38: a block you deleted: restore puts your settings back" || { fail "38: deleted block"; cat "${WORK}/out"; show; }

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks failed. Working files: ${WORK}"
exit 1
