#!/usr/bin/env bash
# tests/check-release-candidates.sh — D188: how candidate tags are
# recognised and ordered, and that only the rc channel ever sees them.
#
# SC2329: log_warn, log_error and _wb_gh_tags_json stand in for functions the
# sourced libraries call; the test never calls them itself.
# shellcheck disable=SC2329
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }
log_warn()  { :; }
log_error() { echo "ERROR $*"; }
# shellcheck source=lib/core/semver.sh
source "${REPO_ROOT}/lib/core/semver.sh"
# shellcheck source=lib/distribution/resolve.sh
source "${REPO_ROOT}/lib/distribution/resolve.sh"

cmp() {
    local got
    got="$(_wb_semver_cmp_release "$1" "$2")"
    if [[ "${got}" == "$3" ]]; then ok "$1 vs $2: $3"; else fail "$1 vs $2: ${got}, expected $3"; fi
}
cmp v1.2.0 v1.2.0-rc.9 1
cmp v1.2.0-rc.9 v1.2.0 -1
cmp v1.2.0-rc.10 v1.2.0-rc.9 1
cmp v1.2.0-rc.1 v1.1.9 1
cmp v1.2.0-rc.1 v1.2.1 -1
cmp v1.2.0-rc.2 v1.2.0-rc.2 0
cmp v1.2.0 1.2.0 0

shape() {
    local got="no"
    _wb_semver_is_rc_tag "$1" && got="yes"
    if [[ "${got}" == "$2" ]]; then ok "'$1' is a candidate: $2"; else fail "'$1' is a candidate: ${got}"; fi
}
shape v1.2.0-rc.1 yes
shape 1.2.0-rc.12 yes
shape v1.2.0 no
shape v1.2.0-rc1 no
shape v1.2.0-rc. no
shape v1.2.0-beta.1 no
shape v1.2-rc.1 no

SHA="1111111111111111111111111111111111111111"
tags() {
    local t sep=""
    TAGS_JSON="["
    for t in "$@"; do TAGS_JSON="${TAGS_JSON}${sep}{\"name\":\"${t}\",\"commit\":{\"sha\":\"${SHA}\"}}"; sep=","; done
    TAGS_JSON="${TAGS_JSON}]"
}
_wb_gh_tags_json() { printf '%s' "${TAGS_JSON}"; }
resolves() {   # <channel> <expected>
    local got
    got="$(workbench_resolve_latest_tag_public o r "$1")"
    if [[ "${got%%|*}" == "$2" ]]; then ok "channel $1 -> $2"; else fail "channel $1 -> ${got}, expected $2"; fi
}
tags v1.3.0-rc.2 v1.3.0-rc.1 v1.2.0
resolves latest v1.2.0
resolves rc v1.3.0-rc.2
tags v1.3.0 v1.3.0-rc.2 v1.2.0
resolves latest v1.3.0
resolves rc v1.3.0

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
