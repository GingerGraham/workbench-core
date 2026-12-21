#!/usr/bin/env bash
# tests/check-reserved-names.sh — D180: official module names only ever
# refer to their official repositories, and repository urls compare by one
# canonical form.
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
export XDG_DATA_HOME="${WORK}/data"
export XDG_CONFIG_HOME="${WORK}/config"
export HOME="${WORK}/home"
mkdir -p "${HOME}"

# shellcheck source=lib/sync/state.sh
source "${REPO_ROOT}/lib/sync/state.sh"

canonical() {   # <url> <expected, empty for refused>
    local got
    got="$(workbench_canonical_repo "$1")"
    if [[ "${got}" == "$2" ]]; then
        ok "canonical: $1 -> ${2:-refused}"
    else
        fail "canonical: $1 -> '${got}', expected '${2:-refused}'"
    fi
}
canonical "https://github.com/GingerGraham/workbench-git.git" "github.com/gingergraham/workbench-git"
canonical "https://github.com/gingergraham/Workbench-Git/"    "github.com/gingergraham/workbench-git"
canonical "git@github.com:GingerGraham/workbench-git.git"     "github.com/gingergraham/workbench-git"
canonical "ssh://git@github.com/GingerGraham/workbench-git"   "github.com/gingergraham/workbench-git"
canonical "https://GITHUB.com/GingerGraham/workbench-git"     "github.com/gingergraham/workbench-git"
canonical "https://git.example.com/Team/Sub/Mod.git"          "git.example.com/Team/Sub/Mod"
canonical "file:///srv/mod"                                   "file:/srv/mod"
# Look-alikes must not come out as github.com/gingergraham/workbench-git.
canonical "https://github.com@evil.example/GingerGraham/workbench-git" "evil.example/GingerGraham/workbench-git"
canonical "https://github.com.evil.example/GingerGraham/workbench-git" "github.com.evil.example/GingerGraham/workbench-git"
canonical "https://github.com/GingerGraham/workbench-git/../../evil/x" ""
canonical "https://github.com/GingerGraham/workbench-git/x"   ""
canonical "https://github.com/GingerGraham%2Fworkbench-git/x" ""
canonical "https://github.com/evil/x?GingerGraham/workbench-git" ""
canonical "https://github.com/"                               ""
canonical "https://github.com"                                ""

# A url that never resolves keeps this offline: registration happens before
# the fetch, so "was it registered" is the whole question.
registered_url() { workbench_module_conf_get "$1" REPO_URL ""; }

mkdir -p "${WORK}/impostor"
git init -q -b main "${WORK}/impostor"

out="$(bash "${WB}" add git "file://${WORK}/impostor" </dev/null 2>&1)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" == *"name of an official workbench module"* \
    && "${out}" == *"'wb add git https://github.com/GingerGraham/workbench-git.git'"* && -z "$(registered_url git)" ]]; then
    ok "wb add git <other url>: refused, nothing registered"
else
    fail "wb add git <other url>: rc=${rc}: ${out}"
fi

out="$(bash "${WB}" add git "file://${WORK}/impostor" --fork --accept-third-party </dev/null 2>&1)"
if [[ "$(registered_url git)" == "file://${WORK}/impostor" ]]; then
    ok "wb add git <other url> --fork: registered"
else
    fail "wb add git <other url> --fork: not registered: ${out}"
fi

out="$(bash "${WB}" add mytools "file://${WORK}/impostor" --accept-third-party </dev/null 2>&1)"
if [[ "$(registered_url mytools)" == "file://${WORK}/impostor" ]]; then
    ok "an unofficial name is free to use"
else
    fail "wb add mytools: ${out}"
fi

# A private module's REPO_URL is an ssh alias; the real host is in the
# config file core writes.
mkdir -p "${HOME}/.ssh/config.d" "$(workbench_module_dir priv)"
printf '\nHost workbench-priv\n    HostName git.example.com\n    User git\n' > "${HOME}/.ssh/config.d/10-workbench.conf"
echo "REPO_URL=git@workbench-priv:team/priv.git" > "$(workbench_module_conf_path priv)"
if [[ "$(workbench_module_repo priv)" == "git.example.com/team/priv" ]]; then
    ok "a deploy-key alias resolves to its real host"
else
    fail "alias resolved to '$(workbench_module_repo priv)'"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
