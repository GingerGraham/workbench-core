#!/usr/bin/env bash
# tests/check-trust-upgrade.sh — D182: a machine that already had a module
# from somewhere else is paused, told once, and never updated by the upgrade.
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
export XDG_DATA_HOME="${WORK}/data" XDG_CONFIG_HOME="${WORK}/config" XDG_CACHE_HOME="${WORK}/cache" HOME="${WORK}/home"
mkdir -p "${HOME}"
# shellcheck source=lib/sync/state.sh
source "${REPO_ROOT}/lib/sync/state.sh"

SRC="${WORK}/src"
mkdir -p "${SRC}/shell"
git init -q -b main "${SRC}"
git -C "${SRC}" config user.email t@t.com
git -C "${SRC}" config user.name Test
release() {
    printf 'version: 2\ncore_api: ">=1.0 <2.0"\nregister:\n  shell:\n    - src: shell/x.sh\n' > "${SRC}/workbench.yml"
    echo "upgrade_fixture() { echo $1; }" > "${SRC}/shell/x.sh"
    git -C "${SRC}" add -A
    git -C "${SRC}" commit -q -m "$1"
    git -C "${SRC}" tag "$1"
}
run() { bash "${WB}" "$@" </dev/null 2>&1; }
on() { workbench_module_conf_get demo TRACK_REF ""; }
row() { run status | awk '$1 == "demo" && $2 == "latest" { print $5 }'; }
shell_says() { bash -ic "source '${REPO_ROOT}/lib/loader.sh'; type -t upgrade_fixture" 2>&1; }

# The state v2.41.1 leaves: installed and up to date, with none of the keys
# this change adds.
release v1.0.0
run add demo "file://${SRC}" --private --accept-third-party >/dev/null
conf="$(workbench_module_conf_path demo)"
grep -Ev '^(PAUSE_NOTED|HELD_VERSION|TRUSTED_REPO)=' "${conf}" > "${conf}.old"
mv "${conf}.old" "${conf}"

for reason in manual scheduled; do
    release "v1.${#reason}.0"
    run __sync-continue "${reason}" "" demo >/dev/null
    if [[ "$(on)" == "v1.0.0" ]]; then
        ok "handed over by an older wb, ${reason}: not updated"
    else
        fail "handed over by an older wb, ${reason}: moved to $(on)"
    fi
done
if [[ "$(row)" == "paused" ]]; then ok "status: SYNC reads paused"; else fail "status: SYNC reads '$(row)'"; fi
if run status | grep "demo paused: .*wb trust demo" >/dev/null; then
    ok "status: says why, and how to change it"
else
    fail "status: no reason under the row"
fi

first="$(shell_says)"
if [[ "${first}" == *"updates are now paused for: demo"* && "${first}" == *"function"* ]]; then
    ok "first new shell: says so, and the module still loads"
else
    fail "first new shell: ${first}"
fi
second="$(shell_says)"
if [[ "${second}" != *"now paused"* && "${second}" == *"function"* ]]; then
    ok "second new shell: quiet, and the module still loads"
else
    fail "second new shell: ${second}"
fi
run update >/dev/null
if [[ "$(shell_says)" != *"now paused"* ]]; then ok "a later update doesn't announce it again"; else fail "announced twice"; fi

run trust demo --yes >/dev/null
run update >/dev/null
if [[ "$(row)" == "true" && "$(on)" == "v1.9.0" ]]; then
    ok "trusted: updates itself again"
else
    fail "trusted: SYNC '$(row)', on $(on)"
fi

run sync disable demo >/dev/null
run trust --revoke demo >/dev/null
if [[ "$(row)" == "false" ]]; then ok "sync turned off by the user still reads false"; else fail "sync off reads '$(row)'"; fi

run add fresh "file://${SRC}" --private --accept-third-party >/dev/null
run update >/dev/null
if [[ "$(shell_says)" != *"now paused"* ]]; then ok "a newly added module isn't announced as paused"; else fail "a new module was announced"; fi

# The update notice: once a day, from what the last update recorded.
release v2.0.0
run update >/dev/null
if [[ -s "$(workbench_module_dir demo)/update.available" ]]; then
    ok "a bare update records the waiting version for a module it didn't touch"
else
    fail "no update.available after a bare update"
fi
rm -f "${XDG_CACHE_HOME}/workbench/update-notice.stamp"   # earlier shells in this suite may have used today's notice
first="$(shell_says)"
if [[ "${first}" == *"updates available for demo"* ]]; then ok "first new shell today: names the module"; else fail "update notice: ${first}"; fi
second="$(shell_says)"
if [[ "${second}" != *"updates available"* ]]; then ok "second new shell today: quiet"; else fail "update notice repeated: ${second}"; fi
# Two days old: BSD date (macOS) and GNU date spell the offset differently.
touch -t "$(date -v-2d +%Y%m%d%H%M 2>/dev/null || date -d '2 days ago' +%Y%m%d%H%M)" "${XDG_CACHE_HOME}/workbench/update-notice.stamp"
if [[ "$(shell_says)" == *"updates available for demo"* ]]; then ok "a day later: says it again"; else fail "no notice after a day"; fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
