#!/usr/bin/env bash
# tests/check-moved-tag.sh — D180: a release tag that names a different
# commit from the one this host deployed is refused, on the scheduled and
# the interactive path, for 'latest' and for 'tag:' pins.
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

export XDG_DATA_HOME="${WORK}/data"
export XDG_CONFIG_HOME="${WORK}/config"
export HOME="${WORK}/home"
mkdir -p "${HOME}" "${XDG_CONFIG_HOME}/workbench/core"
# No cooldown: a refusal below has to come from the moved-tag check.
echo "RELEASE_COOLDOWN_DAYS=0" > "${XDG_CONFIG_HOME}/workbench/core/scheduler.conf"

# shellcheck source=lib/sync/engine.sh
source "${REPO_ROOT}/lib/sync/engine.sh"

LOG="${XDG_DATA_HOME}/workbench/adoption.log"
SRC="${WORK}/src"

git init -q -b main "${SRC}"
git -C "${SRC}" config user.email t@t.com
git -C "${SRC}" config user.name Test

# commit_and_tag <content> <tag> — commit, then create or move <tag>.
commit_and_tag() {
    echo "$1" > "${SRC}/file.txt"
    git -C "${SRC}" add -A
    git -C "${SRC}" commit -q -m "$1"
    git -C "${SRC}" tag -f "$2" >/dev/null 2>&1
}

setup_module() {
    mkdir -p "$(workbench_module_dir "$1")"
    cat > "$(workbench_module_conf_path "$1")" <<EOT
REPO_URL=file://${SRC}
PRIVATE=true
TRACK_MODE=$2
REGISTERED=true
SYNC_ENABLED=true
EOT
}

deployed() { cat "$(workbench_module_current_dir "$1")/file.txt" 2>/dev/null; }

commit_and_tag one v1.0.0
setup_module latest-mod latest
setup_module pinned-mod tag:v1.0.0
workbench_sync_module latest-mod manual >/dev/null 2>&1
workbench_sync_module pinned-mod manual >/dev/null 2>&1
if [[ "$(deployed latest-mod)" == "one" && "$(deployed pinned-mod)" == "one" ]]; then
    ok "both modules start on v1.0.0"
else
    fail "setup: v1.0.0 did not deploy"
fi

commit_and_tag two v1.0.0
for mod in latest-mod pinned-mod; do
    for reason in scheduled manual; do
        out="$(workbench_sync_module "${mod}" "${reason}" 2>&1)"
        rc=$?
        if [[ "${rc}" -ne 0 && "$(deployed "${mod}")" == "one" && "${out}" == *"has moved upstream"* ]]; then
            ok "${mod}, ${reason}: moved tag refused, old version stays"
        else
            fail "${mod}, ${reason}: rc=${rc}, deployed '$(deployed "${mod}")': ${out}"
        fi
    done
    if [[ "$(awk -F'\t' -v m="${mod}" '$2 == "moved-tag-refused" && $3 == m' "${LOG}" | wc -l | tr -d ' ')" == "1" ]]; then
        ok "${mod}: the refusal is in adoption.log once, not once per cycle"
    else
        fail "${mod}: moved-tag-refused rows in adoption.log aren't exactly one"
    fi
done

held="$(workbench_module_conf_get latest-mod HELD_VERSION "")"
if [[ "${held}" == "v1.0.0|"*"|its tag was moved to another commit" ]]; then
    ok "what is held, and why, is on record for 'wb status'"
else
    fail "HELD_VERSION is '${held}'"
fi

if bash "${REPO_ROOT}/bin/wb" status 2>&1 | grep "latest-mod held: the changed v1.0.0 isn't installed" >/dev/null; then
    ok "wb status tells the refused v1.0.0 from the one in use"
else
    fail "wb status doesn't show the hold clearly"
fi

# A new release is a different tag, so it is adopted and clears the hold.
commit_and_tag three v1.0.1
workbench_sync_module latest-mod manual >/dev/null 2>&1
if [[ "$(deployed latest-mod)" == "three" && -z "$(workbench_module_conf_get latest-mod HELD_VERSION "")" ]]; then
    ok "a newer tag is adopted and clears the hold"
else
    fail "newer tag: deployed '$(deployed latest-mod)', hold '$(workbench_module_conf_get latest-mod HELD_VERSION "")'"
fi

# The documented way to accept a moved tag: pin the commit by name.
moved_sha="$(git -C "${SRC}" rev-parse 'v1.0.0^{commit}')"
workbench_module_conf_set pinned-mod TRACK_MODE "commit:${moved_sha}"
workbench_sync_module pinned-mod track >/dev/null 2>&1
if [[ "$(deployed pinned-mod)" == "two" ]]; then
    ok "pinning the new commit accepts it"
else
    fail "pinning the new commit: deployed '$(deployed pinned-mod)'"
fi

# A moving branch is the point of branch tracking.
setup_module branch-mod branch:main
workbench_sync_module branch-mod manual >/dev/null 2>&1
commit_and_tag four v1.0.2
workbench_sync_module branch-mod manual >/dev/null 2>&1
if [[ "$(deployed branch-mod)" == "four" ]]; then
    ok "branch tracking still follows a moving branch"
else
    fail "branch tracking: deployed '$(deployed branch-mod)'"
fi

# An abbreviated sha on record is the same commit, not a move.
if _wb_tag_moved tag v1 0123456789abcdef0123456789abcdef01234567 0123456 v1; then
    fail "an abbreviated sha of the same commit counted as a move"
else
    ok "an abbreviated sha of the same commit isn't a move"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
