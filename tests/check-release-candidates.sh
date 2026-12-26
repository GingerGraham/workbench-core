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

# ── candidate-tag.sh: naming, and refusing a branch behind main (D189) ──
CANDIDATE_TAG="${REPO_ROOT}/.github/scripts/module-release/candidate-tag.sh"
SCRATCH="$(mktemp -d)"
trap 'rm -rf "${SCRATCH}"' EXIT
git init -q "${SCRATCH}"
git -C "${SCRATCH}" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
names() {   # <next> <expected tag, or "refused"> <why>
    local got rc
    got="$(builtin cd "${SCRATCH}" && bash "${CANDIDATE_TAG}" "$1" 2>/dev/null)"
    rc=$?
    [[ "${rc}" -eq 1 && -z "${got}" ]] && got="refused"
    if [[ "${got}" == "$2" ]]; then ok "candidate-tag $1: $2 ($3)"; else fail "candidate-tag $1: '${got}' (rc ${rc}), expected $2 ($3)"; fi
}
retag() {   # <tag>... — replaces every tag in the scratch repository
    local t
    for t in $(git -C "${SCRATCH}" tag -l); do git -C "${SCRATCH}" tag -d "${t}" >/dev/null; done
    for t in "$@"; do git -C "${SCRATCH}" tag "${t}"; done
}
retag
names 1.0.0 v1.0.0-rc.1 "no tags yet"
retag v1.2.0
names 1.3.0 v1.3.0-rc.1 "first candidate"
retag v1.2.0 v1.3.0-rc.1 v1.3.0-rc.2
names 1.3.0 v1.3.0-rc.3 "counts on"
retag v1.2.0 v1.3.0-rc.9 v1.3.0-rc.10
names 1.3.0 v1.3.0-rc.11 "by number, not text"
retag v1.2.0 v1.3.0-rc.1 v1.4.0-rc.5
names 1.3.0 v1.3.0-rc.2 "another version's candidates don't count"
retag v1.2.0 v1.3.0
names 1.3.0 refused "already released"
names 1.2.9 refused "below a release"
names 1.3.1 v1.3.1-rc.1 "above every release"
retag v1.2.0 1.4.0
names 1.3.0 refused "a bare tag counts as a release"
out="$(builtin cd "${SCRATCH}" && bash "${CANDIDATE_TAG}" 1.3 2>&1)"; rc=$?
if [[ "${rc}" -eq 2 ]]; then ok "candidate-tag: a malformed version is a usage error"; else fail "candidate-tag 1.3: rc ${rc}: ${out}"; fi
retag v1.2.0
titled() {   # <severity> <title> <expected tag, or "refused"> <why>
    local got rc
    got="$(builtin cd "${SCRATCH}" && bash "${CANDIDATE_TAG}" 1.3.0 "$1" "$2" 2>/dev/null)"
    rc=$?
    [[ "${rc}" -eq 1 && -z "${got}" ]] && got="refused"
    if [[ "${got}" == "$3" ]]; then ok "candidate-tag title '$2': $3 ($4)"; else fail "candidate-tag title '$2': '${got}' (rc ${rc}), expected $3 ($4)"; fi
}
titled minor "feat: add a thing" v1.3.0-rc.1 "title matches the commits"
titled minor "feat(shell): add a thing" v1.3.0-rc.1 "a scope doesn't change the severity"
titled minor "fix: add a thing" refused "a fix title would release a patch"
titled patch "docs: tidy" refused "a docs title wouldn't release at all"
titled major "feat: drop the old flag" refused "a breaking branch needs ! in the title"
titled major "feat!: drop the old flag" v1.3.0-rc.1 "! in the title matches"
says() {   # <severity> <title> <expected text> <why>
    local out
    out="$(builtin cd "${SCRATCH}" && bash "${CANDIDATE_TAG}" 1.3.0 "$1" "$2" 2>&1)"
    if [[ "${out}" == *"the title is what releases"* && "${out}" == *"$3"* ]]; then
        ok "candidate-tag title refusal: $4"
    else
        fail "candidate-tag title refusal ($4): ${out}"
    fi
}
says minor "fix: x" "makes a patch release" "names what the title would release"
says minor "fix: x" "give it the type feat," "names the type that matches"
says patch "docs: tidy" "wouldn't release at all" "a title that wouldn't release says so"
says patch "docs: tidy" "give it the type fix or perf," "names the types for a patch"
says major "feat: drop the old flag" "add ! after its type" "a breaking branch asks for !"
out="$(builtin cd "${SCRATCH}" && bash "${CANDIDATE_TAG}" 1.3.0 patch "docs: tidy" 2>&1)"
if [[ "${out}" != *"a none"* ]]; then ok "candidate-tag title refusal: never 'a none release'"; else fail "candidate-tag title refusal says 'none': ${out}"; fi
out="$(builtin cd "${SCRATCH}" && bash "${CANDIDATE_TAG}" 1.3.0 minor 2>&1)"; rc=$?
if [[ "${rc}" -eq 2 ]]; then ok "candidate-tag: a severity without a title is a usage error"; else fail "candidate-tag severity only: rc ${rc}: ${out}"; fi
retag v1.3.0
out="$(builtin cd "${SCRATCH}" && bash "${CANDIDATE_TAG}" 1.3.0 2>&1)"
if [[ "${out}" == *"Merge main into the branch"* ]]; then ok "candidate-tag: the refusal says what to do"; else fail "candidate-tag refusal: ${out}"; fi

# Core's candidate must count what release.yml counts: a change to
# module-*.yml releases core although no registered file changed (D80).
CORE_CANDIDATE="${REPO_ROOT}/.github/workflows/release-candidate.yml"
computes="$(grep -c 'compute-bumps.sh | tail' "${CORE_CANDIDATE}")"
# shellcheck disable=SC2016  # the literal ${floor} in the workflow
floored="$(grep -c 'WB_RELEASE_FORCE_SEVERITY="${floor}" .github/scripts/release/compute-bumps.sh' "${CORE_CANDIDATE}")"
detects="$(grep -c 'floor=.*detect-module-ci-changes.sh' "${CORE_CANDIDATE}")"
if [[ "${computes}" -eq 2 && "${floored}" -eq 2 && "${detects}" -eq 2 ]]; then
    ok "core candidate: both jobs apply release.yml's module CI floor"
else
    fail "core candidate floor: ${computes} computes, ${floored} floored, ${detects} detects (want 2 of each)"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
