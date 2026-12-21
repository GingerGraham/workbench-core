#!/usr/bin/env bash
# tests/check-wb-settings-env.sh — docs/decisions-log.md D173 acceptance check.
#
# A WORKBENCH_* setting in settings.sh, or in a module's overrides file, needs
# no 'export' to reach 'wb' and the installers it runs. The environment still
# wins, the files can't print into wb's output, read its input or end it, and
# the background 'sync run-if-due' doesn't run them.
#
# Every 'wb' call is a fresh 'bash bin/wb' subprocess, as a user runs it.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# shellcheck disable=SC2015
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

# Nothing from the caller's own setup may answer for the files under test.
unset WORKBENCH_ALLOW_AUR WORKBENCH_BITWARDEN_SOURCE WORKBENCH_DEBUG \
    WORKBENCH_FROM_MODULE WORKBENCH_AVAILABILITY_TIMEOUT_SECONDS

LOCAL="${XDG_CONFIG_HOME}/workbench/local"
SETTINGS="${LOCAL}/settings.sh"

WB="${REPO_ROOT}/bin/wb"
# shellcheck source=bin/wb
source "${WB}" >"${WORK}/source.log" 2>&1
_wb_require modules/add.sh

# A module whose installer and predicate report what they can see.
git init -q --bare "${WORK}/probe.git"
git clone -q "${WORK}/probe.git" "${WORK}/src" 2>/dev/null
(
    cd "${WORK}/src" || exit 1
    git config user.email t@t.com
    git config user.name Test
    mkdir -p shell
    cat > shell/installers.sh <<'EOF'
install-probe() {
    printf 'aur=<%s>\n' "${WORKBENCH_ALLOW_AUR-unset}"
    printf 'bitwarden=<%s>\n' "${WORKBENCH_BITWARDEN_SOURCE-unset}"
    printf 'module=<%s>\n' "${WORKBENCH_FROM_MODULE-unset}"
    printf 'timeout=<%s>\n' "${WORKBENCH_AVAILABILITY_TIMEOUT_SECONDS-unset}"
    printf 'other=<%s>\n' "${PROBE_PLAIN-unset}"
    printf 'child=<%s>\n' "$(bash -c 'printf %s "${WORKBENCH_ALLOW_AUR-unset}"')"
}
installed-probe() { [[ "${WORKBENCH_ALLOW_AUR:-}" == "true" ]]; }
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
workbench_cmd_add probe "${WORK}/probe.git" --private --accept-third-party >"${WORK}/add.log" 2>&1
if [[ -s "${XDG_DATA_HOME}/workbench/modules/probe/installers.list" ]]; then
    ok "fixture module registered"
else
    fail "fixture module did not register"
    cat "${WORK}/add.log"
fi

# settings <content> — the whole of settings.sh. overrides/ is emptied.
settings() {
    rm -rf "${LOCAL}"
    mkdir -p "${LOCAL}/overrides"
    printf '%s\n' "$1" > "${SETTINGS}"
}
run_probe() { OUT="$(bash "${WB}" tools install probe 2>&1)"; RC=$?; }
has() { [[ "${OUT}" == *"$1"* ]]; }

# ── the template, with the documented line uncommented as written ─────────
rm -rf "${LOCAL}"
_wb_scaffold_local_overrides >/dev/null 2>&1
run_probe
has "aur=<unset>" && ok "a fresh template sets nothing" || fail "fresh template: ${OUT}"

sed 's/^# WORKBENCH_ALLOW_AUR=true$/WORKBENCH_ALLOW_AUR=true/' "${SETTINGS}" > "${SETTINGS}.new"
mv "${SETTINGS}.new" "${SETTINGS}"
grep -qx 'WORKBENCH_ALLOW_AUR=true' "${SETTINGS}" \
    && ok "the template offers WORKBENCH_ALLOW_AUR=true" \
    || fail "the template's WORKBENCH_ALLOW_AUR line changed"
run_probe
has "aur=<true>" && ok "uncommented without export, it reaches the installer" || fail "installer: ${OUT}"
has "child=<true>" && ok "and a program the installer runs" || fail "installer's child: ${OUT}"

OUT="$(bash "${WB}" tools list --status 2>&1)"
[[ "${OUT}" =~ [[:space:]]probe[[:space:]]+installed ]] \
    && ok "it reaches the installed-<name> predicate" || fail "predicate: ${OUT}"

# ── other forms and precedence ───────────────────────────────────────────
settings 'export WORKBENCH_ALLOW_AUR=true'
run_probe
has "aur=<true>" && ok "the export form still works" || fail "export form: ${OUT}"

settings 'WORKBENCH_ALLOW_AUR=true'
OUT="$(WORKBENCH_ALLOW_AUR=false bash "${WB}" tools install probe 2>&1)"
has "aur=<false>" && ok "a value in wb's environment wins over settings.sh" || fail "environment: ${OUT}"

settings 'WORKBENCH_AVAILABILITY_TIMEOUT_SECONDS=7'
run_probe
has "timeout=<7>" && ok "a setting wins over wb's own default" || fail "default: ${OUT}"

# shellcheck disable=SC2016  # expanded when wb reads the file
settings 'if [[ -n "${WORKBENCH_OS:-}" ]]; then WORKBENCH_BITWARDEN_SOURCE="native for ${WORKBENCH_OS}"; fi'
run_probe
[[ "${OUT}" =~ bitwarden=\<native\ for\ (Linux|Mac)\> ]] \
    && ok "settings.sh can test the platform variables; spaces survive" || fail "platform: ${OUT}"

settings $'WORKBENCH_BITWARDEN_SOURCE="it\'s \\"quoted\\" \\$(touch nope)"\nPROBE_PLAIN=1'
run_probe
has "bitwarden=<it's \"quoted\" \$(touch nope)>" \
    && ok "quotes and \$() arrive as text" || fail "quoting: ${OUT}"
has "other=<unset>" && ok "only WORKBENCH_* names are exported" || fail "other names: ${OUT}"

# ── module overrides files ───────────────────────────────────────────────
settings ''
printf '%s\n' 'WORKBENCH_FROM_MODULE=module' 'WORKBENCH_BITWARDEN_SOURCE=module' \
    > "${LOCAL}/overrides/probe.sh"
run_probe
has "module=<module>" && ok "a module overrides file reaches the installer" || fail "overrides: ${OUT}"

printf '%s\n' 'WORKBENCH_BITWARDEN_SOURCE=mine' > "${SETTINGS}"
run_probe
has "bitwarden=<mine>" && ok "settings.sh wins over a module overrides file" || fail "order: ${OUT}"

printf '%s\n' 'if then' > "${LOCAL}/overrides/broken.sh"
run_probe
[[ "${RC}" -eq 0 ]] && has "module=<module>" \
    && ok "a broken overrides file is skipped" || fail "broken override (rc ${RC}): ${OUT}"

# ── what the files can't do to wb ────────────────────────────────────────
settings $'echo settings-stdout\necho settings-stderr >&2\nread -r WORKBENCH_BITWARDEN_SOURCE\nWORKBENCH_ALLOW_AUR=true'
OUT="$(printf 'from-stdin\n' | bash "${WB}" tools install probe 2>&1)"
has "aur=<true>" && ! has "settings-std" \
    && ok "settings.sh output stays out of wb's" || fail "output: ${OUT}"
! has "from-stdin" && ok "settings.sh can't read wb's input" || fail "stdin: ${OUT}"

settings $'WORKBENCH_ALLOW_AUR=true\nexit 3'
run_probe
[[ "${RC}" -eq 0 ]] && has "aur=<" \
    && ok "'exit' in settings.sh doesn't end wb" || fail "exit (rc ${RC}): ${OUT}"

settings $'set -eu\nIFS=,\nWORKBENCH_ALLOW_AUR=true'
run_probe
[[ "${RC}" -eq 0 ]] && has "aur=<true>" \
    && ok "shell options set in settings.sh don't break the read" || fail "options (rc ${RC}): ${OUT}"

# A job's copy of an open pipe must not matter. The second form is a forked
# shell rather than a new program, so it keeps every descriptor it was given.
for job in 'sleep 30' '{ sleep 30; :; }'; do
    settings "${job} &"$'\nprintf %s "$!" > "${HOME}/sleeper"\nWORKBENCH_ALLOW_AUR=true'
    start=${SECONDS}
    run_probe
    took=$((SECONDS - start))
    [[ -f "${HOME}/sleeper" ]] && kill "$(cat "${HOME}/sleeper")" 2>/dev/null
    rm -f "${HOME}/sleeper"
    [[ "${took}" -lt 20 ]] && has "aur=<true>" \
        && ok "a background '${job}' in settings.sh doesn't hold wb up" \
        || fail "background '${job}' (${took}s): ${OUT}"
done

# ── commands that don't read them ────────────────────────────────────────
# shellcheck disable=SC2016  # expanded when wb reads the file
settings 'touch "${HOME}/settings-ran"'
rm -f "${HOME}/settings-ran"
bash "${WB}" sync run-if-due >/dev/null 2>&1
[[ ! -e "${HOME}/settings-ran" ]] \
    && ok "'wb sync run-if-due' doesn't run settings.sh" || fail "run-if-due ran settings.sh"
_WB_SKIP_SETTINGS=true bash "${WB}" apply --no-such-option >/dev/null 2>&1
[[ ! -e "${HOME}/settings-ran" ]] \
    && ok "nor does a 'wb apply' that run-if-due starts" || fail "the timer's child ran settings.sh"
bash "${WB}" __complete tools >/dev/null 2>&1
[[ ! -e "${HOME}/settings-ran" ]] \
    && ok "tab completion doesn't run settings.sh" || fail "completion ran settings.sh"
bash "${WB}" status >/dev/null 2>&1
[[ -e "${HOME}/settings-ran" ]] && ok "'wb status' reads it" || fail "status did not read settings.sh"

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks failed."
exit 1
