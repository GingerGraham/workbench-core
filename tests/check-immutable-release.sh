#!/usr/bin/env bash
# tests/check-immutable-release.sh — D181: an official 'latest' release is
# adopted only once GitHub reports it as published and immutable.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'chmod -R u+w "${WORK}" 2>/dev/null; rm -rf "${WORK}"' EXIT
export XDG_DATA_HOME="${WORK}/data" XDG_CONFIG_HOME="${WORK}/config" HOME="${WORK}/home"
mkdir -p "${HOME}"

# shellcheck source=lib/sync/engine.sh
source "${REPO_ROOT}/lib/sync/engine.sh"
# shellcheck source=lib/distribution/resolve.sh
source "${REPO_ROOT}/lib/distribution/resolve.sh"
# shellcheck source=lib/distribution/fetch-tarball.sh
source "${REPO_ROOT}/lib/distribution/fetch-tarball.sh"

# ── The parser ───────────────────────────────────────────────────────────────
BODY=""
_wb_gh_curl() { [[ -n "${BODY}" ]] || return 22; printf '%s' "${BODY}"; }
answer() {   # <body> <yes|no> <what>
    local got="no"
    BODY="$1"
    workbench_release_is_immutable o r v1.0.0 && got="yes"
    if [[ "${got}" == "$2" ]]; then ok "$3 -> $2"; else fail "$3: got ${got}, expected $2"; fi
}
answer '{"tag_name":"v1.0.0","draft":false,"immutable":true,"assets":[]}' yes "minified, immutable"
answer '{
  "prerelease": false,
  "immutable": true,
' yes "pretty-printed, immutable"
answer '{"tag_name":"v1.0.0","immutable": false}' no "not immutable"
answer '{"body":"says \"immutable\": true","immutable": false}' no "release notes that claim it"
answer '' no "no release, or no answer"

# ── The engine ───────────────────────────────────────────────────────────────
SHA="1111111111111111111111111111111111111111"
workbench_resolve_latest_tag_public() { printf 'v1.0.0|%s\n' "${SHA}"; }
workbench_resolve_tag_public() { printf '%s\n' "${SHA}"; }
workbench_fetch_tarball_public() { mkdir -p "$5"; echo content > "$5/file.txt"; }

module() {   # <name> <repo-url> <track-mode>
    mkdir -p "$(workbench_module_dir "$1")"
    printf 'REPO_URL=%s\nTRACK_MODE=%s\nREGISTERED=true\n' "$2" "$3" > "$(workbench_module_conf_path "$1")"
}
deployed() { [[ -f "$(workbench_module_current_dir "$1")/file.txt" ]]; }
OFFICIAL="https://github.com/GingerGraham/workbench-git.git"
MUTABLE='{"immutable":false}'
LOCKED='{"immutable":true}'

module git "${OFFICIAL}" latest
BODY="${MUTABLE}"
workbench_sync_module git manual >/dev/null 2>&1
if deployed git; then fail "official latest, mutable: adopted"; else ok "official latest, mutable: held"; fi
if [[ "$(workbench_module_conf_get git HELD_VERSION "")" == *"immutable release yet" ]]; then ok "the hold is on record for 'wb status'"; else fail "no hold recorded"; fi
BODY="${LOCKED}"
workbench_sync_module git manual >/dev/null 2>&1
if deployed git; then ok "official latest, immutable: adopted"; else fail "official latest, immutable: not adopted"; fi
if [[ -z "$(workbench_module_conf_get git HELD_VERSION "")" ]]; then ok "adopting clears the hold"; else fail "the hold outlived the adoption"; fi

module pinned "${OFFICIAL}" tag:v1.0.0
BODY="${MUTABLE}"
out="$(workbench_sync_module pinned manual 2>&1)"
if deployed pinned && [[ "${out}" == *"not an immutable release"* ]]; then
    ok "official, tag pinned by name: adopted with a warning"
else
    fail "official, tag pinned by name: ${out}"
fi

# A repository that isn't official is not asked about at all.
module thirdparty "https://github.com/someone/workbench-git.git" latest
BODY="${MUTABLE}"
workbench_sync_module thirdparty manual >/dev/null 2>&1
if deployed thirdparty; then ok "not official: adopted without the immutability rule"; else fail "not official: held by the immutability rule"; fi

# Every shipped url has the form workbench_repo_is_official compares with.
while IFS='|' read -r name url _; do
    [[ -z "${name}" || "${name}" == \#* ]] && continue
    if workbench_repo_is_official "$(workbench_canonical_repo "${url}")"; then
        ok "modules.list: ${name} is official"
    else
        fail "modules.list: ${name} (${url}) isn't recognised as official"
    fi
done < "${REPO_ROOT}/lib/modules/modules.list"
if workbench_repo_is_official "github.com/gingergraham/awsconfd" || workbench_repo_is_official ""; then
    fail "a repository that isn't in modules.list counts as official"
else
    ok "same owner, not in modules.list: not official"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
