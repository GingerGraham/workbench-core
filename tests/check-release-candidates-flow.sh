#!/usr/bin/env bash
# tests/check-release-candidates-flow.sh — D188: the sync engine with
# release candidates, against a local repository. 'latest' never adopts a
# candidate; 'rc' adopts one, then the release that follows it; 'wb track
# --latest' from a candidate goes back to the release, which can be older.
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
mkdir -p "${SRC}/shell"
git init -q -b main "${SRC}"
git -C "${SRC}" config user.email t@t.com
git -C "${SRC}" config user.name Test
release() {   # <tag> <text>
    printf 'version: 2\ncore_api: ">=1.0 <2.0"\nregister:\n  shell:\n    - src: shell/x.sh\n' > "${SRC}/workbench.yml"
    echo "# $2" > "${SRC}/shell/x.sh"
    git -C "${SRC}" add -A
    git -C "${SRC}" commit -q -m "$1"
    git -C "${SRC}" tag "$1"
}
deployed() { workbench_module_conf_get demo TRACK_REF ""; }
mode()     { workbench_module_conf_get demo TRACK_MODE latest; }
update()   { bash "${WB}" update demo </dev/null 2>&1; }

release v1.0.0 one
bash "${WB}" add demo "file://${SRC}" --private --accept-third-party </dev/null >/dev/null 2>&1
if [[ "$(deployed)" == "v1.0.0" ]]; then ok "add: on the release"; else fail "add: on '$(deployed)'"; fi

release v1.1.0-rc.1 candidate-one
update >/dev/null
if [[ "$(deployed)" == "v1.0.0" ]]; then ok "latest: a candidate is not adopted"; else fail "latest adopted '$(deployed)'"; fi

out="$(bash "${WB}" track demo --rc </dev/null 2>&1)"
if [[ "$(deployed)" == "v1.1.0-rc.1" && "$(mode)" == "rc" ]]; then
    ok "track --rc: adopts the candidate"
else
    fail "track --rc: on '$(deployed)', mode '$(mode)': ${out}"
fi

release v1.1.0-rc.2 candidate-two
update >/dev/null
if [[ "$(deployed)" == "v1.1.0-rc.2" ]]; then ok "rc: moves to the next candidate"; else fail "rc: on '$(deployed)'"; fi

release v1.1.0 final
update >/dev/null
if [[ "$(deployed)" == "v1.1.0" && "$(mode)" == "rc" ]]; then
    ok "rc: the release beats its own candidates, and the module stays on rc"
else
    fail "rc: on '$(deployed)', mode '$(mode)'"
fi

release v1.2.0-rc.1 next-candidate
update >/dev/null
if [[ "$(deployed)" == "v1.2.0-rc.1" ]]; then ok "rc: a candidate of the next version is adopted"; else fail "rc: on '$(deployed)'"; fi

out="$(bash "${WB}" track demo --latest </dev/null 2>&1)"
if [[ "$(deployed)" == "v1.1.0" && "$(mode)" == "latest" && "${out}" == *"older version"* ]]; then
    ok "track --latest from a candidate: back on the release, and the older version is said"
else
    fail "track --latest: on '$(deployed)', mode '$(mode)': ${out}"
fi

out="$(update)"
if [[ "$(deployed)" == "v1.1.0" ]]; then ok "latest: stays on the release, the candidate is ignored"; else fail "latest: on '$(deployed)': ${out}"; fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
